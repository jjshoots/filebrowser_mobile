import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../l10n/app_localizations.dart';
import '../api/health.dart';
import '../api/models.dart';
import 'health_details.dart';

class HealthDriveTile extends StatefulWidget {
  const HealthDriveTile({
    super.key,
    required this.drive,
    required this.state,
    required this.updated,
  });

  final HealthDrive drive;
  final DriveState state;
  final String updated;

  @override
  State<HealthDriveTile> createState() => _HealthDriveTileState();
}

class _HealthDriveTileState extends State<HealthDriveTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final drive = widget.drive;
    final (status, icon, color) = switch (widget.state) {
      DriveState.failed => (
          loc.healthFailed,
          Icons.error_rounded,
          colors.error
        ),
      DriveState.warning => (
          loc.healthWarning,
          Icons.warning_amber_rounded,
          colors.error
        ),
      DriveState.unknown => (
          loc.healthNoSmart,
          Icons.help_outline,
          colors.onSurfaceVariant
        ),
      DriveState.stale => (
          loc.healthStale,
          Icons.schedule_rounded,
          colors.onSurfaceVariant
        ),
      DriveState.passed => (
          loc.healthPassed,
          Icons.check_circle_outline_rounded,
          colors.primary
        ),
    };
    final summary = [
      drive.kind,
      if (drive.capacity != null) formatBytes(drive.capacity!),
    ].nonNulls.join(' · ');
    final degrees = drive.temperature;
    final temperature = degrees == null || widget.state == DriveState.stale
        ? null
        : temperatureStyle(context, degrees);
    return HealthExpansionCard(
      onExpansionChanged: (value) => setState(() => _expanded = value),
      icon: drive.kind == 'SSD' ? Icons.memory_rounded : Icons.storage_rounded,
      title: [drive.id, drive.role].nonNulls.join(' · '),
      summary: summary,
      summarySuffix: !_expanded && degrees != null
          ? TextSpan(
              text: '$degrees °C',
              semanticsLabel: temperature == null
                  ? null
                  : '$degrees °C, ${temperature.status}',
              style: TextStyle(color: temperature?.color),
            )
          : null,
      status: status,
      statusIcon: icon,
      statusColor: color,
      details: _DriveDetails(
          drive: drive,
          state: widget.state,
          updated: widget.updated,
          temperature: temperature),
    );
  }
}

class _DriveDetails extends StatelessWidget {
  const _DriveDetails(
      {required this.drive,
      required this.state,
      required this.updated,
      required this.temperature});

  final HealthDrive drive;
  final DriveState state;
  final String updated;
  final ({Color color, String status})? temperature;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final number =
        NumberFormat.decimalPattern(Localizations.localeOf(context).toString());
    final hours = drive.powerOnHours;
    String duration(int total) => [
          if (total >= 24) loc.healthDayCount(total ~/ 24),
          if (total == 0 || total % 24 != 0)
            loc.healthDurationHours(total % 24),
        ].join(' ');

    String? selfTest() {
      final result = drive.selfTest;
      final at = drive.selfTestHours;
      if (result == null || at == null || (hours != null && at > hours)) {
        return result;
      }
      // SMART records the drive's power-on counter at the time of the test.
      final when = hours == null || state == DriveState.stale
          ? loc.healthTestAt(duration(at))
          : hours == at
              ? loc.healthTestRecent
              : loc.healthTestAgo(duration(hours - at));
      return '$result\n$when';
    }

    final wear = drive.wearPercent;
    final counters = [
      (loc.healthErrors, drive.errors),
      if (drive.reallocated != null || drive.kind == 'HDD')
        (loc.healthReallocated, drive.reallocated),
      if (drive.pending != null || drive.kind == 'HDD')
        (loc.healthPending, drive.pending),
      if (drive.uncorrectable != null || drive.kind == 'HDD')
        (loc.healthUncorrectable, drive.uncorrectable),
      if (drive.crcErrors != null) (loc.healthCrc, drive.crcErrors),
      if (drive.grownDefects != null) (loc.healthDefects, drive.grownDefects),
    ];
    final smart = switch (drive.smartPassed) {
      true => loc.healthPassed,
      false => loc.healthFailed,
      null => loc.healthNoSmart,
    };
    final panels = [
      _Reading(
          icon: Icons.thermostat_rounded,
          label: loc.healthTemperature,
          status: temperature?.status,
          color: temperature?.color,
          value: drive.temperature == null ? null : '${drive.temperature} °C'),
      _Reading(
          icon: Icons.schedule_rounded,
          label: loc.healthHours,
          value:
              hours == null ? null : loc.healthHourCount(number.format(hours)),
          status: hours == null ? null : duration(hours)),
    ];

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, size) {
        if (size.maxWidth < 284 * MediaQuery.textScalerOf(context).scale(1)) {
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [panels.first, const SizedBox(height: 4), panels.last]);
        }
        return IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 9, child: panels.first),
            const SizedBox(width: 4),
            Expanded(flex: 11, child: panels.last),
          ]),
        );
      }),
      if (wear != null || drive.kind == 'SSD')
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            HealthDiagnostic(loc.healthWear, wear == null ? null : '$wear%',
                alert: (wear ?? 0) >= 100),
            if (wear != null)
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  // This Flutter SDK gates the Material 3 track gap and stop marker here.
                  // ignore: deprecated_member_use
                  year2023: false,
                  minHeight: 4,
                  trackGap: 4,
                  value: (wear / 100).clamp(0.0, 1.0),
                  color: wear >= 100 ? colors.error : colors.primary,
                ),
              ),
          ]),
        ),
      const SizedBox(height: 8),
      _InfoLine(Icons.label_outline_rounded, loc.healthModel, drive.model),
      if (drive.role == null)
        _InfoLine(Icons.dns_outlined, loc.healthRole, null),
      if (drive.capacity == null)
        _InfoLine(Icons.storage_rounded, loc.healthCapacity, null),
      if (state == DriveState.warning || state == DriveState.stale)
        _InfoLine(Icons.monitor_heart_outlined, loc.healthSmart,
            state == DriveState.stale ? '$smart · ${loc.healthStale}' : smart),
      _InfoLine(Icons.fact_check_outlined, loc.healthSelfTest, selfTest(),
          alert: drive.selfTestFailed),
      HealthGroup(title: loc.healthDiagnostics, children: [
        for (final (label, value) in counters)
          HealthDiagnostic(label, value == null ? null : number.format(value),
              alert: (value ?? 0) > 0),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
        child: Text(updated,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: colors.onSurfaceVariant)),
      ),
    ]);
  }
}

class _Reading extends StatelessWidget {
  const _Reading(
      {required this.icon,
      required this.label,
      required this.value,
      this.status,
      this.color});
  final IconData icon;
  final Color? color;
  final String label;
  final String? value, status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final caption =
        theme.textTheme.labelMedium?.copyWith(color: colors.onPrimaryContainer);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: colors.primaryContainer,
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 18, color: color ?? colors.onPrimaryContainer),
            const SizedBox(width: 4),
            Flexible(child: Text(label, style: caption)),
          ]),
          const SizedBox(height: 4),
          Text(value ?? AppLocalizations.of(context).healthUnknown,
              style: (value == null
                      ? theme.textTheme.bodyLarge
                      : theme.textTheme.headlineSmall)
                  ?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: color ?? colors.onPrimaryContainer)),
          if (status != null) Text(status!, style: caption),
        ]),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine(this.icon, this.label, this.value, {this.alert = false});
  final IconData icon;
  final String label;
  final String? value;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(alert ? Icons.error_outline_rounded : icon,
            size: 20, color: alert ? colors.error : colors.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label,
              style: theme.textTheme.labelMedium
                  ?.copyWith(color: colors.onSurfaceVariant)),
          Text(value ?? AppLocalizations.of(context).healthUnknown,
              style: theme.textTheme.bodyLarge?.copyWith(
                  color: alert
                      ? colors.error
                      : value == null
                          ? colors.onSurfaceVariant
                          : colors.onSurface)),
        ])),
      ]),
    );
  }
}
