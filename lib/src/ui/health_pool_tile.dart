import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../l10n/app_localizations.dart';
import '../api/health.dart';
import '../api/models.dart';
import 'health_details.dart';

String _state(AppLocalizations loc, String? state) => switch (state) {
      'ONLINE' => loc.poolOnline,
      'DEGRADED' => loc.poolDegraded,
      'FAULTED' => loc.poolFaulted,
      'OFFLINE' => loc.poolOffline,
      'SUSPENDED' => loc.poolSuspended,
      'REMOVED' => loc.poolRemoved,
      'AVAIL' => loc.poolAvailable,
      'INUSE' => loc.poolInUse,
      _ => loc.healthUnknown,
    };

String _scanLabel(AppLocalizations loc, ZfsScan scan) {
  final kind = scan.resilver ? loc.poolResilver : loc.poolScrub;
  final state = switch (scan.state) {
    'SCANNING' => loc.poolScanning,
    'PAUSED' => loc.poolPaused,
    'FINISHED' => loc.poolFinished,
    _ => loc.poolCanceled,
  };
  final progress = scan.progress;
  return [
    kind,
    state,
    if (scan.active && progress != null) '${progress.toStringAsFixed(1)}%'
  ].join(' · ');
}

class HealthPoolTile extends StatelessWidget {
  const HealthPoolTile({super.key, required this.pool, required this.stale});

  final HealthPool pool;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final scan = pool.scan;
    final fraction = pool.fraction;
    final warning = pool.needsAttention;
    final online = pool.state == 'ONLINE';
    final (label, icon, color) = switch ((stale, warning, online)) {
      (true, _, _) => (
          loc.healthStale,
          Icons.schedule_rounded,
          colors.onSurfaceVariant
        ),
      (_, true, _) => (
          online || pool.state == null
              ? loc.poolCheck
              : _state(loc, pool.state),
          Icons.warning_amber_rounded,
          colors.error
        ),
      (_, _, true) => (
          loc.poolOnline,
          Icons.check_circle_outline_rounded,
          colors.primary
        ),
      _ => (
          loc.healthUnknown,
          Icons.help_outline_rounded,
          colors.onSurfaceVariant
        ),
    };
    final summary = fraction == null
        ? ''
        : '${loc.healthMemory(formatBytes(pool.allocated!), formatBytes(pool.capacity!))} · ${(fraction * 100).toStringAsFixed(1)}%';
    return HealthExpansionCard(
      icon: Icons.dns_rounded,
      title: pool.name,
      summary: summary,
      status: label,
      statusIcon: icon,
      statusColor: color,
      activity: !stale && scan != null && scan.active
          ? Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_scanLabel(loc, scan),
                  style: theme.textTheme.labelMedium),
            )
          : null,
      details: _PoolDetails(pool: pool, stale: stale),
    );
  }
}

class _PoolDetails extends StatelessWidget {
  const _PoolDetails({required this.pool, required this.stale});

  final HealthPool pool;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final number =
        NumberFormat.decimalPattern(Localizations.localeOf(context).toString());
    final scan = pool.scan;
    final fragmentation = pool.fragmentation;
    String? bytes(int? n) => n == null ? null : formatBytes(n);
    Widget counter(String label, int? n) =>
        HealthDiagnostic(label, n == null ? null : number.format(n),
            alert: (n ?? 0) > 0);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (pool.fraction case final fraction?)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: LinearProgressIndicator(
            // ignore: deprecated_member_use
            year2023: false,
            trackGap: 4,
            minHeight: 8,
            value: fraction,
            semanticsLabel: loc.healthCapacity,
            color: stale ? colors.outline : colors.primary,
          ),
        ),
      if (pool.needsAttention && !stale && pool.state == 'ONLINE')
        HealthDiagnostic(loc.poolState, loc.poolOnline),
      if (pool.fraction == null)
        HealthDiagnostic(loc.healthCapacity, bytes(pool.capacity)),
      HealthDiagnostic(loc.poolFree, bytes(pool.free)),
      HealthDiagnostic(loc.poolFragmentation,
          fragmentation == null ? null : '$fragmentation%'),
      if (scan == null)
        HealthDiagnostic(loc.poolLastScan, null)
      else
        HealthGroup(title: _scanLabel(loc, scan), children: [
          if (scan.active && scan.progress != null && !stale)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: LinearProgressIndicator(
                  value: scan.progress! / 100,
                  semanticsLabel: _scanLabel(loc, scan)),
            ),
          if (scan.startedAt != null || scan.active)
            HealthDiagnostic(
                loc.poolStarted, healthTime(context, scan.startedAt)),
          if (!scan.active)
            HealthDiagnostic(loc.poolEnded, healthTime(context, scan.endedAt)),
          HealthDiagnostic(loc.poolExamined, bytes(scan.examined)),
          HealthDiagnostic(
              scan.resilver ? loc.poolResilvered : loc.poolRepaired,
              bytes(scan.processed)),
          counter(loc.poolScanErrors, scan.errors),
        ]),
      HealthGroup(title: loc.poolErrors, children: [
        counter(loc.poolDataErrors, pool.dataErrors),
        counter(loc.poolReadErrors, pool.readErrors),
        counter(loc.poolWriteErrors, pool.writeErrors),
        counter(loc.poolChecksumErrors, pool.checksumErrors),
      ]),
      if (pool.members.isNotEmpty)
        HealthGroup(title: loc.poolMembers, children: [
          for (final member in pool.members)
            _PoolMember(member: member, stale: stale),
        ]),
    ]);
  }
}

class _PoolMember extends StatelessWidget {
  const _PoolMember({required this.member, required this.stale});

  final ZfsMember member;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final role = switch (member.role) {
      'mirror' => loc.poolMirror,
      'cache' => loc.poolCache,
      'spare' => loc.poolSpare,
      'log' => loc.poolLog,
      'special' => loc.poolSpecial,
      'dedup' => loc.poolDedup,
      'raidz' ||
      'raidz1' ||
      'raidz2' ||
      'raidz3' ||
      'draid' =>
        member.role!.toUpperCase(),
      'data' => loc.poolData,
      _ => loc.healthUnknown,
    };
    final state = stale ? loc.healthStale : _state(loc, member.state);
    final alert = member.needsAttention && !stale;
    final detail = loc.poolDeviceErrors(
      member.readErrors?.toString() ?? '—',
      member.writeErrors?.toString() ?? '—',
      member.checksumErrors?.toString() ?? '—',
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (alert) ...[
            Icon(Icons.error_outline_rounded, color: colors.error, size: 18),
            const SizedBox(width: 6),
          ],
          Expanded(
              child: Text([role, member.name, state].nonNulls.join(' · '),
                  style: theme.textTheme.titleSmall?.copyWith(
                      color: alert ? colors.error : colors.onSurface))),
        ]),
        const SizedBox(height: 4),
        Text(
            [
              detail,
              if ((member.slowIos ?? 0) > 0)
                loc.poolSlowIos('${member.slowIos}')
            ].join(' · '),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: colors.onSurfaceVariant)),
      ]),
    );
  }
}
