import 'dart:async';

import 'package:dio/dio.dart';
import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/api/health.dart';
import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/ui/health_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n.dart';
import 'support/mock_adapter.dart';

Map<String, Object> _snapshot() {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return {
    'version': 1,
    'sampledAt': now,
    'host': {
      'name': 'Studio NAS',
      'os': 'Linux 6.8',
      'hardware': 'Storage 4',
      'cpuModel': 'Example CPU',
      'logicalCpus': 8,
      'cpuPercent': 15,
      'ramUsedBytes': 3 << 30,
      'ramTotalBytes': 8 << 30,
      'uptimeSeconds': 99060,
    },
    'drives': [
      for (var i = 0; i < 4; i++)
        {
          'id': 'Disk ${i + 1}',
          'sampledAt': now - (i == 2 ? 1000 : 0),
          'role': i < 2
              ? 'ZFS mirror'
              : i == 2
                  ? 'Archive'
                  : 'System + ZFS cache',
          'kind': i == 3 ? 'SSD' : 'HDD',
          'model': 'Example model',
          'capacityBytes': i == 3 ? 512 << 30 : 4 << 40,
          'smartPassed': true,
          'temperatureC': 31 + i,
          'powerOnHours': 3400,
          'errors': i == 1 ? 2 : 0,
          'selfTest': 'Short · Completed',
          'selfTestHours': 3200,
          if (i == 3) 'wearPercent': 0,
          if (i < 3) 'pendingSectors': 0,
        },
    ],
  };
}

Map<String, Object> _pool() => {
      'name': 'Archive',
      'state': 'ONLINE',
      'capacityBytes': 8 << 40,
      'allocatedBytes': 3 << 40,
      'freeBytes': 5 << 40,
      'fragmentationPercent': 12,
      'dataErrors': 0,
      'readErrors': 0,
      'writeErrors': 0,
      'checksumErrors': 0,
      'scan': {
        'kind': 'SCRUB',
        'state': 'FINISHED',
        'endedAt': 1767200400,
        'errors': 0,
        'processedBytes': 0,
        'examinedBytes': 3 << 40,
      },
      'members': [
        for (final id in ['sda', 'sdb', 'sdc'])
          {
            'name': id,
            'role': id == 'sdc' ? 'cache' : 'mirror',
            'state': 'ONLINE',
            'readErrors': 0,
            'writeErrors': 0,
            'checksumErrors': 0,
          },
      ],
    };

void main() {
  late AuthController auth;
  late MockAdapter adapter;
  late FutureOr<ResponseBody> Function() reply;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final files = MockAdapter((request) =>
        request.uri.path.endsWith('/auth/login')
            ? MockAdapter.text('file-session')
            : MockAdapter.json({'files': {}}));
    auth = AuthController(
      prefs: await PreferencesStore.create(),
      clientFactory: (url) => FileBrowserClient(baseUrl: url, adapter: files),
    );
    await auth.beginSetup(
        baseUrl: 'https://example.org', username: 'Sam', password: 'sample');
    expect(auth.stage, AuthStage.authenticated);
    addTearDown(auth.dispose);
    reply = () => MockAdapter.json(_snapshot());
    adapter = MockAdapter((_) => reply());
  });

  Future<void> open(WidgetTester tester,
      {bool configured = true, double scale = 1, double width = 360}) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (configured) {
      await auth.setHealthConnection(
          HealthConnection('https://monitor.example.org', 'r' * 40));
    }
    await tester.pumpWidget(ChangeNotifierProvider<AuthController>.value(
      value: auth,
      child: l10nWrap(Builder(
          builder: (context) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: HealthScreen(
                    client: HealthClient(adapter: adapter),
                    onOpenStatus: () {}),
              ))),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('CPU, RAM, and temperature share one row with aligned meters',
      (tester) async {
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'host': {
            'cpuTemperatureC': 46,
            'cpuPercent': 5.3,
            'logicalCpus': 4,
            'ramUsedBytes': 497,
            'ramTotalBytes': 1000,
          },
        });
    await open(tester, width: 411);
    final bars = find.byType(LinearProgressIndicator);
    expect(bars, findsNWidgets(3));
    final cpu = tester.getRect(bars.at(0));
    final ram = tester.getRect(bars.at(1));
    final temp = tester.getRect(bars.at(2));
    expect(cpu.right, lessThan(ram.left));
    expect(ram.right, lessThan(temp.left));
    expect(cpu.top, ram.top);
    expect(ram.top, temp.top);
    expect(temp.width, closeTo(cpu.width, 1));
    final degrees = tester.widget<Text>(find.text('46 °C')).style!;
    final usage = tester.widget<Text>(find.text('5.3%')).style!;
    expect(degrees.fontSize, usage.fontSize);
    expect(degrees.fontWeight, usage.fontWeight);
    final gauge = tester.widget<LinearProgressIndicator>(bars.at(2));
    expect(gauge.value, 0.46);
    expect(find.semantics.byLabel(RegExp('46 °C')), findsOne);
    expect(find.semantics.byValue('46'), findsNothing);
    expect(find.text('CPU\nNormal'), findsOneWidget);
    expect(find.textContaining('0–100 °C'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('temperature colors change at each sensor threshold',
      (tester) async {
    var host = <String, int>{};
    var drive = 44;
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'host': host,
          'drives': [
            {
              'id': 'Backup',
              'kind': 'HDD',
              'sampledAt': DateTime.now().millisecondsSinceEpoch ~/ 1000,
              'temperatureC': drive,
            }
          ],
        });
    await open(tester);
    final colors =
        Theme.of(tester.element(find.byType(HealthScreen))).colorScheme;
    for (final (source, field, warm, hot) in [
      ('CPU', 'cpuTemperatureC', 70, 85),
      ('System', 'systemTemperatureC', 45, 55),
      ('Hottest drive', null, 45, 55),
    ]) {
      for (final (value, label, color) in [
        (warm - 1, 'Normal', colors.primary),
        (warm, 'Warm', const Color(0xff806000)),
        (hot - 1, 'Warm', const Color(0xff806000)),
        (hot, 'Hot', colors.error),
      ]) {
        host = {if (field != null) field: value};
        if (field == null) drive = value;
        await tester.pump(const Duration(seconds: 31));
        await tester.pumpAndSettle();
        expect(find.text('$source\n$label'), findsOneWidget);
        final bar = tester.widget<LinearProgressIndicator>(
            find.byType(LinearProgressIndicator));
        expect(bar.color, color);
        expect(tester.widget<Text>(find.text('$value °C')).style!.color, color);
      }
    }
    await tester.tap(find.text('Backup'));
    await tester.pumpAndSettle();
    final reading = find.descendant(
        of: find.byType(ExpansionTile), matching: find.text('55 °C'));
    expect(tester.widget<Text>(reading).style!.color, colors.error);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('drive temperature shows status after the reading',
      (tester) async {
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'drives': [
            {
              'id': 'SSD 1',
              'kind': 'SSD',
              'temperatureC': 49,
              'powerOnHours': 48010,
              'selfTest': 'Background short · Completed',
              'selfTestHours': 47911,
              'sampledAt': DateTime.now().millisecondsSinceEpoch ~/ 1000,
            },
          ],
        });
    await open(tester, width: 411);
    await tester.tap(find.text('SSD 1'));
    await tester.pumpAndSettle();
    final reading = find.descendant(
        of: find.byType(ExpansionTile), matching: find.text('49 °C'));
    final degrees = tester.getRect(reading);
    expect(
        tester.getRect(find.text('Temperature')).bottom, lessThan(degrees.top));
    expect(tester.getRect(find.text('Warm')).top,
        greaterThanOrEqualTo(degrees.bottom));
    expect(find.text('Power-on hours'), findsOneWidget);
    expect(degrees.top, tester.getRect(find.text('48,010 h')).top);
    expect(find.text('2,000 days 10 hours'), findsOneWidget);
    expect(find.textContaining('47,911'), findsNothing);
    expect(find.text('Background short · Completed\n4 days 3 hours ago'),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('self-test age uses fresh drive runtime and valid counters',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final drive = <String, Object?>{
      'id': 'Backup',
      'selfTest': 'Completed',
      'sampledAt': now,
      'powerOnHours': 0,
      'selfTestHours': 0,
    };
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'drives': [drive]
        });
    await open(tester);
    await tester.tap(find.text('Backup'));
    await tester.pumpAndSettle();
    expect(find.text('0 hours'), findsOneWidget);
    expect(find.text('Completed\nLess than 1 hour ago'), findsOneWidget);
    for (final (hours, at, age) in [
      (1, 0, '1 hour ago'),
      (24, 0, '1 day ago'),
      (25, 0, '1 day 1 hour ago'),
      (25, 26, null),
      (25, null, null),
      (null, 47911, 'At 1,996 days 7 hours of runtime'),
    ]) {
      drive['powerOnHours'] = hours;
      drive['selfTestHours'] = at;
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(find.text(age == null ? 'Completed' : 'Completed\n$age'),
          findsOneWidget);
    }
    drive['powerOnHours'] = 48010;
    drive['sampledAt'] = now - 1200;
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('Completed\nAt 1,996 days 7 hours of runtime'),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('temperature scale limits only the bar', (tester) async {
    var degrees = 105;
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'host': {'systemTemperatureC': degrees},
          'drives': [],
        });
    await open(tester);
    final bar = find.byType(LinearProgressIndicator);
    expect(find.text('105 °C'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(bar).value, 1);
    degrees = -4;
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('-4 °C'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(bar).value, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('host summary prefers the system sensor, then CPU, then drives',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final host = <String, Object>{
      'systemTemperatureC': 29,
      'cpuTemperatureC': 48,
    };
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'host': host,
          'drives': [
            {'id': 'a', 'temperatureC': 27, 'sampledAt': now},
            {'id': 'b', 'temperatureC': 42, 'sampledAt': now - 240},
            {'id': 'c', 'temperatureC': 75, 'sampledAt': now - 1200},
            {'id': 'd', 'temperatureC': 31, 'sampledAt': now},
          ],
        });
    await open(tester);
    expect(find.text('System\nNormal'), findsOneWidget);
    expect(find.text('29 °C'), findsOneWidget);
    host['systemTemperatureC'] = 999;
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('CPU\nNormal'), findsOneWidget);
    expect(find.text('48 °C'), findsOneWidget);
    host.clear();
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hottest drive'), findsOneWidget);
    final summary =
        find.ancestor(of: find.text('Temp'), matching: find.byType(Card));
    final reading = find.descendant(of: summary, matching: find.text('42 °C'));
    expect(reading, findsOneWidget);
    reply = () => MockAdapter.text('Offline', status: 503);
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hottest drive'), findsNothing);
    expect(reading, findsNothing);
    expect(find.bySemanticsLabel(RegExp('42 °C, Normal')), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stale samples never supply a summary temperature',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'sampledAt': now - 200,
          'host': {'systemTemperatureC': 32},
        });
    await open(tester);
    expect(find.text('32 °C'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'drives': [
            {'id': 'a', 'temperatureC': 28, 'sampledAt': now - 960},
            {'id': 'b', 'temperatureC': 36, 'sampledAt': now + 500},
            {'id': 'c', 'temperatureC': '37', 'sampledAt': now},
          ],
        });
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
    expect(find.textContaining('Hottest drive'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pool details survive refresh and suppress stale successes',
      (tester) async {
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'pools': [_pool()]
        });
    await open(tester);
    expect(find.text('ZFS pools'), findsOneWidget);
    expect(find.text('Online'), findsOneWidget);
    expect(find.textContaining('3.0 TB of 8.0 TB'), findsOneWidget);
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    expect(find.text('Fragmentation'), findsOneWidget);
    expect(find.text('12%'), findsOneWidget);
    expect(find.textContaining('Scrub'), findsWidgets);
    expect(find.text('Checksum errors'), findsOneWidget);
    expect(find.textContaining('sdc'), findsOneWidget);
    reply = () => MockAdapter.text('unavailable', status: 503);
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('Fragmentation'), findsOneWidget);
    expect(find.textContaining('Online'), findsNothing);
    expect(find.text('Out of date'), findsWidgets);
    reply = () => MockAdapter.text('unauthorized', status: 401);
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('Archive'), findsNothing);
  });

  testWidgets('device errors flag an online pool without changing its state',
      (tester) async {
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'pools': [
            {
              ..._pool(),
              'members': [
                {
                  'name': 'sdb',
                  'state': 'ONLINE',
                  'role': 'mirror',
                  'checksumErrors': 4
                },
              ],
            },
          ],
        });
    await open(tester);
    expect(find.text('Check pool'), findsOneWidget);
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    expect(find.text('Online'), findsOneWidget);
    expect(find.textContaining('Checksum 4'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('degraded pool, active resilver and failed member fit large text',
      (tester) async {
    final name = 'Vault${'A' * 55}';
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'pools': [
            {
              ..._pool(),
              'name': name,
              'state': 'DEGRADED',
              'scan': {
                'state': 'SCANNING',
                'kind': 'RESILVER',
                'progressPercent': 43.2
              },
              'members': [
                {
                  'name': 'sda',
                  'role': 'mirror',
                  'state': 'FAULTED',
                  'checksumErrors': 4
                }
              ],
            }
          ]
        });
    await open(tester, width: 320, scale: 1.7);
    await tester.ensureVisible(find.text(name));
    await tester.pumpAndSettle();
    expect(find.text('Degraded'), findsOneWidget);
    expect(find.textContaining('43.2%'), findsWidgets);
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
    expect(find.textContaining('Resilver'), findsWidgets);
    expect(find.textContaining('Faulted'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('older monitors omit ZFS and failed ZFS reads keep other metrics',
      (tester) async {
    await open(tester);
    expect(find.text('ZFS pools'), findsNothing);
    reply = () => MockAdapter.json({..._snapshot(), 'pools': null});
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('ZFS pools'), findsOneWidget);
    expect(find.text('Unavailable'), findsWidgets);
    expect(find.text('15.0%'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('host usage, device identity, warnings, wear and SMART details',
      (tester) async {
    await open(tester);
    expect(find.text('15.0%'), findsOneWidget);
    expect(find.text('1.2 of 8\nlogical CPUs'), findsOneWidget);
    expect(find.text('37.5%'), findsOneWidget);
    expect(find.text('3.0 GB used\n8.0 GB total'), findsOneWidget);
    expect(find.text('Check drive'), findsOneWidget);
    expect(find.text('Out of date'), findsOneWidget);
    expect(find.text('SMART passed'), findsNWidgets(2));
    expect(find.text('1d 3h 31m'), findsOneWidget);
    await tester.tap(find.textContaining('Disk 1'));
    await tester.pumpAndSettle();
    expect(find.text('Example model'), findsOneWidget);
    expect(find.text('Pending sectors'), findsOneWidget);
    expect(find.text('31 °C'), findsOneWidget);
    expect(find.text('3,400 h'), findsOneWidget);
    expect(find.text('141 days 16 hours'), findsOneWidget);
    expect(find.text('Short · Completed\n8 days 8 hours ago'), findsOneWidget);
    expect(find.text('SMART passed'), findsNWidgets(2));
    await tester.ensureVisible(find.textContaining('Disk 4'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Disk 4'));
    await tester.pumpAndSettle();
    expect(find.text('Endurance used'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a warning explains the logged errors even when SMART passes',
      (tester) async {
    await open(tester);
    await tester.tap(find.textContaining('Disk 2'));
    await tester.pumpAndSettle();
    expect(find.text('Check drive'), findsOneWidget);
    expect(find.text('SMART passed'), findsNWidgets(3));
    expect(find.text('Logged errors'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
    reply = () => MockAdapter.text('Offline', status: 503);
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('Logged errors'), findsOneWidget);
    expect(find.text('SMART passed'), findsNothing);
    expect(find.text('Out of date'), findsNWidgets(4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('SSD endurance shows the reported percentage past the limit',
      (tester) async {
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'drives': [
            {
              'id': 'SSD 1',
              'kind': 'SSD',
              'wearPercent': 112,
              'sampledAt': DateTime.now().millisecondsSinceEpoch ~/ 1000,
            },
          ],
        });
    await open(tester);
    await tester.tap(find.text('SSD 1'));
    await tester.pumpAndSettle();
    expect(find.text('112%'), findsOneWidget);
    expect(
        tester
            .widgetList<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator))
            .last
            .value,
        1);
    expect(find.text('Pending sectors'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('narrow phone and large text keep details accessible',
      (tester) async {
    final model = 'Long model name ${'AB' * 32}';
    const result = 'Extended offline · Completed with a read failure';
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'drives': [
            {
              'id': 'Disk 1',
              'kind': 'HDD',
              'model': model,
              'role': 'System + ZFS cache',
              'powerOnHours': 123456,
              'temperatureC': 0,
              'selfTest': result,
              'selfTestFailed': true,
              'sampledAt': DateTime.now().millisecondsSinceEpoch ~/ 1000,
            },
          ],
        });
    await open(tester, width: 320, scale: 1.7);
    final title = find.textContaining('Disk 1');
    expect(find.textContaining('Hottest drive'), findsOneWidget);
    expect(find.text('0 °C'), findsOneWidget);
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(find.text('Last self-test'), findsOneWidget);
    expect(find.text(result), findsOneWidget);
    expect(find.text(model), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(ExpansionTile), matching: find.text('0 °C')),
        findsOneWidget);
    expect(find.text('123,456 h'), findsOneWidget);
    expect(find.text('5,144 days'), findsOneWidget);
    expect(find.text('0 hours'), findsNothing);
    expect(find.text('Unavailable'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('failed refresh marks old data and denial clears it',
      (tester) async {
    await open(tester);
    reply = () => MockAdapter.text('sensitive diagnostics', status: 503);
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('Studio NAS'), findsOneWidget);
    expect(find.text('SMART passed'), findsNothing);
    expect(find.text('Out of date'), findsNWidgets(4));
    expect(find.textContaining('sensitive'), findsNothing);
    reply = () => MockAdapter.text('invalid token', status: 401);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Studio NAS'), findsNothing);
    expect(find.textContaining('rejected'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(adapter.requests, hasLength(3));
  });

  testWidgets('setup is opt-in and changing the address requires a new token',
      (tester) async {
    await open(tester, configured: false);
    expect(adapter.requests, isEmpty);
    await tester.tap(find.text('Connect monitor'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byType(TextField).first, 'https://monitor.example.org');
    await tester.enterText(find.byType(TextField).last, 'r' * 40);
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('Studio NAS'), findsOneWidget);
    await tester.tap(find.byTooltip('Monitor settings'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byType(TextField).first, 'https://other.example.org');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.textContaining('valid read-only'), findsOneWidget);
    expect(adapter.requests, hasLength(1));
    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();
    expect(await auth.healthConnection(), isNull);
    expect(find.text('Studio NAS'), findsNothing);
    await tester.pump(const Duration(minutes: 1));
    expect(adapter.requests, hasLength(1));
  });

  testWidgets('verify a replacement before saving and reuse the first report',
      (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('Monitor settings'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byType(TextField).first, 'https://new.example.org');
    await tester.enterText(find.byType(TextField).last, 'z' * 40);
    reply = () => MockAdapter.text('private error', status: 401);
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect((await auth.healthConnection())?.baseUrl,
        'https://monitor.example.org');
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('rejected'), findsOneWidget);
    expect(find.textContaining('private error'), findsNothing);
    reply = () => MockAdapter.json({
          ..._snapshot(),
          'host': {'name': 'New NAS'}
        });
    await tester.enterText(find.byType(TextField).last, 'y' * 40);
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect((await auth.healthConnection())?.token, 'y' * 40);
    expect(find.text('New NAS'), findsOneWidget);
    expect(adapter.requests, hasLength(3));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pause stops refresh and exit ignores delayed responses',
      (tester) async {
    await open(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(minutes: 1));
    expect(adapter.requests, hasLength(1));
    final waiting = Completer<ResponseBody>();
    reply = () => waiting.future;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    waiting.complete(MockAdapter.json(_snapshot()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
