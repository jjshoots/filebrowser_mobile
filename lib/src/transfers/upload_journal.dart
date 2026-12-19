import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../auth/secure_store.dart';
import 'upload_source.dart';

/// Store signed upload locations and local paths only in encrypted storage.
class UploadJournal {
  static const _storage = FlutterSecureStorage();
  static const _prefix = 'fb_upload_';
  Future<void> _tail = Future.value();

  // A delayed write must never recreate an entry after cancel or sign-out.
  Future<void> _queue(Future<void> Function() operation) {
    final next = _tail.then((_) => operation());
    _tail = next.catchError((Object _) {});
    return next;
  }

  Future<void> save(PendingUpload entry) {
    final json = jsonEncode(entry.toJson());
    return _queue(
        () => _storage.write(key: '$_prefix${entry.id}', value: json));
  }

  Future<void> remove(String id) =>
      _queue(() => _storage.delete(key: '$_prefix$id'));

  Future<void> clear() => _queue(() async {
        for (final key in (await _storage.readAll()).keys) {
          if (key.startsWith(_prefix)) await _storage.delete(key: key);
        }
      });

  Future<bool> get hasEntries async {
    await _tail;
    return (await _storage.readAll())
        .keys
        .any((key) => key.startsWith(_prefix));
  }

  Future<List<PendingUpload>> read(
      String owner, DriveAccount account, String? userId) async {
    await _tail;
    final result = <PendingUpload>[];
    for (final item in (await _storage.readAll()).entries) {
      if (!item.key.startsWith(_prefix)) continue;
      try {
        final data = jsonDecode(item.value) as Map<String, dynamic>;
        if (data['owner'] != owner ||
            data['server'] != account.baseUrl ||
            data['provider'] != account.serverType.name ||
            data['username'] != account.username ||
            data['userId'] != userId) {
          continue;
        }
        final entry = PendingUpload.fromJson(data, account);
        if (item.key == '$_prefix${entry.id}') result.add(entry);
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      }
    }
    return result;
  }
}

class PendingUpload {
  PendingUpload({
    required this.owner,
    required this.account,
    required this.userId,
    required this.drive,
    required this.source,
    required this.path,
    required this.overwrite,
    String? id,
    String? session,
    this.total = -1,
    this.offset = 0,
    this.modified,
    this.tus,
  })  : id = id ?? 'chunked-${const Uuid().v4()}',
        session = session ?? const Uuid().v4();

  final String id, session, owner, path;
  final DriveAccount account;
  final String? drive, userId;
  final UploadSource source;
  final bool overwrite;
  int total, offset;
  int? modified;
  Map<String, String>? tus;

  Map<String, Object?> toJson() => {
        'owner': owner,
        'server': account.baseUrl,
        'username': account.username,
        'provider': account.serverType.name,
        'userId': userId,
        'drive': drive,
        'path': path,
        'overwrite': overwrite,
        'id': id,
        'session': session,
        'total': total,
        'offset': offset,
        'modified': modified,
        'tus': tus,
        ...switch (source) {
          PathUploadSource(:final path) => {'file': path},
          UriUploadSource(:final uri, :final name, :final size) => {
              'uri': uri.toString(),
              'name': name,
              'size': size
            },
        },
      };

  factory PendingUpload.fromJson(
      Map<String, dynamic> data, DriveAccount account) {
    final total = data['total'] as int;
    final offset = data['offset'] as int;
    if (total < -1 || offset < 0 || (offset > 0 && offset >= total)) {
      throw const FormatException();
    }
    return PendingUpload(
      id: data['id'] as String,
      session: data['session'] as String,
      owner: data['owner'] as String,
      account: account,
      userId: data['userId'] as String?,
      drive: data['drive'] as String?,
      path: data['path'] as String,
      overwrite: data['overwrite'] as bool,
      total: total,
      offset: offset,
      modified: data['modified'] as int?,
      tus: data['tus'] == null
          ? null
          : Map<String, String>.from(data['tus'] as Map),
      source: data['file'] == null
          ? UriUploadSource(
              uri: Uri.parse(data['uri'] as String),
              name: data['name'] as String,
              size: data['size'] as int?)
          : PathUploadSource(data['file'] as String),
    );
  }
}
