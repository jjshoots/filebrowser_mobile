import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:background_downloader/background_downloader.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:uuid/uuid.dart';
import 'package:flutter/foundation.dart'
    show Listenable, ValueListenable, ValueNotifier, visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../api/filebrowser_client.dart';
import '../data/local_tree.dart';
import '../data/preferences_store.dart';
import '../api/models.dart';
import 'chunked_upload_task.dart';
import 'transfer_record.dart';
import 'upload_source.dart';

/// Maps a user-chosen public directory path (from the SAF directory picker) to
/// a sub-directory *within* the platform's shared "Downloads" collection, so a
/// chosen-folder download can be relocated there via MediaStore instead of
/// writing to an arbitrary absolute path (which scoped storage denies on
/// Android 11+ without `MANAGE_EXTERNAL_STORAGE`).
///
/// A path already under a `Download`/`Downloads` root yields the portion after
/// that segment (e.g. `…/Download/Trips/2024` -> `Trips/2024`, `…/Download` ->
/// `''`). Any other location nests under the chosen folder's own name so files
/// still land grouped, rather than spilling into the Downloads root.
String sharedDownloadsSubdir(String absoluteDir) {
  final segs =
      p.split(absoluteDir).where((s) => s.isNotEmpty && s != '/').toList();
  final idx = segs.lastIndexWhere(
      (s) => s.toLowerCase() == 'download' || s.toLowerCase() == 'downloads');
  if (idx >= 0) return segs.sublist(idx + 1).join('/');
  return segs.isNotEmpty ? segs.last : '';
}

/// The size an upload is routed on. [pluginKnowsSize] is false when the
/// bytes were measured because the provider stated no positive size: the
/// plugin's single POST re-queries that stated size itself and cannot be
/// trusted with such a file.
typedef UploadSize = ({int bytes, bool pluginKnowsSize});

/// Whether an upload of [s] goes to the chunked engine: large files, and any
/// non-empty file whose size the plugin would get wrong (it would send an
/// empty body as "complete", or fail). A file that measures 0 bytes takes
/// the single POST, whose empty body is right for it.
@visibleForTesting
bool needsChunkedUpload(UploadSize s) =>
    s.bytes > defaultUploadChunkSize || (!s.pluginKnowsSize && s.bytes > 0);

/// Headers of a single-POST upload of [bytes] bytes: `Authorization`, the
/// chunk-mode headers for one chunk of the whole file
/// ([FileBrowserClient.chunkModeHeaders]), and, for a content-URI upload,
/// `Content-Disposition` with [contentDispositionName].
///
/// Chunk mode is what makes the upload atomic on the server (measured on
/// v1.4.0): the body goes to a temp file and is moved onto the target only
/// when all [bytes] arrived. A plain POST writes straight to the target, so a
/// cut upload leaves a partial file there — or destroys the file it was
/// overwriting — and a re-run without override is then refused.
Map<String, String> singlePostHeaders({
  required String token,
  required int bytes,
  String? contentDispositionName,
  String? session,
}) =>
    {
      'Authorization': 'Bearer $token',
      ...FileBrowserClient.chunkModeHeaders(
          offset: 0, totalSize: bytes, session: session),
      // Without this the plugin sends its packed "name + content URI"
      // filename in the header.
      if (contentDispositionName != null)
        'Content-Disposition':
            'attachment; filename="${Uri.encodeComponent(contentDispositionName)}"',
    };

/// A [ChunkReader] over a content URI, read through [LocalTree]. It lives
/// here because this is the one file that knows both the engine and the tree.
final class UriChunkReader implements ChunkReader {
  UriChunkReader(this._localTree, this.uri);

  final LocalTree _localTree;
  final Uri uri;

  @override
  Future<int> length() => _localTree.size(uri);

  @override
  Future<Uint8List> read(int offset, int length) =>
      _localTree.read(uri, offset: offset, length: length);
}

/// Track both transfer engines. The badge listens to [activeCount].
/// The transfers screen reads [current] when [changes] signals an update.
///
///  - `background_downloader` tasks — downloads, and uploads at or below
///    [defaultUploadChunkSize]. These run in a native foreground service and
///    survive the app being backgrounded or closed, but an upload is a single
///    POST of the raw bytes and restarts from scratch when interrupted.
///  - [ChunkedUploadTask]s — uploads above [defaultUploadChunkSize], sent as
///    sequential offset chunks (quantum's resumable scheme). These can pause/
///    resume mid-file and retry transient failures by themselves, but run in
///    the app process, so they need the app alive.
///
/// [upload] picks the engine by file size; the actions ([pause], [resume],
/// [cancel], [retry]) dispatch on the record's concrete type.
///
/// Server specifics:
///  - Download:       GET `/api/resources/download?source=…&file=…` with the
///                    `Authorization: Bearer` header.
///  - Upload:         POST `/api/resources?path=…&source=…&override=…` with
///                    the raw file bytes as the body (binary, not multipart).
///  - Chunked uploads use the same endpoint. See [FileBrowserClient.uploadChunk].
class TransferService {
  /// [localTree] reads files of a picked device folder (content URIs); it
  /// defaults to the platform channel and is replaced only in tests.
  TransferService({LocalTree? localTree, PreferencesStore? prefs})
      : _prefs = prefs,
        _owner = prefs?.transferOwner ?? const Uuid().v4(),
        _localTree = localTree ?? ChannelLocalTree();

  final LocalTree _localTree;
  final PreferencesStore? _prefs;
  String _owner;

  int get generation => _generation;

  static const _group = 'filebrowser';
  // A separate, untracked group for the short-lived open-with cache fetch, so
  // it neither shows up in the transfers list nor is persisted by trackTasks.
  static const _openGroup = 'filebrowser_open';
  // Sub-directory of the temporary cache holding open-with downloads. Isolating
  // them in their own dir lets us purge only our files (see [_purgeOpenCache]),
  // never other plugins' temp data.
  static const _openDir = 'open_with';

  final Map<String, TransferRecord> _records = {};
  final StreamController<List<TransferRecord>> _recordsController =
      StreamController<List<TransferRecord>>.broadcast();
  StreamSubscription<TaskUpdate>? _updatesSub;

  // Live chunked-upload engines by record id, with the subscription that folds
  // each one's snapshots into [_records]. Entries leave the maps when the
  // record leaves the list (clearFinished/purgeAll).
  final Map<String, ChunkedUploadTask> _chunkedTasks = {};
  final Map<String, StreamSubscription<ChunkedUploadRecord>> _chunkedSubs = {};
  int _chunkedSeq = 0;
  final _uploadQueue = ChunkedUploadQueue();
  int _generation = 0;

  // A file provider can finish measuring a file after you sign out.
  void _checkGeneration(int generation) {
    if (_recordsController.isClosed || generation != _generation) {
      throw StateError('The transfer session ended.');
    }
  }

  // taskId -> shared-Downloads sub-directory for downloads bound for a chosen
  // public folder. The file is fetched into app storage and relocated there on
  // completion (see [download] / [_ingest]).
  final Map<String, String> _sharedTargets = {};

  Future<void> init() async {
    // Taken first: a folder picked while this method still runs has a newer
    // grant, which the cold-start release below must leave alone.
    final startedAt = DateTime.now();
    // configureNotification is synchronous and fluent (returns FileDownloader).
    FileDownloader().configureNotification(
      running: const TaskNotification('Ametsuyu Files', 'Transfer in progress'),
      complete: const TaskNotification('Ametsuyu Files', 'Transfer complete'),
      error: const TaskNotification('Ametsuyu Files', 'Transfer failed'),
      progressBar: true,
    );
    // Fold every status/progress update into the in-memory record map so the
    // UI sees a single, merged view per task.
    _updatesSub = FileDownloader().updates.listen(_ingest);
    if (_prefs?.transferOwner == null) await _prefs?.setTransferOwner(_owner);
    // The optional history database stores bearer headers. Remove legacy rows.
    await FileDownloader().ready;
    await FileDownloader().database.deleteAllRecords();
    // Open-with cache files handed to other apps are never individually
    // deleted (the receiving app may still be reading them). Purge last
    // session's leftovers on startup so they can't accumulate unbounded.
    await _purgeOpenCache();
    // Folder grants are never released while the app runs: a queued upload,
    // a folder between its pick and its first enqueue, or a failed record the
    // user can still Retry may need one, and none of these is visible to an
    // in-process idle test. A cold start with an empty upload queue is the one
    // moment no upload can need a grant (chunked uploads die with the
    // process), so leftovers of earlier sessions are released here.
    if ((await FileDownloader().allTasks(group: _group)).isEmpty) {
      await _releaseFolderGrants(before: startedAt);
    }
  }

  void _ingest(TaskUpdate update) {
    if (update.task.group != _group || update.task.metaData != _owner) return;
    final id = update.task.taskId;
    final prev = _records[id];
    _put(applyTaskUpdate(prev is TaskTransferRecord ? prev : null, update));
    // A chosen-folder download finished in app storage: relocate it into the
    // shared Downloads collection (MediaStore), which needs no storage
    // permission on modern Android.
    if (update is TaskStatusUpdate &&
        update.status == TaskStatus.complete &&
        _sharedTargets.containsKey(id)) {
      final subdir = _sharedTargets.remove(id)!;
      final task = update.task;
      if (task is DownloadTask) {
        unawaited(_relocateToDownloads(task, subdir));
      }
    }
  }

  Future<void> _relocateToDownloads(DownloadTask task, String subdir) async {
    try {
      await FileDownloader().moveToSharedStorage(
        task,
        SharedStorage.downloads,
        directory: subdir,
      );
    } catch (_) {
      // Best-effort: if the move fails the file simply remains in app storage.
    }
  }

  final _activeCount = ValueNotifier<int>(0);
  final _revision = ValueNotifier<int>(0);
  final _uploadCompletions = ValueNotifier<int>(0);

  /// Listen for changes without building a snapshot for each event.
  Listenable get changes => _revision;
  Listenable get uploadCompletions => _uploadCompletions;

  /// The browser badge needs a count only when activity changes.
  ValueListenable<int> get activeCount => _activeCount;

  void _put(TransferRecord record) {
    final previous = _records[record.id];
    _records[record.id] = record;
    if ((previous?.isActive ?? false) != record.isActive) {
      _activeCount.value += record.isActive ? 1 : -1;
    }
    if (record.isUpload && record.isComplete && previous?.isComplete != true) {
      _uploadCompletions.value++;
    }
    _emit();
  }

  void _emit() {
    if (_recordsController.isClosed) return;
    if (_recordsController.hasListener) _recordsController.add(current);
    _revision.value++;
  }

  /// Subscribe for every event. The UI reads [current] once per frame.
  Stream<List<TransferRecord>> get records => _recordsController.stream;

  /// Keep insertion order within the active and finished groups.
  List<TransferRecord> get current {
    final rows = _records.values.toList(growable: false);
    var active = 0;
    var finished = _activeCount.value;
    if (finished > 0 && finished < rows.length) {
      for (final row in _records.values) {
        rows[row.isActive ? active++ : finished++] = row;
      }
    }
    return rows;
  }

  /// Enqueue a background download of [downloadUrl].
  ///
  /// The file is always fetched into the app's own documents dir first. With no
  /// [directory] it stays there. When [directory] is the chosen public
  /// save-location (product item 13), the task is registered in [_sharedTargets]
  /// and, on completion, relocated into the platform's shared "Downloads"
  /// collection via [FileDownloader.moveToSharedStorage] (see [_ingest]).
  ///
  /// Relocating through MediaStore — rather than writing straight to the picked
  /// absolute path — is what makes this work on Android 11+ scoped storage,
  /// where direct writes outside the app sandbox are denied and the app holds no
  /// `WRITE_EXTERNAL_STORAGE`/`MANAGE_EXTERNAL_STORAGE`. The chosen path maps to
  /// a Downloads sub-directory via [sharedDownloadsSubdir]. (Device-only
  /// behaviour; not exercised by unit tests.)
  Future<String> download({
    required Uri downloadUrl,
    required String token,
    required String filename,
    String? directory,
  }) async {
    final task = DownloadTask(
      url: downloadUrl.toString(),
      filename: localDownloadName(filename),
      baseDirectory: BaseDirectory.applicationDocuments,
      headers: {'Authorization': 'Bearer $token'},
      group: _group,
      metaData: _owner,
      updates: Updates.statusAndProgress,
      allowPause: true,
      retries: 3,
    );
    if (directory != null && directory.isNotEmpty) {
      _sharedTargets[task.taskId] = sharedDownloadsSubdir(directory);
    }
    await FileDownloader().enqueue(task);
    return task.taskId;
  }

  /// Foreground-downloads [downloadUrl] into the app's temporary cache and
  /// returns the resulting absolute file path once complete, for handing to a
  /// native app via open-with (product item 12). Unlike [download] this awaits
  /// completion and stays out of the tracked transfers list (its own group, no
  /// progress folding). Throws if the download does not complete.
  Future<String> downloadToCache({
    required Uri downloadUrl,
    required String token,
    required String filename,
  }) async {
    final task = DownloadTask(
      url: downloadUrl.toString(),
      filename: localDownloadName(filename),
      headers: {'Authorization': 'Bearer $token'},
      baseDirectory: BaseDirectory.temporary,
      directory: '$_openDir/${const Uuid().v4()}',
      group: _openGroup,
      updates: Updates.status,
      retries: 1,
    );
    final result = await FileDownloader().download(task);
    if (result.status != TaskStatus.complete) {
      throw Exception('Download failed (${result.status.name})');
    }
    return task.filePath();
  }

  /// Enqueue an upload of [source] to [remotePath] on [client]'s current
  /// source, picking the engine by size: files above the chunk size go
  /// through the resumable [ChunkedUploadTask]; smaller ones as a single
  /// background binary POST (which also keeps running when the app is closed).
  /// [token] authenticates the single-POST path; the chunked path rides
  /// [client]'s own token handling.
  ///
  /// A content-URI source whose provider states no usable size is measured
  /// and goes to the chunked engine whatever its size (see
  /// [needsChunkedUpload]).
  ///
  /// Both engines upload in chunk mode, which does not create missing
  /// folders. The chunked engine creates its parent itself; the single POST
  /// runs in the plugin's service, so a single-POST upload whose parent
  /// folder is missing when it runs fails with 500. Callers that upload into
  /// a folder they are not sure of create it first
  /// ([FileBrowserClient.ensureDirectories]): a folder upload creates its
  /// tree or fails the batch; "Upload files" tries once and goes on.
  Future<String> upload({
    required FileBrowserClient client,
    required String remotePath,
    required UploadSource source,
    required String token,
    bool override = false,
  }) async {
    final generation = _generation;
    final size = await _sizeOf(source);
    _checkGeneration(generation);
    if (needsChunkedUpload(size)) {
      return _uploadChunked(
        client: client,
        remotePath: remotePath,
        reader: _readerFor(source),
        override: override,
      );
    }
    final task = await _singlePostTask(
      source,
      url: client.uploadUri(remotePath, override: override).toString(),
      token: token,
      bytes: size.bytes,
    );
    _checkGeneration(generation);
    await FileDownloader().enqueue(task);
    return task.taskId;
  }

  /// The size to route on. The provider's stated size is trusted only when
  /// it is positive; otherwise the file is measured through [LocalTree].
  Future<UploadSize> _sizeOf(UploadSource source) async => switch (source) {
        PathUploadSource(:final path) => (
            bytes: await File(path).length(),
            pluginKnowsSize: true
          ),
        UriUploadSource(:final size?) when size > 0 => (
            bytes: size,
            pluginKnowsSize: true
          ),
        UriUploadSource(:final uri) => (
            bytes: await _localTree.size(uri),
            pluginKnowsSize: false
          ),
      };

  ChunkReader _readerFor(UploadSource source) => switch (source) {
        PathUploadSource(:final path) => FileChunkReader(path),
        UriUploadSource(:final uri) => UriChunkReader(_localTree, uri),
      };

  /// The single-POST task for [source] of [bytes] bytes. Both arms send the
  /// raw bytes as the body (binary, not multipart), as File Browser expects,
  /// as one chunk in chunk mode ([singlePostHeaders]).
  Future<UploadTask> _singlePostTask(
    UploadSource source, {
    required String url,
    required String token,
    required int bytes,
  }) async {
    switch (source) {
      case PathUploadSource(:final path):
        // UploadTask locates the source file via baseDirectory + directory +
        // filename, so split the absolute path the file picker gave us.
        final (baseDirectory, directory, filename) =
            await Task.split(filePath: path);
        return UploadTask(
          url: url,
          filename: filename,
          directory: directory,
          baseDirectory: baseDirectory,
          httpRequestMethod: 'POST',
          post: 'binary',
          headers: singlePostHeaders(token: token, bytes: bytes),
          group: _group,
          metaData: _owner,
          updates: Updates.statusAndProgress,
          retries: 3,
        );
      case UriUploadSource(:final uri, :final name):
        return UriUploadTask(
          fileUri: uri,
          filename: name,
          url: url,
          httpRequestMethod: 'POST',
          post: 'binary',
          headers: singlePostHeaders(
              token: token, bytes: bytes, contentDispositionName: name),
          group: _group,
          metaData: _owner,
          updates: Updates.statusAndProgress,
          retries: 3,
        );
    }
  }

  String _uploadChunked({
    required FileBrowserClient client,
    required String remotePath,
    required ChunkReader reader,
    required bool override,
  }) {
    final id =
        'chunked-${_chunkedSeq++}-${DateTime.now().microsecondsSinceEpoch}';
    final task = ChunkedUploadTask(
      client: client,
      remotePath: remotePath,
      reader: reader,
      queue: _uploadQueue,
      id: id,
      override: override,
    );
    _chunkedTasks[id] = task;
    _chunkedSubs[id] = task.updates.listen(_put);
    _put(task.snapshot);
    unawaited(task.start());
    return id;
  }

  /// Pause a running transfer: a pausable download in `background_downloader`,
  /// or a chunked upload (graceful, resumable pause). Single-POST uploads
  /// cannot pause — the UI hides the control via [TransferRecord.canPause].
  Future<bool> pause(TransferRecord record) async {
    switch (record) {
      case TaskTransferRecord(:final task):
        if (task is! DownloadTask) return false;
        return FileDownloader().pause(task);
      case ChunkedUploadRecord():
        final task = _chunkedTasks[record.id];
        if (task == null) return false;
        await task.pause();
        return true;
    }
  }

  /// Resume a paused transfer (see [pause]).
  Future<bool> resume(TransferRecord record) async {
    switch (record) {
      case TaskTransferRecord(:final task):
        if (task is! DownloadTask) return false;
        return FileDownloader().resume(task);
      case ChunkedUploadRecord():
        final task = _chunkedTasks[record.id];
        if (task == null) return false;
        unawaited(task.resume());
        return true;
    }
  }

  /// Cancel a transfer (any state); the record settles to `canceled`.
  Future<bool> cancel(TransferRecord record) async {
    switch (record) {
      case TaskTransferRecord():
        return FileDownloader().cancelTaskWithId(record.id);
      case ChunkedUploadRecord():
        final task = _chunkedTasks[record.id];
        if (task == null) return false;
        task.cancel();
        return true;
    }
  }

  /// Restart a failed/canceled transfer. A background task is re-enqueued
  /// with its auth header refreshed from [client] (the original task object is
  /// reused — mutable header map — so its notification and identity are
  /// preserved); a chunked upload restarts from offset 0 and authenticates
  /// through its client.
  ///
  /// A single-POST upload also gets its declared total measured again
  /// ([refreshUploadHeaders]): the file may have changed since it was first
  /// enqueued, and a stale total makes the server place nothing. When the
  /// source can no longer be measured, nothing is enqueued and this throws.
  Future<String> retry(TransferRecord record,
      {required FileBrowserClient client}) async {
    switch (record) {
      case TaskTransferRecord(:final task):
        final token = client.token;
        if (token == null ||
            task.group != _group ||
            task.metaData != _owner ||
            !client.acceptsTransferUrl(task.url, upload: task is UploadTask)) {
          throw StateError('This transfer belongs to a different session.');
        }
        if (task is UploadTask) {
          final generation = _generation;
          await refreshUploadHeaders(task, token: token);
          _checkGeneration(generation);
        } else {
          task.headers['Authorization'] = 'Bearer $token';
        }
        await FileDownloader().enqueue(task);
        return task.taskId;
      case ChunkedUploadRecord():
        final task = _chunkedTasks[record.id];
        if (task != null) unawaited(task.start());
        return record.id;
    }
  }

  /// Rewrites [task]'s `Authorization` and chunk-mode headers for a Retry,
  /// with the source measured now ([_measureUpload]). Throws, and changes
  /// nothing, when the source cannot be measured. `Content-Disposition` is
  /// not passed, so the stored one stays. [retry] calls this before it
  /// enqueues; it is separate so tests can run it without the plugin.
  @visibleForTesting
  Future<void> refreshUploadHeaders(UploadTask task,
      {required String token}) async {
    final bytes = await _measureUpload(task);
    task.headers.addAll(singlePostHeaders(
      token: token,
      bytes: bytes,
      session: task.headers['X-File-Upload-Session'],
    ));
  }

  /// The current byte length of an upload task's source. [UriUploadTask] is
  /// tested FIRST: it extends [UploadTask], and `filePath()` on a content-URI
  /// task throws, so it is measured through [LocalTree]. A plain
  /// [UploadTask] is measured from its file.
  Future<int> _measureUpload(UploadTask task) async {
    if (task is UriUploadTask) {
      final uri = task.fileUri;
      if (uri == null) {
        throw const LocalTreeException('retry: the upload has no file URI');
      }
      return _localTree.size(uri);
    }
    return File(await task.filePath()).length();
  }

  /// Drop finished (complete/failed/canceled) records from the in-memory list,
  /// e.g. when the user clears the transfers screen. Active transfers are kept.
  /// Finished chunked engines are disposed with their records (a cleared
  /// record can no longer be retried, so the engine has no further use).
  void clearFinished() {
    _records.removeWhere((_, r) => !r.isActive);
    _pruneChunked((id) => !_records.containsKey(id));
    _emit();
  }

  /// Dispose and forget chunked engines whose id matches [gone].
  void _pruneChunked(bool Function(String id) gone) {
    final ids = _chunkedTasks.keys.where(gone).toList();
    for (final id in ids) {
      _chunkedSubs.remove(id)?.cancel();
      _chunkedTasks.remove(id)?.dispose();
    }
  }

  /// Rotate ownership before cancellation so late callbacks cannot restore old tasks.
  Future<void> purgeAll() async {
    _generation++;
    _owner = const Uuid().v4();
    for (final task in _chunkedTasks.values) {
      task.cancel();
    }
    _pruneChunked((_) => true);
    _records.clear();
    _sharedTargets.clear();
    _activeCount.value = 0;
    _emit();
    await _prefs?.setTransferOwner(_owner);
    for (final group in const [_group, _openGroup]) {
      await FileDownloader().cancelAll(group: group);
      await FileDownloader().reset(group: group);
    }
    await FileDownloader().database.deleteAllRecords();
    await _purgeOpenCache();
    for (final name in ['share_plus', 'file_picker']) {
      await _purgeCacheDirectory(name);
    }
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    try {
      await CachedNetworkImageProvider.defaultCacheManager.emptyCache();
    } on Exception {
      // Session keys also isolate previews if Android can't delete a cached file.
    }
    await _releaseFolderGrants(before: DateTime.now());
  }

  /// Drops persisted folder grants taken [before] a time. Called only where
  /// no upload can need one: a cold start with an empty upload queue ([init])
  /// and sign-out ([purgeAll]).
  Future<void> _releaseFolderGrants({required DateTime before}) async {
    try {
      await _localTree.releaseGrants(before: before);
    } on LocalTreeException {
      // Best-effort cleanup; an unreleased grant only counts toward the
      // per-app cap, which Android enforces by dropping the oldest.
    }
  }

  /// Delete the open-with cache sub-directory and everything in it.
  Future<void> _purgeOpenCache() => _purgeCacheDirectory(_openDir);

  Future<void> _purgeCacheDirectory(String name) async {
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(p.join(tmp.path, name));
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (_) {
      // Best-effort cleanup; a failure here is not user-visible.
    }
  }

  /// Stream of raw progress/status updates (retained for back-compat).
  Stream<TaskUpdate> get updates => FileDownloader().updates;

  void dispose() {
    _generation++;
    _updatesSub?.cancel();
    _pruneChunked((_) => true);
    _recordsController.close();
    _activeCount.dispose();
    _uploadCompletions.dispose();
    _revision.dispose();
  }
}
