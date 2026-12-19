import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../l10n/app_localizations.dart';
import '../api/filebrowser_client.dart';
import '../api/models.dart';
import 'ametsuyu_theme.dart';
import 'error_display.dart';
import 'resource_view.dart';

/// Use the same file types and thumbnails as the folder browser.
FbResource searchResource(FbSearchResult hit, {String root = '/'}) =>
    FbResource(
      path: resolveSearchPath(root, hit.path),
      name: hit.name,
      size: 0,
      isDir: hit.isDir,
      davPermissions: hit.davPermissions,
    );

/// Resolve a search hit relative to the folder you searched.
String resolveSearchPath(String root, String relative) {
  var rel = relative;
  while (rel.startsWith('/')) {
    rel = rel.substring(1);
  }
  while (rel.length > 1 && rel.endsWith('/')) {
    rel = rel.substring(0, rel.length - 1);
  }
  final base = root.isEmpty ? '/' : root;
  if (rel.isEmpty) return base;
  return p.posix.join(base, rel);
}

/// The browser's hand-off when the user picks a search hit: the absolute server
/// [path] and whether it is a directory. The browser dispatches (navigate vs.
/// fetch+activate) — keeping all viewer/action wiring in one place.
typedef SearchPick = ({String path, bool isDir});

/// Full-screen search scoped to [root] (the directory the browser was showing).
///
/// Debounces input, calls `client.search(root, query)`, and renders hits with a
/// type icon / media thumbnail, the file name, and its parent directory. Tapping
/// a hit pops the screen returning a [SearchPick] so the browser can navigate
/// into folders or open files via its existing flows. Empty-query / no-results /
/// error (copyable) states are all handled.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.client,
    required this.root,
    this.folderItems = const [],
  });

  /// Files the browser already lists in [root].
  final List<FbResource> folderItems;

  final FileBrowserClient client;

  /// Absolute server path of the directory the search is scoped to.
  final String root;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  CancelToken? _pending;

  /// Monotonic id so a slow earlier search can't overwrite a newer result set.
  int _requestId = 0;

  /// Live text in the field, updated synchronously on every keystroke — drives
  /// the clear (X) affordance so it tracks the input without the debounce lag.
  String _liveText = '';

  /// The query the currently-shown results/empty-state reflect (set in [_run],
  /// i.e. after the debounce). Distinct from [_liveText] on purpose.
  String _query = '';
  bool _loading = false;
  String? _error;
  bool _folderOnly = false;
  List<FbResource> _results = const [];

  static const _debounceDelay = Duration(milliseconds: 350);

  /// Quantum's search rejects queries shorter than this (HTTP 400, "query is
  /// too short"), so we hold off firing one and keep prompting the user instead.
  static const _minQueryLen = 3;

  @override
  void dispose() {
    _debounce?.cancel();
    _pending?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _pending?.cancel();
    _requestId++;
    setState(() => _liveText = value);
    _debounce?.cancel();
    _debounce = Timer(_debounceDelay, () => _run(value));
  }

  /// Manual submit / clear: skip the debounce and run immediately, cancelling
  /// any pending timer so a stale duplicate request can't fire afterwards.
  void _runNow(String value) {
    _debounce?.cancel();
    setState(() => _liveText = value);
    _run(value);
  }

  Future<void> _run(String raw) async {
    _pending?.cancel();
    final id = ++_requestId;
    final query = raw.trim();
    setState(() {
      _query = query;
      _folderOnly = false;
      _error = null;
    });
    if (query.length < _minQueryLen) {
      // Too short for the server to accept: clear results and let the body show
      // the "keep typing" hint rather than firing a doomed 400 request.
      setState(() {
        _loading = false;
        _results = const [];
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final token = _pending = CancelToken();
      final hits =
          await widget.client.search(widget.root, query, cancelToken: token);
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        _results =
            hits.map((hit) => searchResource(hit, root: widget.root)).toList();
        if (widget.client.isOpenCloud) {
          // Include new files while OpenCloud updates its search index.
          final paths = _results.map((item) => item.path).toSet();
          final term = query.toLowerCase();
          _results.addAll(widget.folderItems.where((item) =>
              item.lowercaseName.contains(term) && !paths.contains(item.path)));
        }
      });
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        // Keep folder search available if the server rejects the query.
        if (e is DioException &&
            e.response?.statusCode == 400 &&
            widget.folderItems.isNotEmpty) {
          final term = query.toLowerCase();
          _folderOnly = true;
          _results = widget.folderItems
              .where((item) => item.lowercaseName.contains(term))
              .toList();
        } else {
          _error = e.toString();
        }
      });
    } finally {
      if (id == _requestId) _pending = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final rootLabel = widget.root == '/'
        ? loc.breadcrumbsRoot
        : p.posix.basename(widget.root);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 80,
        titleSpacing: 0,
        actions: const [SizedBox(width: 16)],
        title: TextField(
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            filled: true,
            fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(32),
                borderSide: BorderSide.none),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(32),
                borderSide: BorderSide.none),
            hintText: loc.searchHint(rootLabel),
            suffixIcon: _liveText.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.clear),
                    tooltip: loc.searchClearTooltip,
                    onPressed: () {
                      _controller.clear();
                      _runNow('');
                    },
                  ),
          ),
          onChanged: _onChanged,
          onSubmitted: _runNow,
        ),
      ),
      body: _body(loc),
    );
  }

  Widget _body(AppLocalizations loc) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return CopyableErrorView(
        message: _error!,
        onRetry: () => _run(_query),
      );
    }
    if (_query.length < _minQueryLen) {
      return _Hint(
          icon: Icons.search,
          text: _query.isEmpty
              ? loc.searchTypeToSearch
              : loc.searchKeepTyping(_minQueryLen));
    }
    return CustomScrollView(
      slivers: [
        if (_folderOnly)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Text(loc.searchFolderOnly,
                  style: Theme.of(context).textTheme.bodyMedium),
            ),
          ),
        if (_results.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: EmptyState(
                  icon: Icons.search_off, title: loc.searchNoResults(_query)),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            sliver: SliverList.separated(
              itemCount: _results.length,
              separatorBuilder: (_, __) => const SizedBox(height: 4),
              itemBuilder: (_, i) {
                final item = _results[i];
                return _ResultTile(
                  result: item,
                  client: widget.client,
                  onTap: () => Navigator.of(context)
                      .pop<SearchPick>((path: item.path, isDir: item.isDir)),
                );
              },
            ),
          ),
      ],
    );
  }
}

/// One search hit: type icon (or media thumbnail), name, and parent directory.
class _ResultTile extends StatelessWidget {
  const _ResultTile({
    required this.result,
    required this.client,
    required this.onTap,
  });

  final FbResource result;
  final FileBrowserClient client;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final parent = p.posix.dirname(result.path);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox.square(
              dimension: 44, child: FilePreview(item: result, client: client)),
        ),
        title: Text(result.displayName, overflow: TextOverflow.ellipsis),
        subtitle: Text(parent, overflow: TextOverflow.ellipsis),
        onTap: onTap,
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child:
            SingleChildScrollView(child: EmptyState(icon: icon, title: text)),
      );
}
