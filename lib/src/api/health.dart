import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'filebrowser_client.dart';

class HealthConnection {
  HealthConnection(String address, String key)
      : baseUrl = FileBrowserClient.normalizeBase(address),
        token = key.trim() {
    if (!baseUrl.startsWith('https://') ||
        !RegExp(r'^[a-zA-Z0-9._~-]{32,512}$').hasMatch(token)) {
      throw ArgumentError();
    }
  }

  final String baseUrl;
  final String token;

  Uri get endpoint {
    final base = Uri.parse(baseUrl);
    return base.path.endsWith('/v1/health')
        ? base
        : Uri.parse('$baseUrl/v1/health');
  }
}

enum HealthFailure { unavailable, denied, invalid, storage }

/// This client never receives FileBrowser credentials or follows redirects.
class HealthClient {
  HealthClient({HttpClientAdapter? adapter}) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  final _dio = Dio(BaseOptions(
    followRedirects: false,
    maxRedirects: 0,
    connectTimeout: const Duration(seconds: 6),
    receiveTimeout: const Duration(seconds: 8),
    receiveDataWhenStatusError: false,
  ));

  void close() => _dio.close(force: true);

  Future<HealthReport> fetch(HealthConnection connection) async {
    final cancel = CancelToken();
    final deadline = Timer(const Duration(seconds: 15), cancel.cancel);
    try {
      final response = await _dio.getUri<ResponseBody>(
        connection.endpoint,
        cancelToken: cancel,
        options: Options(
          headers: {'Authorization': 'Bearer ${connection.token}'},
          responseType: ResponseType.stream,
          validateStatus: (status) => status == 200,
        ),
      );
      final body = BytesBuilder(copy: false);
      await for (final chunk in response.data!.stream) {
        if (body.length + chunk.length > 256 * 1024) {
          cancel.cancel();
          throw HealthFailure.invalid;
        }
        body.add(chunk);
      }
      return HealthReport.parse(jsonDecode(utf8.decode(body.takeBytes())));
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 401 || status == 403) throw HealthFailure.denied;
      throw HealthFailure.unavailable;
    } on FormatException {
      throw HealthFailure.invalid;
    } on HealthFailure {
      rethrow;
    } catch (_) {
      throw HealthFailure.unavailable;
    } finally {
      deadline.cancel();
    }
  }
}

typedef _Json = Map<String, dynamic>;

String? _label(Object? value) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > 160 ||
      value.contains(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'))) {
    return null;
  }
  return value.trim();
}

int? _count(Object? value) => value is int && value >= 0 ? value : null;

int? _temperature(Object? value) =>
    value is int && value >= -50 && value <= 150 ? value : null;

DateTime? _date(Object? seconds) =>
    seconds is int && seconds > 0 && seconds <= 253402300799
        ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true)
        : null;

bool _stale(DateTime? sample, DateTime now, int minutes) =>
    sample == null ||
    now.difference(sample) > Duration(minutes: minutes) ||
    sample.difference(now) > const Duration(minutes: 1);

class HealthReport {
  HealthReport._(
      _Json host, this.sampledAt, this.drives, this.skipped, this.pools)
      : name = _label(host['name']),
        os = _label(host['os']),
        hardware = _label(host['hardware']),
        cpuModel = _label(host['cpuModel']),
        systemTemperature = _temperature(host['systemTemperatureC']),
        cpuTemperature = _temperature(host['cpuTemperatureC']),
        uptimeSeconds = _count(host['uptimeSeconds']),
        logicalCpus = _count(host['logicalCpus']),
        ramUsed = _count(host['ramUsedBytes']),
        ramTotal = _count(host['ramTotalBytes']) {
    final cpu = host['cpuPercent'];
    cpuPercent = cpu is num && cpu >= 0 && cpu <= 100 ? cpu.toDouble() : null;
  }

  factory HealthReport.parse(Object? json) {
    if (json is! _Json || json['version'] != 1 || json['host'] is! _Json) {
      throw const FormatException();
    }
    final drives = <HealthDrive>[];
    final ids = <String>{};
    final items = json['drives'];
    if (items is List) {
      for (final item in items) {
        if (drives.length == 64) break;
        if (item is! _Json) continue;
        final id = _label(item['id']);
        if (id != null && ids.add(id)) drives.add(HealthDrive._(id, item));
      }
    }
    return HealthReport._(
        json['host'] as _Json,
        _date(json['sampledAt']),
        drives,
        items is! List || items.length != drives.length,
        json.containsKey('pools') ? HealthPool.parseList(json['pools']) : null);
  }

  final DateTime? sampledAt;
  final String? name, os, hardware, cpuModel;
  final int? systemTemperature, cpuTemperature;
  final int? uptimeSeconds, logicalCpus, ramUsed, ramTotal;
  late final double? cpuPercent;
  final List<HealthDrive> drives;
  final List<HealthPool>? pools;
  final bool skipped;

  double? get ramFraction {
    final used = ramUsed, total = ramTotal;
    if (used == null || total == null || total <= 0 || used > total) {
      return null;
    }
    return used / total;
  }

  bool stale(DateTime now) => _stale(sampledAt, now, 2);

  int? hottestDriveTemperature(DateTime now) {
    int? hottest;
    for (final drive in drives) {
      final temp = drive.temperature;
      if (temp == null || drive.state(now) == DriveState.stale) continue;
      if (hottest == null || temp > hottest) hottest = temp;
    }
    return hottest;
  }
}

class ZfsCounters {
  ZfsCounters._(_Json data)
      : state = switch (data['state']) {
          'HEALTHY' => 'ONLINE',
          'ONLINE' ||
          'DEGRADED' ||
          'FAULTED' ||
          'UNAVAIL' ||
          'REMOVED' ||
          'OFFLINE' ||
          'SUSPENDED' ||
          'AVAIL' ||
          'INUSE' =>
            data['state'] as String,
          _ => null,
        },
        readErrors = _count(data['readErrors']),
        writeErrors = _count(data['writeErrors']),
        checksumErrors = _count(data['checksumErrors']);

  final String? state;
  final int? readErrors, writeErrors, checksumErrors;

  bool get needsAttention =>
      (state != null && !const {'ONLINE', 'AVAIL', 'INUSE'}.contains(state)) ||
      [readErrors, writeErrors, checksumErrors].any((n) => (n ?? 0) > 0);
}

class HealthPool extends ZfsCounters {
  HealthPool._(this.name, _Json data)
      : capacity = _count(data['capacityBytes']),
        allocated = _count(data['allocatedBytes']),
        free = _count(data['freeBytes']),
        fragmentation = switch (_count(data['fragmentationPercent'])) {
          final int n when n <= 100 => n,
          _ => null,
        },
        dataErrors = _count(data['dataErrors']),
        scan = ZfsScan.parse(data['scan']),
        members = data['members'] is List
            ? (data['members'] as List)
                .whereType<_Json>()
                .take(64)
                .map(ZfsMember._)
                .toList()
            : [],
        super._(data);

  static List<HealthPool> parseList(Object? items) {
    if (items is! List) return [];
    final pools = <HealthPool>[];
    final names = <String>{};
    for (final item in items.whereType<_Json>()) {
      final name = _label(item['name']);
      if (name == null || name.contains('/') || !names.add(name)) continue;
      pools.add(HealthPool._(name, item));
      if (pools.length == 16) break;
    }
    return pools;
  }

  final String name;
  final int? capacity, allocated, free, fragmentation, dataErrors;
  final ZfsScan? scan;
  final List<ZfsMember> members;

  double? get fraction {
    final total = capacity, used = allocated;
    if (total == null || total == 0 || used == null || used > total) {
      return null;
    }
    return used / total;
  }

  @override
  bool get needsAttention =>
      super.needsAttention ||
      (dataErrors ?? 0) > 0 ||
      (scan?.errors ?? 0) > 0 ||
      members.any((m) => m.needsAttention);
}

class ZfsMember extends ZfsCounters {
  ZfsMember._(super.data)
      : name = switch (_label(data['name'])) {
          final String id when !id.contains('/') => id,
          _ => null,
        },
        role = _label(data['role']),
        slowIos = _count(data['slowIos']),
        super._();

  final String? name, role;
  final int? slowIos;

  @override
  bool get needsAttention => super.needsAttention || (slowIos ?? 0) > 0;
}

class ZfsScan {
  ZfsScan._(_Json data)
      : resilver = data['kind'] == 'RESILVER',
        state = data['state'] as String,
        startedAt = _date(data['startedAt']),
        endedAt = _date(data['endedAt']),
        examined = _count(data['examinedBytes']),
        processed = _count(data['processedBytes']),
        errors = _count(data['errors']),
        progress = switch (data['progressPercent']) {
          final num n when n >= 0 && n <= 100 => n.toDouble(),
          _ => null,
        };

  static ZfsScan? parse(Object? data) {
    if (data is! _Json ||
        !const {'SCRUB', 'RESILVER'}.contains(data['kind']) ||
        !const {'SCANNING', 'PAUSED', 'FINISHED', 'CANCELED'}
            .contains(data['state'])) {
      return null;
    }
    return ZfsScan._(data);
  }

  final bool resilver;
  final String state;
  final DateTime? startedAt, endedAt;
  final int? examined, processed, errors;
  final double? progress;
  bool get active => state == 'SCANNING' || state == 'PAUSED';
}

enum DriveState { unknown, stale, passed, warning, failed }

class HealthDrive {
  HealthDrive._(this.id, _Json data)
      : model = _label(data['model']),
        kind = _label(data['kind']),
        role = _label(data['role']),
        sampledAt = _date(data['sampledAt']),
        temperature = _temperature(data['temperatureC']),
        capacity = _count(data['capacityBytes']),
        powerOnHours = _count(data['powerOnHours']),
        errors = _count(data['errors']),
        reallocated = _count(data['reallocatedSectors']),
        pending = _count(data['pendingSectors']),
        uncorrectable = _count(data['uncorrectableSectors']),
        crcErrors = _count(data['crcErrors']),
        grownDefects = _count(data['grownDefects']),
        selfTest = _label(data['selfTest']),
        selfTestHours = _count(data['selfTestHours']),
        selfTestFailed = data['selfTestFailed'] == true {
    final passed = data['smartPassed'];
    smartPassed = passed is bool ? passed : null;
    final wear = _count(data['wearPercent']);
    wearPercent = wear != null && wear <= 255 ? wear : null;
  }

  final String id;
  final String? model, role, kind, selfTest;
  final DateTime? sampledAt;
  final int? temperature,
      capacity,
      powerOnHours,
      errors,
      reallocated,
      pending,
      uncorrectable,
      crcErrors,
      grownDefects,
      selfTestHours;
  final bool selfTestFailed;
  late final bool? smartPassed;
  late final int? wearPercent;

  DriveState state(DateTime now) {
    if (_stale(sampledAt, now, 15)) return DriveState.stale;
    if (smartPassed == false) return DriveState.failed;
    if (selfTestFailed ||
        (wearPercent ?? 0) >= 100 ||
        [errors, reallocated, pending, uncorrectable, crcErrors, grownDefects]
            .any((counter) => (counter ?? 0) > 0)) {
      return DriveState.warning;
    }
    return smartPassed == true ? DriveState.passed : DriveState.unknown;
  }
}
