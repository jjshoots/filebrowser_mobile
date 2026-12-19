import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:background_downloader/background_downloader.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:uuid/uuid.dart';
import 'package:flutter/foundation.dart'
    show Listenable, ValueListenable, ValueNotifier, visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../api/filebrowser_client.dart';
import '../api/opencloud_client.dart';
import '../auth/secure_store.dart';
import '../data/local_tree.dart';
import '../data/preferences_store.dart';
import '../api/models.dart';
import 'chunked_upload_task.dart';
import 'opencloud_download_task.dart';
import 'transfer_record.dart';
import 'transfer_notifications.dart';
import 'upload_journal.dart';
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

/// Track transfers from the app and the native downloader.
/// The badge listens to [activeCount].
/// The transfers screen reads [current] when [changes] signals an update.
///
/// Quantum downloads use the native downloader. Uploads share one queue.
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

  int _suspensions = 0;
  int get generation => _generation + _suspensions;

  static const _group = 'filebrowser';
  // A separate, untracked group for the short-lived open-with cache fetch, so
  // it neither shows up in the transfers list nor is persisted by trackTasks.
  static const _openGroup = 'filebrowser_open';
  // Separate open-with copies and OpenCloud partial downloads from plugin data.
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
  final _openCloudDownloads = <String, OpenCloudDownloadTask>{};
  final _openCloudCacheDownloads = <OpenCloudDownloadTask>{};
  Future<void>? _openCacheCleanup;
  final _journal = UploadJournal();
  DriveAccount? _account;
  TransferNotifications? _notifications;
  AppLifecycleListener? _lifecycle;
  final _unwatch = <String, void Function()>{};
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
    final openCacheCleanup = _openCacheCleanup = _purgeOpenCache();
    if (Platform.isAndroid) {
      _notifications = TransferNotifications(onTimeout: suspend);
      _lifecycle = AppLifecycleListener(onDetach: () => unawaited(suspend()));
    }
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
    await openCacheCleanup;
    // A paused upload can still need its persisted folder grant.
    if ((await FileDownloader().allTasks(group: _group)).isEmpty &&
        !await _journal.hasEntries) {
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
        unawaited(_relocateToDownloads(task.filePath(), subdir));
      }
    }
  }

  Future<void> _relocateToDownloads(
      FutureOr<String> filePath, String subdir) async {
    try {
      await FileDownloader().moveFileToSharedStorage(
        await filePath,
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
    _notifications?.put(record);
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

  /// Enqueue a download of [downloadUrl] from [client].
  ///
  /// The completed file goes into app storage. When you pass a [directory],
  /// MediaStore moves the file to the matching [sharedDownloadsSubdir].
  Future<String> download({
    required FileBrowserClient client,
    required Uri downloadUrl,
    required String filename,
    String? directory,
  }) async {
    final name = localDownloadName(filename);
    if (client.isOpenCloud) {
      final headers = _openCloudHeaders(client, downloadUrl);
      final generation = _generation;
      await _openCacheCleanup;
      final documents = await getApplicationDocumentsDirectory();
      final tmp = await getTemporaryDirectory();
      _checkGeneration(generation);
      final id = const Uuid().v4();
      final target = File(p.join(documents.path, name));
      final subdir = directory == null || directory.isEmpty
          ? null
          : sharedDownloadsSubdir(directory);
      final task = OpenCloudDownloadTask(
        id: id,
        url: downloadUrl,
        target: target,
        partial: File(p.join(tmp.path, _openDir, '$id.part')),
        onSessionExpired: client.onSessionExpired,
        freshHeaders: client is OpenCloudClient && client.oidcUserId != null
            ? client.freshHeaders
            : null,
        onUpdate: (record) {
          if (generation != _generation) return;
          if (record.isComplete && subdir != null) {
            unawaited(_relocateToDownloads(
                p.join(documents.path, record.filename), subdir));
          }
          _put(record);
        },
      );
      _openCloudDownloads[id] = task;
      _startOpenCloudDownload(task, headers: headers);
      return id;
    }
    final token = client.token;
    if (token == null) throw StateError('The transfer session ended.');
    final task = DownloadTask(
      url: downloadUrl.toString(),
      filename: name,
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
    required FileBrowserClient client,
    required Uri downloadUrl,
    required String filename,
  }) async {
    final name = localDownloadName(filename);
    if (client.isOpenCloud) {
      final headers = _openCloudHeaders(client, downloadUrl);
      final generation = _generation;
      await _openCacheCleanup;
      final tmp = await getTemporaryDirectory();
      _checkGeneration(generation);
      final id = const Uuid().v4();
      final directory = Directory(p.join(tmp.path, _openDir, id));
      final task = OpenCloudDownloadTask(
        id: id,
        url: downloadUrl,
        target: File(p.join(directory.path, name)),
        partial: File(p.join(directory.path, '.$id.part')),
        onSessionExpired: client.onSessionExpired,
        freshHeaders: client is OpenCloudClient && client.oidcUserId != null
            ? client.freshHeaders
            : null,
      );
      _openCloudCacheDownloads.add(task);
      var handedOff = false;
      try {
        final file = await task.start(headers: headers);
        _checkGeneration(generation);
        if (file == null) throw StateError('Download failed.');
        handedOff = true;
        return file.path;
      } finally {
        _openCloudCacheDownloads.remove(task);
        if (!handedOff) await _deleteCacheDirectory(directory);
      }
    }
    final token = client.token;
    if (token == null) throw StateError('The transfer session ended.');
    final task = DownloadTask(
      url: downloadUrl.toString(),
      filename: name,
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

  Map<String, String> _openCloudHeaders(FileBrowserClient client, Uri url) {
    if (!client.isOpenCloud ||
        client.token == null ||
        !client.acceptsTransferUrl(url.toString(), upload: false)) {
      throw StateError('This transfer belongs to a different session.');
    }
    return Map.of(client.authHeaders);
  }

  bool _startOpenCloudDownload(OpenCloudDownloadTask task,
      {Map<String, String>? headers}) {
    final run = task.start(headers: headers);
    if (run == null) return false;
    _put(task.snapshot);
    unawaited(run);
    return true;
  }

  /// Restore records only after the original account has authenticated.
  Future<void> bindSession(
      DriveAccount account, FileBrowserClient client, bool remembered) async {
    _account = remembered && _prefs != null ? account : null;
    if (_account == null) return;
    final generation = _generation;
    final entries = await _journal.read(
        _owner, account, client is OpenCloudClient ? client.oidcUserId : null);
    _checkGeneration(generation);
    for (final entry in entries) {
      if (_chunkedTasks.containsKey(entry.id)) continue;
      try {
        final drive = entry.drive;
        final FileBrowserClient scoped;
        if (client.source == drive) {
          scoped = client;
        } else if (client is OpenCloudClient) {
          if (drive == null) throw const FormatException();
          scoped = client.forSource(drive);
        } else {
          scoped = FileBrowserClient(baseUrl: client.baseUrl)
            ..adoptToken(client.token!);
          if (drive != null) scoped.setSource(drive);
        }
        _attachUpload(
            client: scoped,
            source: entry.source,
            path: entry.path,
            overwrite: entry.overwrite,
            entry: entry,
            restoring: true);
      } on Object {
        // A removed Space or invalid checkpoint cannot target another drive.
        await _journal.remove(entry.id);
        _checkGeneration(generation);
      }
    }
  }

  /// Save queued work before the first network request. Temporary accounts
  /// keep their queue in memory until the session ends.
  Future<String> upload({
    required FileBrowserClient client,
    required String remotePath,
    required UploadSource source,
    required String token,
    bool override = false,
  }) async {
    final generation = _generation;
    final suspension = _suspensions;
    final account = _account;
    final size = switch (source) {
      UriUploadSource(:final size?) when size > 0 => size,
      _ => await _readerFor(source).length(),
    };
    _checkGeneration(generation);
    PendingUpload? entry;
    if (account != null) {
      entry = PendingUpload(
          owner: _owner,
          total: size,
          account: account,
          userId: client is OpenCloudClient ? client.oidcUserId : null,
          drive: client.source,
          path: remotePath,
          source: source,
          overwrite: override);
      await _journal.save(entry);
      _checkGeneration(generation);
    }
    return _attachUpload(
        client: client,
        source: source,
        path: remotePath,
        overwrite: override,
        queuedSize: size,
        restoring: suspension != _suspensions,
        entry: entry);
  }

  ChunkReader _readerFor(UploadSource source) => switch (source) {
        PathUploadSource(:final path) => FileChunkReader(path),
        UriUploadSource(:final uri) => UriChunkReader(_localTree, uri),
      };

  String _attachUpload({
    required FileBrowserClient client,
    required UploadSource source,
    required String path,
    required bool overwrite,
    required PendingUpload? entry,
    bool restoring = false,
    int queuedSize = -1,
  }) {
    final id = entry?.id ?? 'chunked-${const Uuid().v4()}';
    final generation = _generation;
    final cloud = client is OpenCloudClient ? client.uploadSessions : null;
    if (entry != null && cloud != null) {
      final session = entry.session;
      final saved = entry.tus;
      if (restoring && saved != null) {
        cloud.restore(path,
            session: session,
            offset: entry.offset,
            totalSize: entry.total,
            override: overwrite,
            checkpoint: saved);
      }
      cloud.watch(path, session: session, onCreated: () async {
        _checkGeneration(generation);
        entry.tus = cloud.checkpoint(path, session: session);
        await _journal.save(entry);
      });
      _unwatch[id] = () => cloud.unwatch(path, session: session);
    }
    // An interrupted Quantum POST may delete the server's temporary file.
    // Only tus lets us verify a remote offset after process death.
    // A document provider can replace bytes without changing its timestamp.
    // Start a new upload on Resume for mutable content URIs.
    final restartOnResume = client.isOpenCloud && source is UriUploadSource;
    final offset = cloud == null || restartOnResume ? 0 : entry?.offset ?? 0;
    final task = ChunkedUploadTask(
      client: client,
      remotePath: path,
      reader: _readerFor(source),
      queue: _uploadQueue,
      id: id,
      override: overwrite,
      session: entry?.session,
      queuedSize: queuedSize,
      restoredTotal: restoring ? entry?.total ?? queuedSize : null,
      restoredOffset: offset,
      restartOnResume: restartOnResume,
      checkpoint: entry == null
          ? null
          : (total, offset, resuming, isCurrent) async {
              final modified = switch (source) {
                PathUploadSource(:final path) =>
                  (await File(path).lastModified()).microsecondsSinceEpoch,
                UriUploadSource(:final uri) => await _localTree.modified(uri),
              };
              _checkGeneration(generation);
              if (!isCurrent()) return;
              if (resuming &&
                  entry.modified != null &&
                  entry.modified != modified) {
                throw const FormatException();
              }
              entry.modified = modified;
              _checkGeneration(generation);
              entry.total = total;
              entry.offset = offset;
              entry.tus = cloud?.checkpoint(path, session: entry.session);
              await _journal.save(entry);
            },
    );
    _chunkedTasks[id] = task;
    _chunkedSubs[id] = task.updates.listen((record) {
      if (generation != _generation) return;
      if (entry != null && !record.isActive) {
        unawaited(_journal.remove(id).catchError((Object _) {}));
      }
      _put(record);
    });
    _put(task.snapshot);
    if (!restoring) unawaited(task.start());
    return id;
  }

  /// Home and screen lock leave transfers running. Task removal and Android's
  /// foreground service time limit park the queue for manual resume.
  Future<void> suspend() async {
    _suspensions++;
    for (final task in _chunkedTasks.values) {
      task.suspend();
    }
    _notifications?.clear();
    await Future.wait([
      for (final task in _openCloudDownloads.values) task.pause(),
    ]);
  }

  /// Pause a download or a chunked upload.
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
      case OpenCloudDownloadRecord():
        return await _openCloudDownloads[record.id]?.pause() ?? false;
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
      case OpenCloudDownloadRecord():
        final task = _openCloudDownloads[record.id];
        return task != null &&
            task.snapshot.canResume &&
            _startOpenCloudDownload(task);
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
      case OpenCloudDownloadRecord():
        return await _openCloudDownloads[record.id]?.cancel() ?? false;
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
        if (client.isOpenCloud ||
            token == null ||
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
      case OpenCloudDownloadRecord():
        final task = _openCloudDownloads[record.id];
        if (task == null || !task.snapshot.canRetry) {
          throw StateError('This transfer is unavailable.');
        }
        _startOpenCloudDownload(task,
            headers: _openCloudHeaders(client, task.url));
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
    _openCloudDownloads.removeWhere((id, _) => !_records.containsKey(id));
    _emit();
  }

  /// Dispose and forget chunked engines whose id matches [gone].
  void _pruneChunked(bool Function(String id) gone, {bool preserve = false}) {
    final ids = _chunkedTasks.keys.where(gone).toList();
    for (final id in ids) {
      _chunkedSubs.remove(id)?.cancel();
      _unwatch.remove(id)?.call();
      _chunkedTasks.remove(id)?.dispose(preserve: preserve);
    }
  }

  /// Leave active and paused transfers on the account that started them.
  Future<bool> prepareAccountSwitch() async {
    bool inUse() =>
        _records.values.any((record) => record.isActive) ||
        _openCloudCacheDownloads.isNotEmpty;
    if (inUse()) return false;
    if (_prefs != null) {
      await FileDownloader().ready;
      for (final group in const [_group, _openGroup]) {
        if ((await FileDownloader().allTasks(group: group)).isNotEmpty) {
          return false;
        }
      }
    }
    if (inUse()) return false;
    await purgeAll();
    return true;
  }

  /// Rotate ownership before cancellation so late callbacks cannot restore old tasks.
  Future<void> purgeAll() async {
    _generation++;
    _owner = const Uuid().v4();
    _account = null;
    _notifications?.clear();
    final cancelDownloads = _cancelOpenCloudDownloads();
    for (final task in _chunkedTasks.values) {
      task.cancel();
    }
    _pruneChunked((_) => true);
    _records.clear();
    _sharedTargets.clear();
    _activeCount.value = 0;
    _emit();
    await cancelDownloads;
    await _prefs?.setTransferOwner(_owner);
    if (_prefs != null) await _journal.clear();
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

  Future<void> _cancelOpenCloudDownloads() async {
    final tasks = [..._openCloudDownloads.values, ..._openCloudCacheDownloads];
    _openCloudDownloads.clear();
    _openCloudCacheDownloads.clear();
    await Future.wait(tasks.map((task) => task.cancel()));
  }

  Future<void> _purgeCacheDirectory(String name) async {
    try {
      final tmp = await getTemporaryDirectory();
      await _deleteCacheDirectory(Directory(p.join(tmp.path, name)));
    } catch (_) {
      // Best-effort cleanup; a failure here is not user-visible.
    }
  }

  Future<void> _deleteCacheDirectory(Directory dir) async {
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } on FileSystemException {
      // Another cleanup may already have removed the directory.
    }
  }

  /// Stream of raw progress/status updates (retained for back-compat).
  Stream<TaskUpdate> get updates => FileDownloader().updates;

  void dispose() {
    _generation++;
    unawaited(_cancelOpenCloudDownloads());
    _updatesSub?.cancel();
    _lifecycle?.dispose();
    _notifications?.dispose();
    _pruneChunked((_) => true, preserve: _account != null);
    _recordsController.close();
    _activeCount.dispose();
    _uploadCompletions.dispose();
    _revision.dispose();
  }
}
