import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../api/filebrowser_client.dart';
import 'transfer_record.dart';

/// Chunk size for chunked uploads, matching the server-side default
/// (`userDefaults.fileLoading.uploadChunkSizeMb` = 10). Files at or below this
/// size go out as a single background POST instead (see [TransferService]).
const int defaultUploadChunkSize = 10 * 1024 * 1024;

/// Where a [ChunkedUploadTask] reads its bytes: a local file or a content URI.
///
/// Stateless: no open/close. A task calls it again after pause, resume or
/// retry, so a reader with a lifetime would be read after it was closed.
abstract interface class ChunkReader {
  /// The current byte length of the source, or throws.
  Future<int> length();

  /// Exactly [length] bytes starting at [offset], or throws. The task checks
  /// the length too, so a reader that breaks this cannot corrupt an upload.
  Future<Uint8List> read(int offset, int length);
}

/// A [ChunkReader] over a file the app can open with `dart:io`. It opens and
/// closes the file per read, so it holds no handle between chunks.
final class FileChunkReader implements ChunkReader {
  FileChunkReader(this.path);

  final String path;

  @override
  Future<int> length() => File(path).length();

  @override
  Future<Uint8List> read(int offset, int length) async {
    final file = await File(path).open();
    try {
      await file.setPosition(offset);
      return await file.read(length);
    } finally {
      await file.close();
    }
  }
}

/// Limit the service to two concurrent chunk buffers. Waiters hold no bytes.
class ChunkedUploadQueue {
  int _available = 2;
  final _waiting = Queue<Completer<bool>>();

  Completer<bool> _acquire() {
    final waiter = Completer<bool>();
    if (_available > 0) {
      _available--;
      waiter.complete(true);
    } else {
      _waiting.addLast(waiter);
    }
    return waiter;
  }

  void _release() {
    while (_waiting.isNotEmpty) {
      final next = _waiting.removeFirst();
      if (next.isCompleted) continue;
      next.complete(true);
      return;
    }
    _available++;
  }
}

/// One resumable upload, driven chunk-by-chunk through
/// [FileBrowserClient.uploadChunk] (quantum's offset-header scheme).
///
/// State machine, mirroring what the protocol allows (verified against
/// v1.4.0-stable — see [FileBrowserClient.uploadChunk]):
///
///  - Chunks are sent sequentially; `_committed` advances only after a chunk
///    is acknowledged, so progress is exact.
///  - Before the offset-0 chunk of every run the parent folder is created if
///    missing ([FileBrowserClient.ensureDirectory]): a chunk-mode POST into
///    a missing folder fails on the server. The task does this itself
///    because it can start, or be retried by hand, long after the batch that
///    enqueued it.
///  - A transient failure (transport error / 5xx) destroys the server's temp
///    file, so the automatic retry **restarts from offset 0** after a backoff
///    (status `retrying`), up to [maxAttempts] tries overall.
///  - A permanent failure (any 4xx, e.g. the offset-0 conflict 409) fails
///    immediately — retrying cannot fix it.
///  - [pause] is graceful: it signals `/api/resources/pause` (the server then
///    truncates to the committed offset and keeps its temp file) and aborts
///    the in-flight chunk; [resume] continues from `_committed`.
///  - [cancel] stops the request without a pause signal. The task marks
///    the upload as canceled and ends the run.
///  - A reader failure (an exception, or a chunk of the wrong length) fails
///    the task at once (or parks it, if a pause was requested): retrying the
///    network cannot fix the source.
///  - Only one loop runs per task. [start], [resume] and [cancel] change the
///    run generation; a loop that wakes from an `await` into a stale
///    generation returns without touching state, so a cancel (with or without
///    a Retry after it) during a slow read or a backoff wait leaves no second
///    loop sending and no second `canceled` snapshot.
///
/// The task reports itself as a stream of immutable [ChunkedUploadRecord]
/// snapshots; [TransferService] folds those into the unified transfers list.
/// Auth is the client's concern: its interceptor renews the token on 401 and
/// replays, so multi-hour uploads survive token expiry without help here.
class ChunkedUploadTask {
  ChunkedUploadTask({
    required FileBrowserClient client,
    required this.remotePath,
    required ChunkReader reader,
    required String id,
    this.queue,
    this.override = false,
    this.chunkSize = defaultUploadChunkSize,
    this.maxAttempts = 5,
    this.retryBaseDelay = const Duration(seconds: 2),
  })  : _client = client,
        _reader = reader,
        _id = id,
        assert(chunkSize > 0),
        assert(maxAttempts > 0);

  final FileBrowserClient _client;
  final String remotePath;
  final ChunkReader _reader;
  final ChunkedUploadQueue? queue;
  final bool override;
  final int chunkSize;

  /// Total tries per upload (first attempt + automatic restarts).
  final int maxAttempts;

  /// Backoff before automatic restart `n` is `retryBaseDelay * n`.
  final Duration retryBaseDelay;

  final String _id;
  late final _session = const Uuid().v4();

  final _controller = StreamController<ChunkedUploadRecord>.broadcast();

  TransferStatus _status = TransferStatus.enqueued;
  int _total = -1;
  int _committed = 0;
  int _attempts = 0;
  CancelToken? _inflight;
  bool _pauseRequested = false;

  /// Run generation: [start] and [resume] bump it before their first await
  /// and pass the value down; [cancel] bumps it to end the current run. Read
  /// only through [_live] (and captured by [pause]).
  int _generation = 0;

  /// True while the run that holds [gen] is the current one. After every
  /// await, a run tests this before it writes any state or emits; a stale
  /// run returns and writes nothing.
  bool _live(int gen) => gen == _generation;

  /// Live snapshots; the current one is always available via [snapshot].
  Stream<ChunkedUploadRecord> get updates => _controller.stream;

  ChunkedUploadRecord get snapshot => _snapshot(_progress());

  /// Starts (or, after a failure/cancel, restarts from scratch) the upload.
  /// Returns when the upload reaches a final state *or* pauses; a paused
  /// upload is continued with [resume].
  Future<void> start() => _begin(resuming: false);

  /// Continue a paused upload from the committed offset.
  Future<void> resume() => _begin(resuming: true);

  Completer<bool>? _waiter;

  Future<void> _begin({required bool resuming}) async {
    if (_waiter != null || _status == TransferStatus.running) return;
    if (resuming && _status != TransferStatus.paused) return;
    final gen = ++_generation;
    _pauseRequested = false;
    if (!resuming) {
      _committed = 0;
      _attempts = 0;
    }
    final slots = queue;
    do {
      if (slots != null) {
        if (_status != TransferStatus.enqueued) {
          _status = TransferStatus.enqueued;
          _emit(_progress());
        }
        final waiter = _waiter = slots._acquire();
        if (!await waiter.future) return;
      }
      try {
        if (!_live(gen)) return;
        _waiter = null;
        _status = TransferStatus.running;
        if (!resuming && _attempts == 0) {
          // Measure after the queue wait, including on a manual retry.
          final int total;
          try {
            total = await _reader.length();
          } catch (_) {
            if (_live(gen)) _settle(TransferStatus.failed);
            return;
          }
          if (!_live(gen)) return;
          _total = total;
        }
        _emit(_progress());
        await _run(gen);
      } finally {
        slots?._release();
      }
      if (!_live(gen) || _status != TransferStatus.retrying) break;
      // A retry holds neither a queue slot nor the previous chunk.
      await Future<void>.delayed(retryBaseDelay * _attempts);
    } while (_live(gen));
    await _flushUpdates();
  }

  /// Lets listeners of [updates] (an async broadcast stream) receive the
  /// final snapshot before [start] or [resume] returns, so a caller that
  /// awaits them and then reads its subscription sees where the run ended.
  Future<void> _flushUpdates() => Future<void>.delayed(Duration.zero);

  /// Gracefully pauses a running upload: signal the server first (so it
  /// preserves its temp file), then abort the in-flight chunk. Safe to call
  /// between chunks — the loop checks the flag before each send.
  Future<void> pause() async {
    if (_status != TransferStatus.running) return;
    final gen = _generation;
    _pauseRequested = true;
    try {
      await _client.pauseUpload(remotePath, session: _session);
    } on DioException {
      // The signal is best-effort: without it an aborted chunk just costs a
      // restart from 0 on resume (the loop detects the lost temp via failure).
    }
    // A cancel then Retry during the signal started a new run, whose chunk
    // this pause must not abort.
    if (_live(gen) && _pauseRequested) _inflight?.cancel();
  }

  /// Cancel a waiting or running upload and invalidate any pending work.
  void cancel() {
    if (!_status.isActive) return;
    ++_generation;
    final waiter = _waiter;
    _waiter = null;
    if (waiter != null && !waiter.isCompleted) waiter.complete(false);
    _inflight?.cancel();
    _settle(TransferStatus.canceled);
  }

  Future<void> _run(int gen) async {
    // A 0-byte file still needs one (empty) chunk in this run, or nothing
    // would be created on the server while the record says complete.
    var sentAny = false;
    while (_status == TransferStatus.running) {
      if (_haltIfRequested()) return;
      if (_committed >= _total && (_total > 0 || sentAny)) {
        _settle(TransferStatus.complete);
        return;
      }
      final length = math.min(chunkSize, _total - _committed);
      final bytes = await _readChunk(gen, length);
      if (bytes == null) return;
      final token = _inflight = CancelToken();
      try {
        if (_committed == 0) {
          // A chunk-mode upload into a missing folder fails on the server,
          // so every run from offset 0 — first try, automatic restart,
          // manual Retry — makes sure it exists first.
          await _client.ensureDirectory(p.posix.dirname(remotePath),
              cancelToken: token);
          if (!_live(gen)) return;
        }
        await _client.uploadChunk(
          remotePath,
          offset: _committed,
          session: _session,
          totalSize: _total,
          bytes: bytes,
          override: override,
          cancelToken: token,
          onSendProgress: (sent, _) {
            if (_live(gen)) {
              _emitThrottled(_total == 0 ? 1.0 : (_committed + sent) / _total);
            }
          },
        );
        if (!_live(gen)) return;
        _committed += bytes.length;
        sentAny = true;
        _emit(_progress());
      } on DioException catch (e) {
        if (!_live(gen)) return;
        _handleChunkError(e);
        return;
      } catch (_) {
        // Not a network answer (e.g. a token-renewal failure or a bad path):
        // retrying cannot help, and an escaped error would leave the record
        // `running` forever.
        if (!_live(gen)) return;
        _settle(TransferStatus.failed);
        return;
      } finally {
        if (identical(_inflight, token)) _inflight = null;
      }
    }
  }

  /// Parks a requested pause. Returns true when the loop must stop.
  bool _haltIfRequested() {
    if (_pauseRequested) {
      _pause();
      return true;
    }
    return false;
  }

  /// Reads the next chunk at `_committed`. Returns null when the caller must
  /// return: the run is stale (superseded or canceled during the read;
  /// nothing written), it parked as paused (a pause that arrived during the
  /// read had no request to abort, so it takes effect here, before anything
  /// is sent), or it settled `failed` (a reader exception or a wrong length).
  /// Never routes into [_handleChunkError]: a broken source is not a network
  /// fault.
  Future<Uint8List?> _readChunk(int gen, int length) async {
    Uint8List? bytes;
    try {
      bytes = await _reader.read(_committed, length);
    } catch (_) {
      bytes = null;
    }
    if (!_live(gen)) return null;
    if (_haltIfRequested()) return null;
    if (bytes == null || bytes.length != length) {
      _settle(TransferStatus.failed);
      return null;
    }
    return bytes;
  }

  void _handleChunkError(DioException e) {
    if (_pauseRequested && e.type == DioExceptionType.cancel) {
      _pause();
      return;
    }
    final code = e.response?.statusCode;
    final permanent = code != null && code >= 400 && code < 500;
    _attempts++;
    if (permanent || _attempts >= maxAttempts) {
      _settle(TransferStatus.failed);
      return;
    }
    // The server can discard a partial upload after a transport failure.
    _status = TransferStatus.retrying;
    _committed = 0;
    _emit(0);
  }

  void _pause() {
    _status = TransferStatus.paused;
    _emit(_progress());
  }

  void _settle(TransferStatus status) {
    _status = status;
    _emit(status == TransferStatus.complete ? 1.0 : _progress());
  }

  double _progress() =>
      _total <= 0 ? 0 : (_committed / _total).clamp(0.0, 1.0);

  double _lastEmitted = -1;

  /// Intra-chunk progress arrives per network write; forward at most every
  /// 1% so the UI stream isn't flooded.
  void _emitThrottled(double progress) {
    if (progress - _lastEmitted >= 0.01) _emit(progress);
  }

  void _emit(double progress) {
    _lastEmitted = progress;
    if (!_controller.isClosed) _controller.add(_snapshot(progress));
  }

  ChunkedUploadRecord _snapshot(double progress) => ChunkedUploadRecord(
        id: _id,
        filename: p.basename(remotePath),
        status: _status,
        progress: progress,
        expectedFileSize: _total,
      );

  void dispose() {
    cancel();
    _controller.close();
  }
}
