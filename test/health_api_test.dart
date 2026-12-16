import 'package:filebrowser_mobile/src/api/health.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/mock_adapter.dart';

void main() {
  final now = DateTime.utc(2026, 1, 1);
  final seconds = now.millisecondsSinceEpoch ~/ 1000;
  final connection = HealthConnection('https://example.org/monitor/', 'r' * 40);
  final payload = {
    'version': 1,
    'sampledAt': seconds,
    'host': {'cpuPercent': 0, 'ramUsedBytes': 3, 'ramTotalBytes': 8},
    'drives': [
      null,
      {
        'id': 'Disk 1',
        'smartPassed': true,
        'sampledAt': seconds,
        'pendingSectors': 1
      },
      {'id': 'Disk 2', 'smartPassed': true, 'sampledAt': seconds - 3600},
      {'id': 'Disk 3', 'smartPassed': true, 'sampledAt': seconds + 3600},
      {'id': 'Disk 4', 'smartPassed': true, 'powerOnHours': -1},
      {'id': 'Disk 5', 'smartPassed': false, 'sampledAt': seconds},
      {'id': 'Disk 6', 'sampledAt': seconds, 'errors': 0},
    ],
  };

  test('separates missing, stale, warning and failed drive readings', () {
    final report = HealthReport.parse(payload);
    expect(report.cpuPercent, 0);
    expect(report.ramFraction, 0.375);
    expect(report.stale(now), isFalse);
    expect(report.stale(now.add(const Duration(minutes: 4))), isTrue);
    expect(report.drives.map((d) => d.state(now)), [
      DriveState.warning,
      DriveState.stale,
      DriveState.stale,
      DriveState.stale,
      DriveState.failed,
      DriveState.unknown,
    ]);
    expect(report.drives[3].powerOnHours, isNull);
    expect(report.drives.last.errors, 0);
    expect(report.skipped, isTrue);
  });

  test('optional ZFS readings distinguish unknown, zero, and member errors',
      () {
    expect(HealthReport.parse(payload).pools, isNull);
    final report = HealthReport.parse({
      ...payload,
      'pools': [
        null,
        {'name': 'invalid\nname'},
        {
          'name': 'archive',
          'state': 'ONLINE',
          'checksumErrors': 0,
          'readErrors': -1,
          'allocatedBytes': 101,
          'capacityBytes': 100,
          'fragmentationPercent': 110,
          'members': [
            {'name': 'sda', 'state': 'ONLINE', 'checksumErrors': 4},
            {'name': '/dev/disk/by-id/private', 'state': 'bad'},
            'invalid'
          ],
          'scan': {
            'kind': 'SCRUB',
            'state': 'SCANNING',
            'progressPercent': 102
          },
        },
        {'name': 'archive'},
        {'name': 'backup', 'state': 'nonsense', 'scan': 'bad'},
      ],
    });
    final pools = report.pools!;
    expect(pools, hasLength(2));
    final pool = pools.first;
    expect(pool.readErrors, isNull);
    expect(pool.checksumErrors, 0);
    expect(pool.fraction, isNull);
    expect(pool.fragmentation, isNull);
    expect(pool.scan?.progress, isNull);
    expect(pool.members.last.name, isNull);
    expect(pool.members.last.state, isNull);
    expect(pool.needsAttention, isTrue);
    expect(pools.last.state, isNull);
    expect(pools.last.scan, isNull);
  });

  test('invalid metrics never become zero or a successful check', () {
    final report = HealthReport.parse({
      'version': 1,
      'host': {
        'cpuPercent': double.infinity,
        'ramUsedBytes': 12,
        'ramTotalBytes': 8
      },
      'drives': [
        {'id': 'SSD', 'smartPassed': 'true', 'sampledAt': seconds}
      ],
    });
    expect(report.stale(now), isTrue);
    expect(report.cpuPercent, isNull);
    expect(report.ramFraction, isNull);
    expect(report.drives.single.state(now), DriveState.unknown);
    for (final invalid in [
      null,
      {},
      {'version': 2, 'host': {}},
      {'version': 1, 'host': 'invalid'}
    ]) {
      expect(() => HealthReport.parse(invalid), throwsFormatException);
    }
  });

  test('connection accepts HTTPS and a dedicated, single-line token', () {
    for (final url in [
      'http://localhost',
      'https://a:b@example.org',
      'https://example.org/?key=abc',
      'https://example.org/#test',
      ''
    ]) {
      expect(() => HealthConnection(url, 'r' * 40), throwsArgumentError);
    }
    for (final token in ['', 'short', 'x\ny', 'x y']) {
      expect(() => HealthConnection('https://example.org', token),
          throwsArgumentError);
    }
  });

  test('uses one bounded GET with its own token and no redirects', () async {
    final adapter = MockAdapter((_) => MockAdapter.json(payload));
    final client = HealthClient(adapter: adapter);
    addTearDown(client.close);
    expect((await client.fetch(connection)).drives.length, 6);
    final request = adapter.requests.single;
    expect(request.uri.toString(), 'https://example.org/monitor/v1/health');
    expect(request.method, 'GET');
    expect(request.followRedirects, isFalse);
    expect(request.headers['Authorization'], 'Bearer ${connection.token}');
    expect(request.receiveTimeout, isNotNull);
  });

  test('accepts a complete monitor endpoint without appending the path twice',
      () async {
    final adapter = MockAdapter((_) => MockAdapter.json(payload));
    final client = HealthClient(adapter: adapter);
    addTearDown(client.close);
    const address = 'https://example.org/monitor/v1/health';
    await client.fetch(HealthConnection('$address/', 'r' * 40));
    expect(adapter.requests.single.uri.toString(), address);
  });

  test(
      'rejects redirects, denial, invalid JSON and oversized bodies without leaking details',
      () async {
    for (final (body, failure) in [
      for (final status in [301, 401, 403, 500, 201])
        (
          MockAdapter.json(payload, status: status),
          status == 401 || status == 403
              ? HealthFailure.denied
              : HealthFailure.unavailable
        ),
      (
        MockAdapter.json({...payload, 'padding': 'x' * 300000}),
        HealthFailure.invalid
      ),
      (MockAdapter.text('broken JSON'), HealthFailure.invalid),
    ]) {
      final adapter = MockAdapter((_) => body);
      final client = HealthClient(adapter: adapter);
      addTearDown(client.close);
      await expectLater(client.fetch(connection), throwsA(failure));
      expect(adapter.requests, hasLength(1));
    }
  });

  test('limits oversized inventories and drops duplicate IDs', () {
    final report = HealthReport.parse({
      ...payload,
      'drives': [
        {'id': 'Disk 0'},
        for (var i = 0; i < 1000; i++) {'id': 'Disk $i'},
      ],
    });
    expect(report.drives, hasLength(64));
    expect(report.drives.last.id, 'Disk 63');
    expect(report.skipped, isTrue);
  });
}
