import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../api/health.dart';
import '../api/models.dart';
import '../auth/auth_controller.dart';
import 'ametsuyu_theme.dart';
import 'health_details.dart';
import 'health_drive_tile.dart';
import 'health_pool_tile.dart';

typedef _MonitorEdit = ({HealthConnection? connection, HealthReport? report});

String _failureText(AppLocalizations loc, HealthFailure failure) =>
    switch (failure) {
      HealthFailure.denied => loc.healthDenied,
      HealthFailure.invalid => loc.healthInvalid,
      HealthFailure.unavailable => loc.healthUnavailable,
      HealthFailure.storage => loc.healthStorage,
    };

class HealthScreen extends StatefulWidget {
  const HealthScreen({super.key, required this.onOpenStatus, this.client});

  final VoidCallback onOpenStatus;
  final HealthClient? client;

  @override
  State<HealthScreen> createState() => _HealthScreenState();
}

class _HealthScreenState extends State<HealthScreen>
    with WidgetsBindingObserver {
  late final _client = widget.client ?? HealthClient();
  HealthConnection? _connection;
  HealthReport? _report;
  HealthFailure? _error;
  Timer? _timer;
  bool _busy = false;
  bool _editing = false;
  bool _active = true;
  bool get _needsSettings =>
      _error == HealthFailure.denied || _error == HealthFailure.storage;
  bool get _canRefresh => _connection != null && _active && !_needsSettings;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _client.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    _timer?.cancel();
    if (_canRefresh) unawaited(_refresh());
  }

  void _scheduleRefresh() {
    _timer?.cancel();
    if (_canRefresh) {
      _timer = Timer(const Duration(seconds: 30), _refresh);
    }
  }

  Future<void> _refresh() async {
    if (_busy || _editing || !_active) return;
    _timer?.cancel();
    setState(() => _busy = true);
    try {
      final connection = _connection ??
          await context.read<AuthController>().healthConnection();
      if (!mounted) return;
      _connection = connection;
      if (connection != null) {
        _report = await _client.fetch(connection);
      }
      _error = null;
    } on HealthFailure catch (error) {
      if (error == HealthFailure.denied) _report = null;
      _error = error;
    } catch (_) {
      _error = HealthFailure.storage;
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _scheduleRefresh();
      }
    }
  }

  Future<void> _configure() async {
    if (_busy || _editing) return;
    final auth = context.read<AuthController>();
    final account = auth.currentAccount;
    _timer?.cancel();
    _editing = true;
    final result = await showDialog<_MonitorEdit>(
      context: context,
      builder: (_) => _MonitorDialog(
        connection: _connection,
        saved: auth.hasSavedLogin,
        client: _client,
      ),
    );
    if (!mounted || account != auth.currentAccount) return;
    _editing = false;
    if (result != null) {
      setState(() => _busy = true);
      try {
        await auth.setHealthConnection(result.connection);
      } catch (_) {
        if (mounted) {
          setState(() {
            _error = HealthFailure.storage;
            _busy = false;
          });
        }
        return;
      }
      if (!mounted) return;
      setState(() {
        _connection = result.connection;
        _report = result.report;
        _error = null;
        _busy = false;
      });
    }
    _scheduleRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final error = _error == null ? null : _failureText(loc, _error!);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 80,
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(loc.healthTitle, style: theme.textTheme.headlineLarge),
        ),
        actions: [
          if (_connection != null)
            IconButton(
              onPressed: _busy ? null : _configure,
              tooltip: loc.healthSettings,
              icon: const Icon(Icons.tune_rounded),
            ),
          IconButton(
            onPressed: widget.onOpenStatus,
            tooltip: loc.statusTitle,
            icon: const Icon(Icons.account_circle_outlined),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _needsSettings ? _configure : _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            children: [
              if (_busy && _report == null) const LinearProgressIndicator(),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Card(
                    color: theme.colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(error,
                                style: TextStyle(
                                    color: theme.colorScheme.onErrorContainer)),
                            TextButton.icon(
                              onPressed: _busy
                                  ? null
                                  : _needsSettings
                                      ? _configure
                                      : _refresh,
                              icon: const Icon(Icons.refresh_rounded),
                              label: Text(_needsSettings
                                  ? loc.healthSettings
                                  : loc.actionRetry),
                            ),
                          ]),
                    ),
                  ),
                ),
              if (_report case final report?)
                _Readings(
                    key: const ValueKey('readings'),
                    report: report,
                    failed: error != null)
              else if (_connection == null && !_busy) ...[
                EmptyState(
                    icon: Icons.monitor_heart_outlined,
                    title: loc.healthEmpty,
                    hint: loc.healthSetupHint),
                Center(
                    child: FilledButton.icon(
                  onPressed: _configure,
                  icon: const Icon(Icons.add_link_rounded),
                  label: Text(loc.healthSetup),
                )),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MonitorDialog extends StatefulWidget {
  const _MonitorDialog(
      {required this.connection, required this.saved, required this.client});
  final HealthConnection? connection;
  final bool saved;
  final HealthClient client;

  @override
  State<_MonitorDialog> createState() => _MonitorDialogState();
}

class _MonitorDialogState extends State<_MonitorDialog> {
  late final _address = TextEditingController(text: widget.connection?.baseUrl);
  final _token = TextEditingController();
  bool _checking = false;
  String? _error;

  @override
  void dispose() {
    _address.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_checking) return;
    final loc = AppLocalizations.of(context);
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final connection = HealthConnection(_address.text, _token.text);
      final report = await widget.client.fetch(connection);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      Navigator.pop<_MonitorEdit>(
          context, (connection: connection, report: report));
    } on ArgumentError {
      _error = loc.healthValidation;
    } on HealthFailure catch (failure) {
      _error = _failureText(loc, failure);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text(loc.healthSettings),
      content: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(loc.healthSecretHint),
        if (!widget.saved) Text(loc.healthTemporary),
        const SizedBox(height: 16),
        TextField(
          enabled: !_checking,
          controller: _address,
          decoration: InputDecoration(labelText: loc.healthAddress),
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 12),
        TextField(
          enabled: !_checking,
          controller: _token,
          decoration: InputDecoration(labelText: loc.healthKey),
          autocorrect: false,
          enableSuggestions: false,
          obscureText: true,
          enableIMEPersonalizedLearning: false,
          onSubmitted: (_) => _connect(),
        ),
        if (_checking) const LinearProgressIndicator(),
        if (_error case final message?)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(message,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
      ]),
      actions: [
        if (widget.connection != null)
          TextButton(
              onPressed: _checking
                  ? null
                  : () => Navigator.pop<_MonitorEdit>(
                      context, (connection: null, report: null)),
              child: Text(loc.healthDisconnect)),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(loc.actionCancel)),
        FilledButton(
            onPressed: _checking ? null : _connect,
            child: Text(loc.healthSave)),
      ],
    );
  }
}

class _Readings extends StatelessWidget {
  const _Readings({super.key, required this.report, required this.failed});
  final HealthReport report;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final now = DateTime.now();
    final old = failed || report.stale(now);
    final updated = loc.healthUpdated(healthTime(context, report.sampledAt));
    final (degrees, source, cpuSensor) = switch (report) {
      _ when old => (null, '', false),
      HealthReport(systemTemperature: final value?) => (
          value,
          loc.healthSystem,
          false
        ),
      HealthReport(cpuTemperature: final value?) => (
          value,
          loc.healthCpu,
          true
        ),
      _ => (report.hottestDriveTemperature(now), loc.healthHottestDrive, false),
    };
    final temperature = degrees == null
        ? null
        : temperatureStyle(context, degrees, cpu: cpuSensor);
    final cpu = report.cpuPercent;
    final cores = report.logicalCpus;
    final ram = report.ramFraction;
    final uptime = report.uptimeSeconds;
    final usage = [
      _Meter(
        label: loc.healthCpu,
        icon: Icons.memory_rounded,
        fraction: cpu == null ? null : cpu / 100,
        detail: cpu == null || cores == null || cores == 0
            ? loc.healthUnknown
            : loc.healthCores((cpu * cores / 100).toStringAsFixed(1), '$cores'),
      ),
      _Meter(
        label: loc.healthRam,
        icon: Icons.developer_board_rounded,
        fraction: ram,
        detail: ram == null
            ? loc.healthUnknown
            : loc.healthRamUsage(
                formatBytes(report.ramUsed!), formatBytes(report.ramTotal!)),
      ),
      _Meter(
        label: loc.healthTemp,
        icon: Icons.thermostat_rounded,
        fraction: degrees == null ? null : (degrees / 100).clamp(0.0, 1.0),
        reading: degrees == null ? null : '$degrees °C',
        color: temperature?.color,
        detail: temperature == null
            ? loc.healthUnknown
            : '$source\n${temperature.status}',
      ),
    ];
    Widget section(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
          child: Text(title, style: theme.textTheme.titleMedium),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          color: colors.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(report.name ?? loc.healthUnknown,
                  style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(old ? '${loc.healthStale} · $updated' : updated,
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: old ? colors.error : colors.onSurfaceVariant)),
              const SizedBox(height: 18),
              Row(
                spacing: 12,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final meter in usage) Expanded(child: meter)],
              ),
            ]),
          ),
        ),
        if (report.pools case final pools?) ...[
          section(loc.healthPools),
          if (pools.isEmpty) Text(loc.healthUnknown),
          for (final pool in pools)
            Padding(
              key: ValueKey(('pool', pool.name)),
              padding: const EdgeInsets.only(bottom: 6),
              child: HealthPoolTile(pool: pool, stale: old),
            ),
        ],
        section(loc.healthDrives),
        if (report.drives.isEmpty)
          Text(loc.healthNoDrives)
        else if (report.skipped)
          Text(loc.healthPartial),
        for (final drive in report.drives)
          Padding(
            key: ValueKey(drive.id),
            padding: const EdgeInsets.only(bottom: 6),
            child: HealthDriveTile(
              drive: drive,
              state: old ? DriveState.stale : drive.state(now),
              updated: loc.healthUpdated(healthTime(context, drive.sampledAt)),
            ),
          ),
        section(loc.healthAbout),
        Card(
            child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            _Fact(loc.healthOs, report.os),
            _Fact(
                loc.healthUptime,
                uptime == null
                    ? null
                    : loc.healthRunTime('${uptime ~/ 86400}',
                        '${uptime ~/ 3600 % 24}', '${uptime ~/ 60 % 60}')),
            _Fact(loc.healthHardware, report.hardware),
            _Fact(loc.healthProcessor, report.cpuModel),
          ]),
        )),
      ],
    );
  }
}

class _Meter extends StatelessWidget {
  const _Meter(
      {required this.label,
      required this.icon,
      required this.fraction,
      required this.detail,
      this.reading,
      this.color});
  final String label, detail;
  final String? reading;
  final Color? color;
  final IconData icon;
  final double? fraction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final value = fraction;
    final scaler = MediaQuery.textScalerOf(context);
    Widget line(double height, Widget child) => SizedBox(
          height: scaler.scale(height),
          child: FittedBox(
            alignment: AlignmentDirectional.centerStart,
            fit: BoxFit.scaleDown,
            child: child,
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      line(
          20,
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 18, color: color ?? theme.colorScheme.primary),
            const SizedBox(width: 4),
            Text(label, style: theme.textTheme.titleSmall),
          ])),
      const SizedBox(height: 4),
      line(
          32,
          Text(
              reading ??
                  (value == null
                      ? '—'
                      : '${(100 * value).toStringAsFixed(1)}%'),
              style: theme.textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w700, color: color))),
      const SizedBox(height: 8),
      if (value != null)
        ExcludeSemantics(
          child: LinearProgressIndicator(
              value: value,
              color: color,
              backgroundColor: theme.colorScheme.surfaceContainerLowest),
        ),
      const SizedBox(height: 6),
      Text(detail, style: theme.textTheme.bodySmall),
    ]);
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);
  final String label;
  final Object? value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = Text(label,
        style: theme.textTheme.bodyMedium
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: LayoutBuilder(builder: (context, size) {
        final compact =
            size.maxWidth < 235 * MediaQuery.textScalerOf(context).scale(1);
        final content = Text(
          value?.toString() ?? AppLocalizations.of(context).healthUnknown,
          textAlign: compact ? TextAlign.start : TextAlign.end,
          style:
              theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        );
        if (compact) {
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [name, content]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 4, child: name),
          const SizedBox(width: 12),
          Expanded(flex: 5, child: content),
        ]);
      }),
    );
  }
}
