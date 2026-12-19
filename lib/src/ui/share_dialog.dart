import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/app_localizations.dart';
import '../api/filebrowser_client.dart';
import '../api/models.dart';
import '../api/share_link.dart';
import 'error_display.dart';

/// Prompts for link options and displays the resulting public link for [item].
/// Returns true when the server creates the link.
Future<bool> showCreateShareDialog(
  BuildContext context, {
  required FileBrowserClient client,
  required FbResource item,
}) async {
  final options = await showDialog<_ShareOptions>(
    context: context,
    builder: (_) =>
        _ShareOptionsDialog(name: item.name, openCloud: client.isOpenCloud),
  );
  if (options == null || !context.mounted) return false;

  final messenger = ScaffoldMessenger.of(context);
  final loc = AppLocalizations.of(context);
  final expiry = options.date == null
      ? shareExpiryParams(options.amount, options.unit)
      : (expires: options.date, unit: 'date');
  FbShare share;
  try {
    share = await client.createShare(
      item.path,
      password: options.password.isEmpty ? null : options.password,
      expires: expiry.expires,
      unit: expiry.unit,
    );
  } catch (e) {
    if (context.mounted && messenger.mounted) {
      showErrorSnackBar(messenger, loc.shareCouldNotCreate('$e'));
    }
    return false;
  }
  if (!context.mounted) return true;

  await showShareResultDialog(context, baseUrl: client.baseUrl, share: share);
  return true;
}

/// Shows the public link for an existing/just-created [share]: the URL, a Copy
/// button (Clipboard) and a system share-sheet, plus password/expiry status.
/// Extracted so the manage-shares screen can reuse it.
Future<void> showShareResultDialog(
  BuildContext context, {
  required String baseUrl,
  required FbShare share,
}) {
  final url = publicShareUrl(baseUrl, share.hash, webUrl: share.webUrl);
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(AppLocalizations.of(ctx).browserShareLink),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(url, style: const TextStyle(fontFamily: 'monospace')),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(share.hasPassword ? Icons.lock : Icons.lock_open,
                  size: 16, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(share.hasPassword
                  ? AppLocalizations.of(ctx).sharePasswordProtected
                  : AppLocalizations.of(ctx).shareNoPassword),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(Icons.schedule,
                  size: 16, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Flexible(child: Text(humanizeShareExpiry(share))),
            ],
          ),
        ],
      ),
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.share_outlined, size: 18),
          label: Text(AppLocalizations.of(ctx).actionShare),
          onPressed: () => SharePlus.instance.share(ShareParams(text: url)),
        ),
        TextButton.icon(
          icon: const Icon(Icons.copy, size: 18),
          label: Text(AppLocalizations.of(ctx).actionCopy),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: url));
            ScaffoldMessenger.of(ctx).showSnackBar(
              SnackBar(
                  content: Text(AppLocalizations.of(ctx).shareLinkCopied),
                  duration: const Duration(seconds: 2)),
            );
          },
        ),
        FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(AppLocalizations.of(ctx).actionDone)),
      ],
    ),
  );
}

/// User's create-share choices (password + expiry amount/unit).
class _ShareOptions {
  const _ShareOptions(this.password, this.amount, this.unit, this.date);
  final String? date;
  final String password;
  final int amount;
  final ShareExpiryUnit unit;
}

class _ShareOptionsDialog extends StatefulWidget {
  const _ShareOptionsDialog({required this.name, required this.openCloud});
  final String name;
  final bool openCloud;

  @override
  State<_ShareOptionsDialog> createState() => _ShareOptionsDialogState();
}

class _ShareOptionsDialogState extends State<_ShareOptionsDialog> {
  final _password = TextEditingController();
  final _amount = TextEditingController(text: '7');
  ShareExpiryUnit _unit = ShareExpiryUnit.never;
  bool _obscure = true;
  bool _passwordMissing = false;
  DateTime? _date;
  String? _amountError;

  @override
  void dispose() {
    _password.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final timed = _unit != ShareExpiryUnit.never;
    return AlertDialog(
      scrollable: true,
      title: Text(loc.browserShareLink),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w500)),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: _obscure,
            onChanged: (_) {
              if (_passwordMissing) setState(() => _passwordMissing = false);
            },
            decoration: InputDecoration(
              labelText: widget.openCloud
                  ? loc.loginPasswordLabel
                  : loc.shareDialogPasswordLabel,
              errorText: _passwordMissing ? loc.loginValidationRequired : null,
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                tooltip:
                    _obscure ? loc.loginShowPassword : loc.loginHidePassword,
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (widget.openCloud) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.calendar_today_outlined),
              title: Text(loc.shareDialogExpiryLabel),
              subtitle: Text(_date == null
                  ? ShareExpiryUnit.never.label
                  : MaterialLocalizations.of(context).formatMediumDate(_date!)),
              trailing: _date == null
                  ? null
                  : IconButton(
                      tooltip:
                          MaterialLocalizations.of(context).deleteButtonTooltip,
                      icon: const Icon(Icons.clear),
                      onPressed: () => setState(() => _date = null),
                    ),
              onTap: () async {
                final now = DateTime.now().toUtc();
                final today = DateTime(now.year, now.month, now.day);
                final picked = await showDatePicker(
                    context: context,
                    firstDate: today,
                    currentDate: today,
                    initialDate: _date?.isAfter(today) == true ? _date : today,
                    lastDate: DateTime(9999, 12, 31));
                if (picked != null && mounted) setState(() => _date = picked);
              },
            ),
            Text(loc.shareOpenCloudExpiry,
                style: Theme.of(context).textTheme.bodySmall),
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (timed) ...[
                  SizedBox(
                    width: 72,
                    child: TextField(
                      controller: _amount,
                      keyboardType: TextInputType.number,
                      onChanged: (_) {
                        if (_amountError != null) {
                          setState(() => _amountError = null);
                        }
                      },
                      decoration: InputDecoration(
                        labelText: loc.shareDialogExpiresLabel,
                        errorText: _amountError,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: DropdownButtonFormField<ShareExpiryUnit>(
                    initialValue: _unit,
                    decoration:
                        InputDecoration(labelText: loc.shareDialogExpiryLabel),
                    items: [
                      for (final u in ShareExpiryUnit.values)
                        DropdownMenuItem(value: u, child: Text(u.label)),
                    ],
                    onChanged: (u) =>
                        setState(() => _unit = u ?? ShareExpiryUnit.never),
                  ),
                ),
              ],
            ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(loc.actionCancel)),
        FilledButton(
          onPressed: () {
            if (widget.openCloud && _password.text.trim().isEmpty) {
              setState(() => _passwordMissing = true);
              return;
            }
            final amount = int.tryParse(_amount.text.trim()) ?? 0;
            if (timed && amount <= 0) {
              setState(() => _amountError = loc.shareDialogPositiveNumber);
              return;
            }
            Navigator.pop(
              context,
              _ShareOptions(_password.text, amount, _unit,
                  _date?.toIso8601String().split('T').first),
            );
          },
          child: Text(loc.shareDialogCreateLink),
        ),
      ],
    );
  }
}
