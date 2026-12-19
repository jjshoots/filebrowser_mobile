import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../auth/auth_controller.dart';
import '../auth/secure_store.dart';
import 'error_display.dart';

String accountLabel(AppLocalizations loc, DriveAccount account) {
  final service = account.serverType == ServerType.openCloud
      ? loc.loginServerTypeOpenCloud
      : loc.loginServerTypeQuantum;
  return '$service · ${accountAddress(account)}';
}

String accountAddress(DriveAccount account) {
  final server = account.baseUrl.replaceFirst(RegExp(r'^https://'), '');
  final separator = account.username.contains('@') ? ' · ' : '@';
  return '${account.username}$separator$server';
}

String driveError(AppLocalizations loc, DriveChangeError error) =>
    switch (error) {
      DriveChangeError.signIn => loc.driveSignInFailed,
      DriveChangeError.storage => loc.driveChangeFailed,
      DriveChangeError.transfers => loc.driveActiveTransfers,
      DriveChangeError.alreadySaved => loc.driveAlreadySaved,
      DriveChangeError.unavailable => loc.driveUnavailable,
    };

typedef _DriveChoice = ({DriveAccount account, String? source});

/// Keep the picker open while checking access to a different account.
class DrivePicker extends StatefulWidget {
  const DrivePicker({super.key});

  @override
  State<DrivePicker> createState() => _DrivePickerState();
}

class _DrivePickerState extends State<DrivePicker> {
  _DriveChoice? _pending;

  Future<void> _select(_DriveChoice choice) async {
    final auth = context.read<AuthController>();
    final route = ModalRoute.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    final loc = AppLocalizations.of(context);
    setState(() => _pending = choice);
    try {
      if (choice.account == auth.currentAccount) {
        if (choice.source != null) await auth.selectSource(choice.source!);
      } else {
        await auth.switchAccount(choice.account,
            source: choice.source, isOpen: () => mounted && route.isCurrent);
      }
    } on DriveChangeError catch (error) {
      if (mounted && route.isCurrent) {
        showErrorSnackBar(messenger, driveError(loc, error));
      }
    } finally {
      if (mounted && route.isCurrent) Navigator.pop(context);
    }
  }

  Future<void> _rename(DriveAccount account) async {
    final auth = context.read<AuthController>();
    final loc = AppLocalizations.of(context);
    final form = GlobalKey<FormState>();
    var name = auth.connectionName(account);
    final result = await showDialog<String>(
      context: context,
      builder: (dialog) {
        void submit() {
          if (form.currentState!.validate()) Navigator.pop(dialog, name.trim());
        }

        return AlertDialog(
          title: Text(loc.renameConnection),
          scrollable: true,
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(accountLabel(loc, account)),
                const SizedBox(height: 16),
                TextFormField(
                  initialValue: name,
                  autofocus: true,
                  textCapitalization: TextCapitalization.sentences,
                  maxLength: 48,
                  decoration: InputDecoration(
                      labelText: loc.connectionName, errorMaxLines: 4),
                  onChanged: (value) => name = value,
                  onFieldSubmitted: (_) => submit(),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return loc.loginValidationRequired;
                    }
                    return auth.nameInUse(account, value)
                        ? loc.duplicateConnection
                        : null;
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(loc.actionCancel)),
            FilledButton(onPressed: submit, child: Text(loc.actionRename)),
          ],
        );
      },
    );
    if (!mounted || result == null) return;
    try {
      await auth.renameConnection(account, result);
    } on DriveChangeError {
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      showErrorSnackBar(messenger, loc.connectionRenameFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final loc = AppLocalizations.of(context);
    final accounts = auth.connections;
    Iterable<String?> driveIds(DriveAccount account) {
      final drives = auth.drivesFor(account);
      if (drives.isEmpty) return const [null];
      return drives.keys;
    }

    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(loc.sourceSelectTitle,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge),
          ),
          for (final account in accounts)
            DriveGroup(
              key: ValueKey(account),
              name: auth.connectionName(account),
              identity: auth.hasNickname(account)
                  ? accountLabel(loc, account)
                  : accountAddress(account),
              serverType: account.serverType,
              onRename: _pending == null ? () => _rename(account) : null,
              children: [
                for (final id in driveIds(account))
                  DriveTile(
                    label: id == null
                        ? loc.myFiles
                        : driveLabel(auth.drivesFor(account), id),
                    active: account == auth.currentAccount &&
                        (id == null || id == auth.client?.source),
                    busy: _pending == (account: account, source: id),
                    onTap: _pending == null
                        ? () => _select((account: account, source: id))
                        : null,
                  ),
              ],
            ),
          TextButton.icon(
            onPressed:
                _pending == null ? () => Navigator.pop(context, true) : null,
            icon: const Icon(Icons.add_rounded),
            label: Text(loc.addDrive),
          ),
        ],
      ),
    );
  }
}

class DriveGroup extends StatelessWidget {
  const DriveGroup(
      {super.key,
      required this.name,
      required this.identity,
      required this.serverType,
      required this.onRename,
      required this.children});

  final String name;
  final String identity;
  final ServerType serverType;
  final VoidCallback? onRename;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 0, 6),
          child: Row(children: [
            Icon(
                serverType == ServerType.openCloud
                    ? Icons.cloud_outlined
                    : Icons.storage_rounded,
                color: colors.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Semantics(
                  header: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: theme.textTheme.titleMedium),
                      Text(identity,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant)),
                    ],
                  )),
            ),
            IconButton(
              tooltip: AppLocalizations.of(context).renameConnection,
              onPressed: onRename,
              icon: const Icon(Icons.edit_outlined, size: 20),
            ),
          ]),
        ),
        for (final child in children)
          Padding(padding: const EdgeInsets.only(bottom: 4), child: child),
      ],
    );
  }
}

class DriveTile extends StatelessWidget {
  const DriveTile(
      {super.key,
      required this.label,
      this.account,
      required this.onTap,
      this.active = false,
      this.busy = false});

  final String label;
  final DriveAccount? account;
  final VoidCallback? onTap;
  final bool busy;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: active ? colors.primaryContainer : colors.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        minTileHeight: account == null ? 52 : 64,
        leading: Icon(switch (account?.serverType) {
          ServerType.openCloud => Icons.cloud_outlined,
          ServerType.quantum => Icons.storage_rounded,
          null => Icons.folder_outlined,
        }),
        title: Text(label),
        subtitle: account == null
            ? null
            : Text(accountLabel(AppLocalizations.of(context), account!)),
        selected: active,
        selectedColor: colors.onPrimaryContainer,
        trailing: busy
            ? const SizedBox.square(
                dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))
            : active
                ? const Icon(Icons.check_rounded)
                : null,
        onTap: onTap,
      ),
    );
  }
}
