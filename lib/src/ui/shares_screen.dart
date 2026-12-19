import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/app_localizations.dart';
import '../api/filebrowser_client.dart';
import '../api/models.dart';
import '../api/share_link.dart';
import 'ametsuyu_theme.dart';
import 'error_display.dart';
import 'share_dialog.dart';

/// Displays and manages the public links returned by the connected server.
class SharesScreen extends StatefulWidget {
  const SharesScreen({super.key, required this.client});

  final FileBrowserClient client;

  @override
  State<SharesScreen> createState() => _SharesScreenState();
}

class _SharesScreenState extends State<SharesScreen> {
  late Future<List<FbShare>> _shares;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SharesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.client, widget.client)) _load();
  }

  void _load() {
    _shares = widget.client.listShares();
  }

  void _reload() => setState(_load);

  Future<void> _delete(FbShare share) async {
    final loc = AppLocalizations.of(context);
    final client = widget.client;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(loc.sharesDeleteTitle),
        content: Text(loc.sharesDeleteBody(share.path)),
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
    if (ok != true || !mounted || !identical(client, widget.client)) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await client.deleteShare(share.hash);
      if (mounted && identical(client, widget.client)) _reload();
    } catch (e) {
      if (mounted && messenger.mounted && identical(client, widget.client)) {
        showErrorSnackBar(messenger, loc.sharesCouldNotDelete('$e'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
          toolbarHeight: 80,
          title: Text(loc.sharesTitle,
              style: Theme.of(context).textTheme.headlineLarge)),
      body: RefreshIndicator(
        onRefresh: () async => _reload(),
        child: FutureBuilder<List<FbShare>>(
          future: _shares,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return CopyableErrorView(
                  message: snap.error.toString(), onRetry: _reload);
            }
            final shares = snap.data ?? const [];
            if (shares.isEmpty) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  EmptyState(
                      icon: Icons.link_rounded,
                      title: loc.sharesEmpty,
                      hint: loc.sharesEmptyHint),
                ],
              );
            }
            return ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              itemCount: shares.length,
              separatorBuilder: (_, __) => const SizedBox(height: 6),
              itemBuilder: (_, i) => Card(
                clipBehavior: Clip.antiAlias,
                child: _ShareTile(
                  share: shares[i],
                  baseUrl: widget.client.baseUrl,
                  onDelete: () => _delete(shares[i]),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ShareTile extends StatelessWidget {
  const _ShareTile({
    required this.share,
    required this.baseUrl,
    required this.onDelete,
  });

  final FbShare share;
  final String baseUrl;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final url = publicShareUrl(baseUrl, share.hash, webUrl: share.webUrl);
    final scheme = Theme.of(context).colorScheme;
    final expired = share.isExpired;
    return ListTile(
      isThreeLine: true,
      leading: CircleAvatar(
          backgroundColor:
              expired ? scheme.errorContainer : scheme.primaryContainer,
          child: Icon(share.hasPassword ? Icons.lock : Icons.link,
              color: expired
                  ? scheme.onErrorContainer
                  : scheme.onPrimaryContainer)),
      title: Text(share.path, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            humanizeShareExpiry(share),
            style: TextStyle(
                color: expired ? scheme.error : scheme.onSurfaceVariant,
                fontWeight: expired ? FontWeight.bold : null),
          ),
          const SizedBox(height: 2),
          Text(url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: scheme.primary)),
        ],
      ),
      trailing: PopupMenuButton<String>(
        tooltip: loc.sharesActionsTooltip,
        onSelected: (v) {
          switch (v) {
            case 'copy':
              Clipboard.setData(ClipboardData(text: url));
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(loc.shareLinkCopied),
                  duration: const Duration(seconds: 2)));
            case 'share':
              SharePlus.instance.share(ShareParams(text: url));
            case 'open':
              showShareResultDialog(context, baseUrl: baseUrl, share: share);
            case 'delete':
              onDelete();
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
              value: 'copy',
              child: ListTile(
                  leading: const Icon(Icons.copy),
                  title: Text(loc.sharesCopyLink))),
          PopupMenuItem(
              value: 'share',
              child: ListTile(
                  leading: const Icon(Icons.share_outlined),
                  title: Text(loc.actionShare))),
          PopupMenuItem(
              value: 'open',
              child: ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: Text(loc.actionDetails))),
          PopupMenuItem(
              value: 'delete',
              child: ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: Text(loc.actionDelete))),
        ],
      ),
      onTap: () =>
          showShareResultDialog(context, baseUrl: baseUrl, share: share),
    );
  }
}
