import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../auth/auth_controller.dart';
import '../transfers/transfer_record.dart';
import '../transfers/transfer_service.dart';
import 'ametsuyu_theme.dart';
import 'error_display.dart';

/// Live list of background transfers (uploads + downloads), driven by
/// [TransferService.records]. Each row shows the filename, a progress bar with
/// percentage, and the current state, plus the controls that apply to that
/// state: pause/resume (pausable downloads and chunked uploads), cancel, and
/// retry for a failed/canceled task.
///
/// Retry refreshes the session before it queues the transfer.
class TransfersScreen extends StatelessWidget {
  const TransfersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final transfers = context.read<TransferService>();
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 80,
        title: Text(loc.transfersTitle,
            style: Theme.of(context).textTheme.headlineLarge),
        actions: [
          IconButton(
            icon: const Icon(Icons.clear_all),
            tooltip: loc.transfersClearFinished,
            onPressed: transfers.clearFinished,
          ),
        ],
      ),
      body: StreamBuilder<List<TransferRecord>>(
        stream: transfers.records,
        initialData: transfers.current,
        builder: (context, snap) {
          final records = snap.data ?? const <TransferRecord>[];
          if (records.isEmpty) {
            return Center(
                child: SingleChildScrollView(
                    child: EmptyState(
                        icon: Icons.swap_vert_rounded,
                        title: loc.transfersEmpty)));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: records.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (_, i) => Card(
                child: _TransferTile(record: records[i], transfers: transfers)),
          );
        },
      ),
    );
  }
}

class _TransferTile extends StatelessWidget {
  const _TransferTile({required this.record, required this.transfers});

  final TransferRecord record;
  final TransferService transfers;

  Future<void> _retry(BuildContext context) async {
    final auth = context.read<AuthController>();
    final messenger = ScaffoldMessenger.of(context);
    final loc = AppLocalizations.of(context);
    await auth.ensureFreshSession();
    final token = auth.client?.token;
    if (token == null) {
      showErrorSnackBar(messenger, loc.errorSessionExpiredRetry);
      return;
    }
    try {
      await transfers.retry(record, token: token);
    } catch (e) {
      // E.g. the source of an upload can no longer be read: nothing was
      // re-enqueued, so the record stays failed; say why.
      showErrorSnackBar(messenger, loc.transfersRetryFailed('$e'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final showBar = record.isActive && record.status != TransferStatus.enqueued;
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
      leading: CircleAvatar(
          radius: 20,
          child: Icon(record.isUpload ? Icons.upload : Icons.download)),
      title: Text(record.filename, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          if (showBar)
            LinearProgressIndicator(
              value: record.progress > 0 ? record.progress : null,
              semanticsLabel: loc.transfersProgressSemantics,
              semanticsValue: '${(record.progress.clamp(0, 1) * 100).round()}%',
            ),
          const SizedBox(height: 4),
          Text(transferStatusLabel(loc, record)),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (record.canPause)
            IconButton(
              icon: const Icon(Icons.pause),
              tooltip: loc.actionPause,
              onPressed: () => transfers.pause(record),
            ),
          if (record.canResume)
            IconButton(
              icon: const Icon(Icons.play_arrow),
              tooltip: loc.actionResume,
              onPressed: () => transfers.resume(record),
            ),
          if (record.canRetry)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: loc.actionRetry,
              onPressed: () => _retry(context),
            ),
          if (record.canCancel)
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: loc.actionCancel,
              onPressed: () => transfers.cancel(record),
            ),
        ],
      ),
    );
  }
}

/// Human-readable status line for a transfer row. Kept as a top-level function
/// (localizations passed in, no BuildContext) so it stays unit-testable via
/// `lookupAppLocalizations(const Locale('en'))`.
String transferStatusLabel(AppLocalizations loc, TransferRecord r) {
  final pct = (r.progress.clamp(0, 1) * 100).round();
  switch (r.status) {
    case TransferStatus.enqueued:
      return loc.transfersStatusQueued;
    case TransferStatus.running:
      return loc.transfersStatusTransferring(pct);
    case TransferStatus.paused:
      return loc.transfersStatusPaused(pct);
    case TransferStatus.retrying:
      return loc.transfersStatusRetrying;
    case TransferStatus.complete:
      return loc.transfersStatusComplete;
    case TransferStatus.failed:
      return loc.transfersStatusFailed;
    case TransferStatus.canceled:
      return loc.transfersStatusCanceled;
  }
}
