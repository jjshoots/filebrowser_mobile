import 'dart:async';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../api/filebrowser_client.dart';
import '../api/models.dart';
import '../auth/auth_controller.dart';
import '../data/local_tree.dart';
import '../data/preferences_store.dart';
import '../transfers/transfer_service.dart';
import '../transfers/upload_source.dart';
import 'ametsuyu_theme.dart';
import 'batch_ops.dart';
import 'breadcrumbs.dart';
import 'destination_picker.dart';
import 'drive_picker.dart';
import 'error_display.dart';
import 'health_screen.dart';
import 'image_gallery_screen.dart';
import 'item_actions.dart';
import 'login_screen.dart';
import 'resource_view.dart';
import 'search_screen.dart';
import 'selection_controller.dart';
import 'shares_screen.dart';
import 'status_screen.dart';
import 'text_viewer_screen.dart';
import 'transfers_screen.dart';
import 'upload_conflict.dart';
import 'video_player_screen.dart';

/// The snackbar text after a folder upload of [enqueued] files into [folder],
/// with [failed] files that could not be read. PURE, so the three cases are
/// unit-tested. (0, 0) cannot occur: an empty folder is reported earlier.
String folderUploadMessage(
    AppLocalizations loc, String folder, int enqueued, int failed) {
  if (enqueued == 0) {
    return loc
        .browserFolderUploadFailed(loc.browserFolderUploadUnreadable(failed));
  }
  return [
    loc.browserUploadingCountFrom(enqueued, folder),
    if (failed > 0) loc.browserFolderUploadUnreadable(failed),
  ].join(', ');
}

/// Browse the selected source and manage transfers and shared links.
class BrowserScreen extends StatelessWidget {
  const BrowserScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Each drive owns its listing, selection, and pending browser actions.
    final client = context.select((AuthController auth) => auth.client);
    return _DriveBrowser(key: ObjectKey(client));
  }
}

class _DriveBrowser extends StatefulWidget {
  const _DriveBrowser({super.key});

  @override
  State<_DriveBrowser> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<_DriveBrowser> {
  String _path = '/';
  late Future<FbResource> _listing;
  late Future<FbUsage?> _usage;
  late final _uploads = _transfers.uploadCompletions;
  Timer? _usageRefresh;
  late SortKey _sortKey;
  late bool _sortAsc;

  late bool _grid;
  int _tab = 0;
  final ScrollController _scrollController = ScrollController();

  // --- multiselect -----------------------------------------------------------
  // Selection state is factored into [SelectionController] (tracked by path so
  // it survives re-sorts/rebuilds). Tap/long-press funnel through
  // [_handleTap]/[_handleLongPress] and intercept when the mode is armed.
  final SelectionController _selection = SelectionController();

  // The currently displayed (sorted) listing, captured as the listing Future
  // resolves so the contextual app bar's 'select all' and the batch actions can
  // reach the items without re-reading the snapshot.
  List<FbResource> _visibleItems = const [];
  FbResource? _sortedListing;

  // A choice the user opted to apply to every remaining conflict in one batch
  // ("apply to all"); reset before each move/copy run.
  ConflictChoice? _bulkConflictChoice;

  // Inbound share (SEND / SEND_MULTIPLE) plumbing: a subscription for files
  // shared while the app is alive, plus a guard so two share events can't drive
  // overlapping destination pickers/upload runs at once.
  static const _incoming = OptionalMethodChannel('filebrowser_mobile/incoming');
  bool _handlingShare = false;
  bool _sharePending = false;

  PreferencesStore get _prefs => context.read<PreferencesStore>();

  AppLocalizations get _loc => AppLocalizations.of(context);

  /// Re-selecting the active key flips direction (like the web column headers);
  /// a new key sorts ascending. Persists the choice so it survives app restart.
  void _applySort(SortKey key) {
    setState(() {
      _sortedListing = null;
      if (_sortKey == key) {
        _sortAsc = !_sortAsc;
      } else {
        _sortKey = key;
        _sortAsc = true;
      }
    });
    _prefs.setSort(_sortKey, _sortAsc);
  }

  PopupMenuItem<SortKey> _sortMenuItem(SortKey key, String label) {
    final active = _sortKey == key;
    return PopupMenuItem<SortKey>(
      value: key,
      child: Row(
        children: [
          SizedBox(
            width: 22,
            child: active
                ? Icon(_sortAsc ? Icons.arrow_upward : Icons.arrow_downward,
                    size: 18)
                : null,
          ),
          const SizedBox(width: 8),
          Flexible(
              child: Text(label,
                  style: TextStyle(
                      fontWeight:
                          active ? FontWeight.bold : FontWeight.normal))),
        ],
      ),
    );
  }

  late final FileBrowserClient _client = context.read<AuthController>().client!;
  TransferService get _transfers => context.read<TransferService>();
  LocalTree get _localTree => context.read<LocalTree>();

  /// Per-item flows (download / open-with / share / rename / delete), shared
  /// with the viewer screens. Resolved on demand so it always reflects the
  /// current session (see [ItemActions.client]).
  ItemActions get _actions => ItemActions.of(context);

  /// Invalidates the on-screen listing after a viewer/sheet reported a
  /// server-side change (rename, delete, …).
  void _refreshAfterChange() {
    if (mounted) _open(_path);
  }

  @override
  void initState() {
    super.initState();
    // Seed the sort from the persisted preference so the user's last choice is
    // applied immediately on launch. context.read is allowed in initState.
    final sort = _prefs.sort;
    _grid = _prefs.gridView;
    _sortKey = sort.key;
    _sortAsc = sort.ascending;
    _listing = _client.listDirectory(_path);
    _usage = _loadUsage(refresh: false);
    _uploads.addListener(_onUploadComplete);
    _initShareIntake();
  }

  Future<FbUsage?> _loadUsage({bool refresh = true}) async {
    try {
      return await _client.diskUsage(refresh: refresh);
    } catch (_) {
      return null;
    }
  }

  void _onUploadComplete() {
    _usageRefresh?.cancel();
    _usageRefresh = Timer(const Duration(seconds: 1), () {
      setState(() {
        _usage = _loadUsage();
      });
    });
  }

  void _initShareIntake() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _incoming.setMethodCallHandler((_) => _handleSharedFiles());
      unawaited(_handleSharedFiles());
    });
  }

  @override
  void dispose() {
    _incoming.setMethodCallHandler(null);
    _uploads.removeListener(_onUploadComplete);
    _usageRefresh?.cancel();
    _selection.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _open(String path) {
    // Leaving the directory abandons any in-progress selection (paths are
    // directory-scoped). A same-path refresh keeps the mode so post-action
    // cleanup can prune the set itself.
    if (path != _path) _selection.exit();
    setState(() {
      if (path == _path) _usage = _loadUsage();
      _path = path;
      _sortedListing = null;
      _visibleItems = const [];
      _listing = _client.listDirectory(path);
    });
  }

  void _goUp() {
    if (_path == '/') return;
    final parent = p.dirname(_path);
    _open(parent == '.' ? '/' : parent);
  }

  Future<void> _addDrive() => Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const LoginScreen(adding: true)));

  Future<void> _switchDrive({bool refresh = false}) async {
    final auth = context.read<AuthController>();
    if (refresh || _client.isOpenCloud) {
      // Saved accounts stay reachable when the current server is offline.
      unawaited(auth.refreshSources().catchError((Object _) {}));
    }
    final add = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => const DrivePicker(),
    );
    if (mounted && add == true && auth.client == _client) await _addDrive();
  }

  // --- search ----------------------------------------------------------------

  /// Opens search scoped to the current directory and dispatches the picked hit
  /// through the browser's own flows (navigate / view / actions), so all of the
  /// viewer/action wiring stays in one place. Result paths from the server are
  /// relative to the search folder. [SearchScreen] resolves them to absolute paths.
  Future<void> _openSearch() async {
    final pick = await Navigator.of(context).push<SearchPick>(
      MaterialPageRoute(
        builder: (_) => SearchScreen(
            client: _client, root: _path, folderItems: _visibleItems),
      ),
    );
    if (pick == null || !mounted) return;
    if (pick.isDir) {
      _open(pick.path);
      return;
    }
    // A file: fetch its metadata (the resources endpoint returns a file's info),
    // then route exactly like a grid tap — viewer for media, action sheet else.
    final messenger = ScaffoldMessenger.of(context);
    final loc = _loc;
    try {
      final res = await _client.listDirectory(pick.path);
      if (!mounted) return;
      switch (res.activation) {
        case ResourceActivation.openFolder: // a file's listing is never a dir
        case ResourceActivation.openExternally:
          await _showActions(res);
        case ResourceActivation.viewImage:
          _openImage(res, [res]);
        case ResourceActivation.playVideo:
          _openVideo(res);
        case ResourceActivation.viewText:
          _openText(res);
      }
    } catch (e) {
      showErrorSnackBar(messenger,
          loc.browserCouldNotOpen(p.posix.basename(pick.path), '$e'));
    }
  }

  void _openStatus() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StatusScreen(
        client: _client,
        user: context.read<AuthController>().user,
      ),
    ));
  }

  // --- item activation -------------------------------------------------------
  // Single tap/long-press funnels (the selection seam): when selection mode
  // lands, intercept here to toggle selection instead of activating the item.

  void _handleTap(FbResource item, List<FbResource> all) {
    // While selecting, a tap toggles membership — even for folders (navigation
    // is suspended) — so the user can build a set without leaving the grid.
    if (_selection.active) {
      _selection.toggle(item.path);
      return;
    }
    // Folders navigate; media and text open the in-app viewer. Every other
    // file (pdf, audio, unknown types — [ResourceActivation.openExternally])
    // routes to the action sheet, whose primary action is "Open with…"
    // (hand-off to a native app). The sheet is kept as the tap target for
    // these files because, without an in-app viewer, the sheet is the only
    // place their per-file actions (and Details) remain reachable; viewers
    // host Details (and open-with) themselves.
    switch (item.activation) {
      case ResourceActivation.openFolder:
        _open(item.path);
      case ResourceActivation.viewImage:
        _openImage(item, all);
      case ResourceActivation.playVideo:
        _openVideo(item);
      case ResourceActivation.viewText:
        _openText(item);
      case ResourceActivation.openExternally:
        _showActions(item);
    }
  }

  void _openText(FbResource item) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => TextViewerScreen(
        client: _client,
        resource: item,
        actions: _actions,
        onChanged: _refreshAfterChange,
      ),
    ));
  }

  void _openImage(FbResource item, List<FbResource> all) {
    final images = all.where((e) => e.isImage && e.canDownload).toList();
    var index = images.indexWhere((e) => e.path == item.path);
    // When opened from search the image may not be among [all]; show it alone.
    if (index < 0) {
      images.insert(0, item);
      index = 0;
    }
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ImageGalleryScreen(
        client: _client,
        images: images,
        initialIndex: index,
        actions: _actions,
        onChanged: _refreshAfterChange,
      ),
    ));
  }

  void _openVideo(FbResource item) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => VideoPlayerScreen(
        // Quantum 2 rejects inline video downloads. The regular file URL
        // accepts the player's initial GET and byte ranges for seeking.
        url: _client.rawDownloadUri(item.path),
        headers: _client.authHeaders,
        title: item.name,
        resource: item,
        client: _client,
        actions: _actions,
        onChanged: _refreshAfterChange,
      ),
    ));
  }

  void _handleLongPress(FbResource item) {
    if (_selection.active) {
      _selection.toggle(item.path);
    } else {
      _selection.enter(item.path);
    }
  }

  // --- secondary actions -----------------------------------------------------

  /// The per-item action sheet ([ItemActions.showActionsSheet]); refreshes the
  /// listing when the chosen action changed the server (rename/delete).
  Future<void> _showActions(FbResource item) async {
    final changed = await _actions.showActionsSheet(context, item);
    if (changed) _refreshAfterChange();
  }

  /// Lets the user pick/change the default download save-location from the
  /// overflow menu, persisting it in [PreferencesStore.downloadDir].
  Future<void> _setDownloadFolder() async {
    final messenger = ScaffoldMessenger.of(context);
    final loc = _loc;
    final prefs = _prefs;
    final chosen = await FilePicker.getDirectoryPath();
    if (chosen == null) return;
    await prefs.setDownloadDir(chosen);
    messenger.showSnackBar(
        SnackBar(content: Text(loc.browserDownloadsSaveTo(chosen))));
  }

  // --- batch (multiselect) actions -------------------------------------------

  /// The selected paths resolved against the visible listing, preserving the
  /// grid's display order.
  List<FbResource> _selectedResources() {
    return _visibleItems.where((e) => _selection.isSelected(e.path)).toList();
  }

  Future<void> _deleteSelected() async {
    final items = _selectedResources();
    if (items.isEmpty) return;
    final loc = _loc;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(loc.browserDeleteCountTitle(items.length)),
        content: Text(loc.browserDeleteSelectedWarning),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(loc.actionCancel)),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(loc.actionDelete),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final failures = <String>[];
    for (final item in items) {
      try {
        await _client.delete(item.path);
      } catch (e) {
        failures.add('${item.name}: $e');
      }
    }
    if (!mounted) return;
    _selection.exit();
    _open(_path);
    if (failures.isNotEmpty) {
      showErrorSnackBar(messenger,
          loc.browserDeleteFailedFor(failures.length, failures.join('\n')));
    }
  }

  /// Downloads the selection as a single server-built zip via the raw multi-file
  /// endpoint (`?files=…&algo=zip`) — one background task instead of N — which
  /// also recurses folders for free. A lone file is fetched directly (no zip).
  Future<void> _downloadSelected() async {
    final items = _selectedResources();
    if (items.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final loc = _loc;
    if (items.length == 1 && !items.first.isDir) {
      _selection.exit();
      await _actions.download(context, items.first);
      return;
    }
    final choice = await _actions.chooseSaveLocation(context);
    if (choice == null || !mounted) return;
    final token = await _freshToken();
    if (!mounted) return;
    if (token == null) {
      showErrorSnackBar(messenger, loc.errorSessionExpiredDownload);
      return;
    }
    try {
      final url = _client.archiveUri(_path, items);
      final base = _path == '/' ? 'files' : p.posix.basename(_path);
      _selection.exit();
      await _transfers.download(
        client: _client,
        downloadUrl: url,
        filename: '$base.zip',
        directory: choice.directory,
      );
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
          content: Text(loc.browserDownloadingCountZip(items.length))));
    } catch (error) {
      if (mounted) showErrorSnackBar(messenger, '$error');
    }
  }

  Future<void> _moveOrCopySelected(TransferOp op) async {
    final items = _selectedResources();
    if (items.isEmpty) return;
    final loc = _loc;
    final movingDirs = op == TransferOp.move
        ? items.where((e) => e.isDir).map((e) => e.path).toSet()
        : const <String>{};
    final dest = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => DestinationPicker(
          client: _client,
          title: op == TransferOp.move ? loc.browserMoveTo : loc.browserCopyTo,
          confirmLabel:
              op == TransferOp.move ? loc.browserMoveHere : loc.browserCopyHere,
          initialPath: _path,
          canCreate: context.read<AuthController>().user?.canCreate ?? false,
          movingPaths: movingDirs,
          needsFiles: items.any((item) => !item.isDir),
          needsFolders: items.any((item) => item.isDir),
        ),
      ),
    );
    if (dest == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    _bulkConflictChoice = null;
    final result = await runTransferBatch(
      client: _client,
      op: op,
      items: items,
      destDir: dest,
      onConflict: _resolveConflict,
      moveIntoSelfError: loc.batchMoveIntoSelfError,
    );
    if (!mounted) return;
    _selection.exit();
    _open(_path);
    final verb =
        op == TransferOp.move ? loc.browserVerbMoved : loc.browserVerbCopied;
    if (result.failures.isNotEmpty) {
      showErrorSnackBar(
          messenger,
          loc.browserBatchFailedSummary(
              verb,
              result.succeeded,
              result.skipped,
              result.failures.length,
              result.failures
                  .map((f) => '${f.item.name}: ${f.error}')
                  .join('\n')));
    } else if (result.aborted) {
      // The user cancelled a mid-batch conflict prompt; the remainder was never
      // attempted, so spell out that it didn't complete.
      messenger.showSnackBar(SnackBar(
          content: Text(loc.browserBatchCancelledSummary(
              verb, result.succeeded, result.skipped))));
    } else {
      messenger.showSnackBar(SnackBar(
          content: Text(loc.browserBatchDoneSummary(
              verb,
              result.succeeded,
              result.skipped > 0
                  ? loc.browserSkippedSuffix(result.skipped)
                  : ''))));
    }
  }

  /// Per-item conflict prompt for move/copy. Offers overwrite / skip / keep-both
  /// and an "apply to all" toggle that remembers the choice for the rest of the
  /// batch. Returns null to abort the remainder.
  Future<ConflictChoice?> _resolveConflict(
      FbResource item, String targetPath) async {
    if (!mounted) return null;
    if (_bulkConflictChoice != null) return _bulkConflictChoice;
    final loc = _loc;
    var applyAll = false;
    final choice = await showDialog<ConflictChoice>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(loc.conflictTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(loc.conflictBody(item.name)),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: applyAll,
                onChanged: (v) => setLocal(() => applyAll = v ?? false),
                title: Text(loc.conflictApplyToAll),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(loc.actionCancel)),
            TextButton(
                onPressed: () => Navigator.pop(ctx, ConflictChoice.skip),
                child: Text(loc.actionSkip)),
            TextButton(
                onPressed: () => Navigator.pop(ctx, ConflictChoice.keepBoth),
                child: Text(loc.actionKeepBoth)),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, ConflictChoice.overwrite),
                child: Text(loc.actionOverwrite)),
          ],
        ),
      ),
    );
    if (applyAll && choice != null) _bulkConflictChoice = choice;
    return choice;
  }

  Future<void> _upload() async {
    // The folder the user was in when they asked, not after the picker.
    final destDir = _path;
    final result = await FilePicker.pickFiles(allowMultiple: true);
    if (result == null || !mounted) return;
    final pending = [
      for (final f in result.files)
        if (f.path != null) (source: PathUploadSource(f.path!), name: f.name),
    ];
    await _uploadFilesToDir(pending, destDir);
  }

  /// Recursively uploads a picked folder, recreating its subtree under the
  /// current directory. Every upload is sent in chunk mode, which does not
  /// create missing folders, so the whole subtree is created first (one
  /// request per distinct folder) and then each file is sent to its full
  /// relative path. The whole folder is one
  /// conflict unit: if a folder of the same name already exists the user is
  /// prompted once (overwrite / skip / keep-both renames the top folder).
  ///
  /// The folder is read through the Storage Access Framework ([LocalTree]):
  /// the picker's tree URI carries a read grant (persisted, so background
  /// uploads survive the activity), and every file is listed and uploaded by
  /// its content URI. No storage permission is needed. A `dart:io` walk of
  /// the same folder sees no media files the app did not create under scoped
  /// storage, which made a folder of photos look empty.
  ///
  /// A failed pick, listing or enqueue fails the whole folder. A file that
  /// cannot be read (its size cannot be measured) is counted and skipped, so
  /// one bad file does not leave the rest of the folder un-enqueued.
  ///
  /// The destination and the services are captured before the first await:
  /// the user may navigate while the picker, the walk or the session refresh
  /// runs, and the files must go where the user was (and was asked about).
  Future<void> _uploadFolder() async {
    final messenger = ScaffoldMessenger.of(context);
    final loc = _loc;
    final destDir = _path;
    final client = _client;
    final transfers = _transfers;
    final generation = transfers.generation;
    final localTree = _localTree;
    final ({int enqueued, int failed}) counts;
    var effectiveFolder = '';
    try {
      final root = await localTree.pick();
      if (root == null || !mounted) return;
      final folderName = root.name;

      // Resolve a clash on the destination folder name before walking it. Use
      // a fresh listing (not the possibly-stale on-screen snapshot) so the
      // overwrite/keep-both decision reflects the server's current contents.
      final existing = <String>{};
      try {
        final listing = await client.listDirectory(destDir);
        existing.addAll(listing.items.map((e) => e.name));
      } catch (_) {
        /* best-effort: unknown names fall through to override=false */
      }
      if (!mounted) return;
      effectiveFolder = folderName;
      var override = false;
      if (existing.contains(folderName)) {
        final decision = await _promptUploadConflict(folderName);
        if (decision == null || !mounted) return;
        switch (decision.choice) {
          case ConflictChoice.skip:
            return;
          case ConflictChoice.overwrite:
            override = true;
          case ConflictChoice.keepBoth:
            effectiveFolder = dedupedUploadName(existing, folderName);
        }
      }

      final files = await localTree.list(root.uri);
      if (!mounted) return;
      if (files.isEmpty) {
        messenger.showSnackBar(
            SnackBar(content: Text(loc.browserNoFilesFoundIn(folderName))));
        return;
      }

      final token = await _freshToken();
      if (token == null) {
        showErrorSnackBar(messenger, loc.errorSessionExpiredUpload);
        return;
      }
      if (transfers.generation != generation) return;
      counts = await _enqueueTree(
        generation: generation,
        client: client,
        transfers: transfers,
        files: files,
        destDir: destDir,
        folder: effectiveFolder,
        override: override,
        token: token,
      );
    } catch (e) {
      showErrorSnackBar(messenger, loc.browserFolderUploadFailed('$e'));
      return;
    }
    if (!mounted) return;
    final message = folderUploadMessage(
        loc, effectiveFolder, counts.enqueued, counts.failed);
    if (counts.enqueued == 0) {
      showErrorSnackBar(messenger, message);
    } else {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  /// Enqueues every file of a picked folder under [folder] in [destDir]. A
  /// file whose size cannot be measured ([LocalTreeException]) is counted in
  /// `failed` and skipped; any other error (e.g. the plugin's enqueue)
  /// propagates and fails the whole folder. Reads no screen state: everything
  /// comes in as arguments, captured before the caller's first await.
  Future<({int enqueued, int failed})> _enqueueTree({
    required FileBrowserClient client,
    required TransferService transfers,
    required int generation,
    required List<LocalTreeFile> files,
    required String destDir,
    required String folder,
    required bool override,
    required String token,
  }) async {
    // relativePath is `/`-separated with no leading `/` or `..`, so the
    // multi-segment name joins safely under the destination folder.
    final targets = [
      for (final f in files) _childPath(destDir, '$folder/${f.relativePath}'),
    ];
    // A single POST into a missing folder fails (500), so the whole tree is
    // created once, before anything is enqueued; a failure fails the folder.
    await client.ensureDirectories(targets.map(p.posix.dirname));
    var enqueued = 0, failed = 0;
    for (final (i, f) in files.indexed) {
      if (generation != transfers.generation) break;
      try {
        await transfers.upload(
          client: client,
          remotePath: targets[i],
          source: UriUploadSource(
            uri: f.uri,
            name: p.posix.basename(f.relativePath),
            size: f.size,
          ),
          token: token,
          override: override,
        );
        enqueued++;
      } on LocalTreeException {
        failed++;
      }
    }
    return (enqueued: enqueued, failed: failed);
  }

  /// Refreshes the session ([AuthController.ensureFreshSession]) so a long
  /// transfer carries a current token, then returns it (or null if the session
  /// is gone). Call immediately before enqueuing.
  Future<String?> _freshToken() async {
    // Read before the await: no context lookup after it.
    final auth = context.read<AuthController>();
    await auth.ensureFreshSession();
    return auth.client == _client ? _client.token : null;
  }

  /// Enqueues [files] into [destDir], resolving per-file name clashes against
  /// the destination's existing entries. On the first conflict the user picks
  /// overwrite / skip / keep-both (with an "apply to all" toggle for the rest of
  /// the batch); the concrete action + final name come from the pure
  /// [resolveUploadConflict]. Keep-both names also dedupe against each other
  /// within the same batch (the reserved-name [taken] set). Uploads pass
  /// `override=true` only for an explicit overwrite. [destDir] normally
  /// exists; when its listing answers 404 (removed on the server while the
  /// user was looking at it) it is created once, best-effort, before the
  /// enqueue.
  Future<void> _uploadFilesToDir(
      List<({UploadSource source, String name})> files, String destDir) async {
    if (files.isEmpty) return;
    if (files.any((f) => !isSafeFileName(f.name))) {
      showErrorSnackBar(ScaffoldMessenger.of(context), _loc.invalidFileName);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final loc = _loc;
    // Captured before the first await (see [_uploadFolder]).
    final client = _client;
    final transfers = _transfers;
    final generation = transfers.generation;

    // Snapshot the destination's current names so conflicts can be detected and
    // keep-both variants generated purely. A listing failure degrades to "no
    // known names" — uploads then go out with override=false, so the server
    // (which 409s on an un-overridden clash) still protects existing files.
    final taken = <String>{};
    var missing = false;
    try {
      final listing = await client.listDirectory(destDir);
      taken.addAll(listing.items.map((e) => e.name));
    } on DioException catch (e) {
      // 404: the folder was removed on the server while the user was looking
      // at it; a chunk-mode upload into it would fail (500), so it is created
      // below. Any other failure (e.g. offline) says nothing about it.
      missing = e.response?.statusCode == 404;
    } catch (_) {/* best-effort */}
    if (!mounted) return;

    final token = await _freshToken();
    if (token == null) {
      showErrorSnackBar(messenger, loc.errorSessionExpiredUpload);
      return;
    }
    if (generation != transfers.generation) return;
    if (missing) {
      // One try, best-effort like the listing: it must never block the
      // enqueue (an upload started offline is queued by the plugin and sent
      // when the network returns).
      try {
        await client.ensureDirectory(destDir);
      } catch (_) {/* best-effort */}
      if (!mounted) return;
    }

    ConflictChoice? bulk;
    var uploaded = 0, skipped = 0;
    for (final f in files) {
      // Determine the policy for this file: no clash needs none; otherwise reuse
      // the bulk choice or prompt for one.
      var policy = ConflictChoice.overwrite; // unused when there's no clash
      if (taken.contains(f.name)) {
        if (bulk != null) {
          policy = bulk;
        } else {
          if (!mounted) break;
          final decision = await _promptUploadConflict(f.name);
          if (decision == null) break; // user cancelled — stop the remainder
          policy = decision.choice;
          if (decision.applyAll) bulk = policy;
        }
      }
      final plan = resolveUploadConflict(
          existingNames: taken, desiredName: f.name, policy: policy);
      if (plan.action == UploadAction.skip) {
        skipped++;
        continue;
      }
      // Reserve the chosen name so a later same-named file in this batch clashes
      // (and dedupes) against it too.
      taken.add(plan.name);
      if (generation != transfers.generation) return;
      final target = _childPath(destDir, plan.name);
      await transfers.upload(
        client: client,
        remotePath: target,
        source: f.source,
        token: token,
        override: plan.action == UploadAction.overwrite,
      );
      uploaded++;
    }
    if (!mounted) return;
    final parts = [
      if (uploaded > 0) loc.browserUploadingCount(uploaded),
      if (skipped > 0) loc.browserSkippedCount(skipped),
    ];
    messenger.showSnackBar(SnackBar(
        content: Text(
            parts.isEmpty ? loc.browserNothingToUpload : parts.join(', '))));
  }

  /// Joins a child [name] onto a `/`-rooted [dir], yielding an absolute target.
  String _childPath(String dir, String name) {
    final joined = p.posix.join(dir == '/' ? '' : dir, name);
    return joined.startsWith('/') ? joined : '/$joined';
  }

  /// Prompts for an upload naming clash on [name]: overwrite / skip / keep-both,
  /// plus an "apply to all remaining" toggle. Returns null if the user cancels
  /// (which aborts the rest of the batch). Mirrors the move/copy
  /// [_resolveConflict] dialog.
  Future<({ConflictChoice choice, bool applyAll})?> _promptUploadConflict(
      String name) async {
    final loc = _loc;
    var applyAll = false;
    final choice = await showDialog<ConflictChoice>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(loc.conflictTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(loc.conflictBody(name)),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: applyAll,
                onChanged: (v) => setLocal(() => applyAll = v ?? false),
                title: Text(loc.conflictApplyToAll),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(loc.actionCancel)),
            TextButton(
                onPressed: () => Navigator.pop(ctx, ConflictChoice.skip),
                child: Text(loc.actionSkip)),
            TextButton(
                onPressed: () => Navigator.pop(ctx, ConflictChoice.keepBoth),
                child: Text(loc.actionKeepBoth)),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, ConflictChoice.overwrite),
                child: Text(loc.actionOverwrite)),
          ],
        ),
      ),
    );
    if (choice == null) return null;
    return (choice: choice, applyAll: applyAll);
  }

  /// Keep incoming files as Android content URIs until you choose a destination.
  Future<void> _handleSharedFiles() async {
    if (!mounted) return;
    if (_handlingShare) {
      _sharePending = true;
      return;
    }
    _handlingShare = true;
    try {
      final shared = await _incoming.invokeListMethod<Object?>('take');
      if (!mounted || shared == null || shared.isEmpty) return;
      final pending = <({UploadSource source, String name})>[];
      for (final entry in shared) {
        if (entry is! Map ||
            entry['name'] is! String ||
            entry['uri'] is! String) {
          throw const FormatException();
        }
        final name = entry['name'] as String;
        final uri = Uri.parse(entry['uri'] as String);
        if (!isSafeFileName(name) ||
            uri.scheme != 'content' ||
            uri.host.isEmpty) {
          throw const FormatException();
        }
        final size = entry['size'];
        pending.add((
          source: UriUploadSource(
              uri: uri,
              name: name,
              size: size is int && size >= 0 ? size : null),
          name: name,
        ));
      }
      final dest = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => DestinationPicker(
            client: _client,
            title: _loc.browserUploadCountTo(pending.length),
            confirmLabel: _loc.browserUploadHere,
            initialPath: _path,
            canCreate: context.read<AuthController>().user?.canCreate ?? false,
          ),
        ),
      );
      if (dest == null || !mounted) return;
      await _uploadFilesToDir(pending, dest);
      // Refresh if the share landed in the directory currently on screen.
      if (mounted && dest == _path) _open(_path);
    } on Exception {
      if (mounted) {
        showErrorSnackBar(
            ScaffoldMessenger.of(context), _loc.browserOnlyFilesUpload);
      }
    } finally {
      _handlingShare = false;
      if (_sharePending && mounted) {
        _sharePending = false;
        unawaited(_handleSharedFiles());
      }
    }
  }

  Future<void> _newFolder() async {
    final loc = _loc;
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(loc.browserNewFolder),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: loc.browserFolderNameLabel),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(loc.actionCancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(loc.actionCreate),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (!isSafeFileName(name)) {
      showErrorSnackBar(messenger, loc.invalidFileName);
      return;
    }
    final dir = p.posix.join(_path == '/' ? '' : _path, name);
    final target = dir.startsWith('/') ? dir : '/$dir';
    try {
      await _client.makeDirectory(target);
      if (mounted) _open(_path);
    } catch (e) {
      showErrorSnackBar(messenger, loc.browserCouldNotCreateFolder('$e'));
    }
  }

  Future<void> _showCreateMenu(FbResource? folder) async {
    final loc = _loc;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          children: [
            if (folder?.allows('C') ?? true)
              ListTile(
                leading: const Icon(Icons.upload_file),
                title: Text(loc.browserUploadFiles),
                subtitle: Text(loc.browserUploadFilesSubtitle),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _upload();
                },
              ),
            if ((folder?.allows('K') ?? true) && (folder?.allows('C') ?? true))
              ListTile(
                leading: const Icon(Icons.drive_folder_upload_outlined),
                title: Text(loc.browserUploadFolder),
                subtitle: Text(loc.browserUploadFolderSubtitle),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _uploadFolder();
                },
              ),
            if (folder?.allows('K') ?? true)
              ListTile(
                leading: const Icon(Icons.create_new_folder_outlined),
                title: Text(loc.browserNewFolder),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _newFolder();
                },
              ),
          ],
        ),
      ),
    );
  }

  // --- build -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider.value(
        value: _selection,
        child: FutureBuilder<FbResource>(
          future: _listing,
          builder: _buildBrowser,
        ),
      );

  Widget _buildBrowser(BuildContext context, AsyncSnapshot<FbResource> snap) {
    // FutureBuilder retains the previous folder while the next one loads.
    final waiting = snap.connectionState == ConnectionState.waiting;
    final listing = waiting ? null : snap.data;
    if (!identical(listing, _sortedListing)) {
      _sortedListing = listing;
      _visibleItems = listing?.sortedBy(_sortKey, _sortAsc) ?? const [];
    }
    final user = context.read<AuthController>().user;
    final selecting = context.select((SelectionController s) => s.active);
    final showCreate = _client.isOpenCloud
        ? listing != null && (listing.allows('C') || listing.allows('K'))
        : user != null && user.createPermission != false;
    return PopScope(
      canPop: !selecting && _tab == 0 && _path == '/',
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (selecting) {
          _selection.exit();
        } else if (_tab != 0) {
          setState(() => _tab = 0);
        } else {
          _goUp();
        }
      },
      child: Scaffold(
        appBar: _tab != 0
            ? null
            : selecting
                ? PreferredSize(
                    preferredSize: const Size.fromHeight(76),
                    child: Consumer<SelectionController>(
                      builder: (context, _, __) => _selectionAppBar(context),
                    ),
                  )
                : _searchBar(user),
        body: IndexedStack(
          index: _tab == 0 ? 0 : 1,
          children: [
            _files(showCreate, waiting, snap.error),
            if (_tab == 1) const TransfersScreen(),
            if (_tab == 2) SharesScreen(client: _client),
            if (_tab == 3) HealthScreen(onOpenStatus: _openStatus),
          ],
        ),
        bottomNavigationBar: selecting
            ? Selector<SelectionController, int>(
                selector: (_, s) =>
                    _client.isOpenCloud ? s.count : s.count.clamp(0, 2),
                builder: (context, _, __) => _selectionActionBar(context, user),
              )
            : Column(mainAxisSize: MainAxisSize.min, children: [
                if (_tab == 0)
                  FutureBuilder<FbUsage?>(
                    future: _usage,
                    builder: (context, snapshot) => snapshot.data == null
                        ? const SizedBox.shrink()
                        : _storageSummary(snapshot.data!),
                  ),
                _navigationBar(),
              ]),
        floatingActionButton: _tab == 0 && !selecting && showCreate
            ? FloatingActionButton(
                onPressed: () => _showCreateMenu(listing),
                tooltip: _loc.actionCreate,
                child: const Icon(Icons.add, size: 32),
              )
            : null,
      ),
    );
  }

  Widget _files(bool showCreate, bool waiting, Object? error) {
    final items = _visibleItems;
    final skipped = _sortedListing?.hasSkippedItems ?? false;
    return SafeArea(
      top: false,
      bottom: false,
      child: RefreshIndicator(
        onRefresh: () async {
          _open(_path);
          // FutureBuilder displays any error from the same request.
          await _listing.then<void>((_) {}, onError: (Object _) {});
        },
        child: CustomScrollView(
          // Restore the offset only when the folder has enough rows to scroll.
          key: waiting || error != null
              ? const ValueKey('loading')
              : PageStorageKey(
                  (_client.source, p.posix.normalize(_path), _grid)),
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _folderHeader()),
            if (skipped)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(_loc.skippedPaths,
                      style: Theme.of(context).textTheme.bodyMedium),
                ),
              ),
            if (waiting)
              const SliverToBoxAdapter(child: LinearProgressIndicator())
            else if (error != null)
              SliverFillRemaining(
                child: CopyableErrorView(
                  message: error.toString(),
                  onRetry: () => _open(_path),
                ),
              )
            else if (items.isEmpty && !skipped)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                    child: EmptyState(
                  icon: Icons.folder_open_rounded,
                  title: _loc.browserEmptyFolder,
                  hint: showCreate ? _loc.emptyFolderHint : null,
                )),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, showCreate ? 96 : 16),
                sliver: ResourceView(
                  grid: _grid,
                  items: items,
                  client: _client,
                  selecting: _selection.active,
                  onTap: (item) => _handleTap(item, items),
                  onLongPress: _handleLongPress,
                  onActions: _showActions,
                ),
              ),
          ],
        ),
      ),
    );
  }

  AppBar _searchBar(FbUser? user) {
    final saved = context.read<AuthController>().hasSavedLogin;
    final loc = _loc;
    final colors = Theme.of(context).colorScheme;
    return AppBar(
      automaticallyImplyLeading: false,
      toolbarHeight: 76,
      titleSpacing: 16,
      title: Material(
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        color: colors.surfaceContainerHighest,
        child: Row(children: [
          Expanded(
            child: InkWell(
              onTap: _openSearch,
              child: SizedBox(
                height: 56,
                child: Row(children: [
                  const SizedBox(width: 18),
                  const Icon(Icons.search_rounded),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text(loc.searchFiles,
                          style: Theme.of(context).textTheme.bodyLarge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis)),
                ]),
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: loc.browserMoreOptionsTooltip,
            position: PopupMenuPosition.under,
            onSelected: (v) {
              if (v == 'add') _addDrive();
              if (v == 'drive') _switchDrive(refresh: true);
              if (v == 'refresh') _open(_path);
              if (v == 'status') _openStatus();
              if (v == 'dlfolder') _setDownloadFolder();
              if (v == 'lock') context.read<AuthController>().signOut();
              if (v == 'forget') {
                context.read<AuthController>().signOut(forget: true);
              }
            },
            itemBuilder: (_) => [
              for (final (value, icon, label) in [
                ('drive', Icons.storage_rounded, loc.switchDrive),
                ('add', Icons.add_rounded, loc.addDrive),
                ('status', Icons.dns_outlined, loc.statusTitle),
                (
                  'dlfolder',
                  Icons.download_outlined,
                  loc.browserMenuDownloadFolder
                ),
                ('refresh', Icons.refresh, loc.browserRefreshTooltip),
                if (saved)
                  (
                    'lock',
                    Icons.lock_outline,
                    loc.lockWithUser(user?.username ?? '')
                  ),
                (
                  'forget',
                  Icons.logout,
                  saved ? loc.actionSignOutForget : loc.actionSignOut
                ),
              ])
                PopupMenuItem(
                  value: value,
                  child: Row(children: [
                    Icon(icon, size: 22),
                    const SizedBox(width: 12),
                    Expanded(child: Text(label)),
                  ]),
                ),
            ],
            child: const Padding(
                padding: EdgeInsets.all(10), child: AmetsuyuAvatar()),
          ),
        ]),
      ),
    );
  }

  Widget _folderHeader() {
    final theme = Theme.of(context);
    final loc = _loc;
    final labels = {
      SortKey.name: loc.sortName,
      SortKey.size: loc.sortSize,
      SortKey.modified: loc.sortDateModified,
    };
    final root = _path == '/';
    final parent = p.posix.dirname(_path);
    final auth = context.watch<AuthController>();
    final account = auth.currentAccount;
    final drive = _client.source == null
        ? loc.myFiles
        : auth.sourceLabel(_client.source!);
    final canSwitch = account != null;
    final picker = canSwitch
        ? Tooltip(
            message: loc.switchDrive,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: _selection.active ? null : _switchDrive,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                    child: Text(drive,
                        style: root
                            ? theme.textTheme.headlineLarge
                            : theme.textTheme.titleMedium
                                ?.copyWith(color: theme.colorScheme.primary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.expand_more_rounded,
                      size: root ? 28 : 20, color: theme.colorScheme.primary),
                ]),
              ),
            ),
          )
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!root && parent != '/')
          Row(children: [
            if (picker != null)
              ConstrainedBox(
                constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.5),
                child: picker,
              ),
            Flexible(
              child: Breadcrumbs(
                  path: parent,
                  rootLabel: loc.myFiles,
                  onTap: _open,
                  showRoot: picker == null),
            ),
          ])
        else if (picker != null)
          picker,
        if (account != null &&
            (auth.otherAccounts.isNotEmpty || auth.hasNickname(account)))
          Text('${auth.connectionName(account)} · ${accountAddress(account)}',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        if (!root || picker == null)
          Row(children: [
            if (!root)
              IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: loc.browserUpTooltip,
                onPressed: _goUp,
              ),
            Expanded(
                child: Text(
                    root
                        ? _client.sourceName ?? loc.myFiles
                        : p.posix.basename(_path),
                    style: theme.textTheme.headlineLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis)),
          ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
              child: Align(
            alignment: Alignment.centerLeft,
            child: PopupMenuButton<SortKey>(
              onSelected: _applySort,
              tooltip: loc.browserSortTooltip,
              position: PopupMenuPosition.under,
              itemBuilder: (_) => [
                for (final entry in labels.entries)
                  _sortMenuItem(entry.key, entry.value),
              ],
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: ShapeDecoration(
                    shape: const StadiumBorder(),
                    color: theme.colorScheme.surfaceContainerHigh),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                      child: Text(labels[_sortKey]!,
                          style: theme.textTheme.labelLarge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 6),
                  Icon(
                      _sortAsc
                          ? Icons.arrow_upward_rounded
                          : Icons.arrow_downward_rounded,
                      size: 18),
                ]),
              ),
            ),
          )),
          const SizedBox(width: 10),
          _viewButton(false, loc.listView, Icons.view_list_rounded),
          const SizedBox(width: 3),
          _viewButton(true, loc.gridView, Icons.grid_view_rounded),
        ]),
      ]),
    );
  }

  Widget _viewButton(bool grid, String label, IconData icon) {
    final active = _grid == grid;
    final colors = Theme.of(context).colorScheme;
    const outer = Radius.circular(26);
    const inner = Radius.circular(6);
    return Semantics(
      selected: active,
      child: IconButton(
        style: IconButton.styleFrom(
          minimumSize: const Size(56, 48),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.horizontal(
            left: !grid || active ? outer : inner,
            right: grid || active ? outer : inner,
          )),
          backgroundColor:
              active ? colors.primary : colors.surfaceContainerHigh,
          foregroundColor: active ? colors.onPrimary : colors.onSurfaceVariant,
        ),
        onPressed: () {
          if (active) return;
          setState(() => _grid = grid);
          unawaited(_prefs.setGridView(grid));
        },
        tooltip: label,
        icon: Icon(icon),
      ),
    );
  }

  Widget _storageSummary(FbUsage usage) {
    final theme = Theme.of(context);
    final total = usage.totalHuman;
    final used = usage.usedHuman;
    final unit = total.substring(total.lastIndexOf(' '));
    final compact = used.endsWith(unit)
        ? used.substring(0, used.length - unit.length)
        : used;
    return SafeArea(
      top: false,
      bottom: false,
      minimum: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      child: Center(
        child: Semantics(
          excludeSemantics: true,
          label: _loc.statusUsedOfTotal(
              used, total, (usage.usedFraction * 100).toStringAsFixed(1)),
          value: _loc.statusFree(usage.freeHuman),
          child: IntrinsicWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_loc.browserStorage(compact, total, usage.freeHuman),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                    value: usage.usedFraction, minHeight: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _navigationBar() {
    final loc = _loc;
    return NavigationBar(
      selectedIndex: _tab,
      onDestinationSelected: (value) => setState(() => _tab = value),
      destinations: [
        NavigationDestination(
          icon: const Icon(Icons.folder_outlined),
          selectedIcon: const Icon(Icons.folder_rounded),
          label: loc.breadcrumbsRoot,
        ),
        NavigationDestination(
          icon: ValueListenableBuilder<int>(
            valueListenable: _transfers.activeCount,
            builder: (context, count, _) {
              return Badge.count(
                count: count,
                isLabelVisible: count > 0,
                child: const Icon(Icons.swap_vert_rounded),
              );
            },
          ),
          label: loc.transfersTitle,
        ),
        NavigationDestination(
            icon: const Icon(Icons.link_rounded), label: loc.linksTab),
        NavigationDestination(
          icon: const Icon(Icons.monitor_heart_outlined),
          selectedIcon: const Icon(Icons.monitor_heart_rounded),
          label: loc.healthTab,
        ),
      ],
    );
  }

  AppBar _selectionAppBar(BuildContext context) {
    final loc = _loc;
    final total = _visibleItems.length;
    final allSelected = total > 0 && _selection.count >= total;
    return AppBar(
      toolbarHeight: 76,
      leading: IconButton(
        icon: const Icon(Icons.close),
        tooltip: loc.browserExitSelectionTooltip,
        onPressed: _selection.exit,
      ),
      title: Text(loc.browserSelectedCount(_selection.count)),
      actions: [
        IconButton(
          tooltip: allSelected ? loc.browserDeselectAll : loc.browserSelectAll,
          icon: Icon(allSelected ? Icons.deselect : Icons.select_all),
          onPressed: total == 0
              ? null
              : () => allSelected
                  ? _selection.clear()
                  : _selection.selectAll(_visibleItems.map((e) => e.path)),
        ),
      ],
    );
  }

  /// Only users with modify access can change the selected files.
  Widget _selectionActionBar(BuildContext context, FbUser? user) {
    final loc = _loc;
    final canModify = user?.canModify ?? false;
    final has = _selection.count > 0;
    final single = _selection.count == 1;
    final selected =
        _client.isOpenCloud ? _selectedResources() : const <FbResource>[];
    bool permitted(String flag) => selected.every((item) => item.allows(flag));
    final readable = selected.every((item) => item.canDownload);
    final canShare = selected.isEmpty ||
        (single && selected.single.canShareLink) ||
        (readable && selected.every((item) => !item.isDir));
    final canDownload = has &&
        readable &&
        (selected.length == 1 && !selected.single.isDir ||
            selected.every((item) => item.davId != null));
    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(8, 6, 8, 10),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(32),
        clipBehavior: Clip.antiAlias,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _barAction(Icons.download_outlined, loc.actionDownload,
                canDownload ? _downloadSelected : null),
            _barAction(Icons.share_outlined, loc.actionShare,
                has && canShare ? _shareSelected : null),
            _barAction(Icons.drive_file_rename_outline, loc.actionRename,
                single && canModify && permitted('N') ? _renameSelected : null),
            _barAction(
                Icons.drive_file_move_outlined,
                loc.actionMove,
                has && canModify && permitted('V')
                    ? () => _moveOrCopySelected(TransferOp.move)
                    : null),
            _barAction(
                Icons.copy_outlined,
                loc.actionCopy,
                has && canModify && readable
                    ? () => _moveOrCopySelected(TransferOp.copy)
                    : null),
            _barAction(Icons.delete_outline, loc.actionDelete,
                has && canModify && permitted('D') ? _deleteSelected : null),
          ],
        ),
      ),
    );
  }

  /// Renames the lone selected item, then leaves selection mode. Reuses the
  /// per-item [ItemActions.rename] flow so folders and media (whose tile tap
  /// navigates or opens a viewer) remain renameable from the selection bar.
  Future<void> _renameSelected() async {
    final items = _selectedResources();
    if (items.length != 1) return;
    final item = items.single;
    _selection.exit();
    final changed = await _actions.rename(context, item);
    if (changed) _refreshAfterChange();
  }

  /// Opens the share chooser (link vs. send copies) for the selection, then
  /// leaves selection mode. Works for any number of items; the chooser itself
  /// disables the methods that don't apply ([ItemActions.showShareChooser]).
  Future<void> _shareSelected() async {
    final items = _selectedResources();
    if (items.isEmpty) return;
    _selection.exit();
    await _actions.showShareChooser(context, items);
  }

  Widget _barAction(IconData icon, String label, VoidCallback? onPressed) {
    final compact = MediaQuery.sizeOf(context).width < 480 ||
        MediaQuery.textScalerOf(context).scale(12) > 14;
    return Expanded(
      child: Tooltip(
        message: label,
        child: TextButton(
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            minimumSize: const Size(48, 56),
            foregroundColor: icon == Icons.delete_outline
                ? Theme.of(context).colorScheme.error
                : null,
          ),
          onPressed: onPressed,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 23),
            if (!compact) Text(label, style: const TextStyle(fontSize: 11)),
          ]),
        ),
      ),
    );
  }
}
