import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../l10n/app_localizations.dart';

({Color color, String status}) temperatureStyle(
    BuildContext context, int degrees,
    {bool cpu = false}) {
  final loc = AppLocalizations.of(context);
  final colors = Theme.of(context).colorScheme;
  if (degrees >= (cpu ? 85 : 55)) {
    return (color: colors.error, status: loc.healthHot);
  }
  if (degrees >= (cpu ? 70 : 45)) {
    final yellow = colors.brightness == Brightness.dark
        ? const Color(0xffffda65)
        : const Color(0xff806000);
    return (color: yellow, status: loc.healthWarm);
  }
  return (color: colors.primary, status: loc.healthNormal);
}

String healthTime(BuildContext context, DateTime? value) {
  if (value == null) return AppLocalizations.of(context).healthUnknown;
  final local = value.toLocal();
  final material = MaterialLocalizations.of(context);
  final time = material.formatTimeOfDay(TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
  return '${material.formatMediumDate(local)} · $time';
}

class HealthExpansionCard extends StatelessWidget {
  const HealthExpansionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.status,
    required this.statusIcon,
    required this.statusColor,
    required this.details,
    this.summarySuffix,
    this.onExpansionChanged,
    this.activity,
  });

  final IconData icon, statusIcon;
  final String title, summary, status;
  final TextSpan? summarySuffix;
  final Color statusColor;
  final Widget details;
  final Widget? activity;
  final ValueChanged<bool>? onExpansionChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final showAvatar = MediaQuery.sizeOf(context).width >=
        280 * MediaQuery.textScalerOf(context).scale(1);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        onExpansionChanged: onExpansionChanged,
        expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : _HealthMotion.style,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        leading: showAvatar
            ? CircleAvatar(
                radius: 20,
                backgroundColor: colors.primaryContainer,
                foregroundColor: colors.onPrimaryContainer,
                child: Icon(icon, size: 20),
              )
            : null,
        title: Text(title, style: theme.textTheme.titleMedium),
        subtitle:
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (summary.isNotEmpty || summarySuffix != null)
            Text.rich(
                TextSpan(text: summary, children: [
                  if (summarySuffix != null) ...[
                    if (summary.isNotEmpty) const TextSpan(text: ' · '),
                    summarySuffix!,
                  ]
                ]),
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: colors.onSurfaceVariant)),
          const SizedBox(height: 4),
          Row(children: [
            Icon(statusIcon, size: 16, color: statusColor),
            const SizedBox(width: 4),
            Flexible(
                child: Text(status,
                    style: theme.textTheme.labelLarge
                        ?.copyWith(color: statusColor))),
          ]),
          if (activity != null) activity!,
        ]),
        children: [details],
      ),
    );
  }
}

// Material 3 Expressive default spatial spring, sampled for ExpansionTile.
class _HealthMotion extends Curve {
  const _HealthMotion({this.closing = false});
  final bool closing;
  static const style = AnimationStyle(
    duration: Duration(milliseconds: 400),
    curve: _HealthMotion(),
    reverseCurve: _HealthMotion(closing: true),
  );
  static final _spring = SpringSimulation(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 380, ratio: 0.8),
    0,
    1,
    0,
  );

  @override
  double transformInternal(double t) {
    final position = _spring.x((closing ? 1 - t : t) * 0.4);
    return closing ? (1 - position).clamp(0.0, 1.0) : position;
  }
}

class HealthGroup extends StatelessWidget {
  const HealthGroup({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
        child: Semantics(
          header: true,
          child: Text(title,
              style:
                  theme.textTheme.titleSmall?.copyWith(color: colors.primary)),
        ),
      ),
      for (final (i, child) in children.indexed) ...[
        if (i > 0) const SizedBox(height: 2),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(i == 0 ? 16 : 4),
              bottom: Radius.circular(i == children.length - 1 ? 16 : 4),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: child,
          ),
        ),
      ],
    ]);
  }
}

class HealthDiagnostic extends StatelessWidget {
  const HealthDiagnostic(this.label, this.value,
      {super.key, this.alert = false});
  final String label;
  final String? value;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          runAlignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Text(label, style: theme.textTheme.bodyLarge),
            Row(mainAxisSize: MainAxisSize.min, children: [
              if (alert) ...[
                Icon(Icons.error_outline_rounded,
                    size: 18, color: colors.error),
                const SizedBox(width: 4),
              ],
              Flexible(
                  child: Text(
                      value ?? AppLocalizations.of(context).healthUnknown,
                      style: value == null
                          ? theme.textTheme.bodyMedium
                              ?.copyWith(color: colors.onSurfaceVariant)
                          : theme.textTheme.titleMedium?.copyWith(
                              color: alert ? colors.error : colors.onSurface))),
            ]),
          ],
        ),
      ),
    );
  }
}
