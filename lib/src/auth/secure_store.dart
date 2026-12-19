import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/filebrowser_client.dart';
import '../api/health.dart';

enum ServerType {
  quantum('Quantum'),
  openCloud('OpenCloud');

  const ServerType(this.label);
  final String label;
}

typedef DriveAccount = ({
  ServerType serverType,
  String baseUrl,
  String username
});

/// Show the shortest distinct suffix when a server repeats a Space name.
String driveLabel(Map<String, String> drives, String id) {
  final name = drives[id] ?? id;
  final others = drives.keys.where((key) => key != id && drives[key] == name);
  if (others.isEmpty) return name;
  var start = id.length > 6 ? id.length - 6 : 0;
  while (start > 0 && others.any((key) => key.endsWith(id.substring(start)))) {
    start--;
  }
  return '$name · ${start > 0 ? '…' : ''}${id.substring(start)}';
}

/// Keep credentials private. The picker receives only the account and drive labels.
class DriveLogin {
  DriveLogin({
    required this.baseUrl,
    required this.username,
    required this.password,
    required this.serverType,
    this.oidcUserId,
    this.refreshToken,
    this.rememberMe = true,
    this.position = 0,
    this.number = 1,
    this.nickname,
    this.source,
    this.health,
    this.drives = const {},
  });

  final String baseUrl;
  final String username;
  final String password;
  final String? oidcUserId;
  String? refreshToken;
  final ServerType serverType;
  final bool rememberMe;
  int position;
  int number;
  String? nickname;
  String get connectionName => nickname ?? '${serverType.label} $number';
  String? source;
  Map<String, String> drives;
  HealthConnection? health;

  DriveAccount get account =>
      (serverType: serverType, baseUrl: baseUrl, username: username);

  Map<String, Object?> toJson() => {
        'baseUrl': baseUrl,
        'username': username,
        if (oidcUserId == null) 'password': password,
        if (oidcUserId != null) ...{
          'oidcUserId': oidcUserId,
          'refreshToken': refreshToken,
        },
        'serverType': serverType.name,
        'position': position,
        'number': number,
        if (nickname != null) 'nickname': nickname,
        'source': source,
        'drives': drives,
        if (health != null)
          'health': {'url': health!.baseUrl, 'token': health!.token},
      };

  static DriveLogin fromJson(Map<String, dynamic> map) {
    final raw = map['health'] as Map?;
    final type = ServerType.values.byName(map['serverType'] as String);
    final id = map['oidcUserId'] as String?;
    final refresh = map['refreshToken'] as String?;
    if ((id != null || refresh != null) &&
        (type != ServerType.openCloud ||
            id == null ||
            id.isEmpty ||
            refresh == null ||
            refresh.isEmpty ||
            map.containsKey('password'))) {
      throw const FormatException('Invalid OpenCloud sign-in.');
    }
    return DriveLogin(
      baseUrl: FileBrowserClient.normalizeBase(map['baseUrl'] as String),
      username: map['username'] as String,
      password: id == null ? map['password'] as String : '',
      oidcUserId: id,
      refreshToken: refresh,
      serverType: type,
      position: map['position'] as int? ?? 0,
      number: map['number'] as int? ?? 1,
      nickname: map['nickname'] as String?,
      source: map['source'] as String?,
      drives:
          Map<String, String>.unmodifiable(map['drives'] as Map? ?? const {}),
      health: raw == null
          ? null
          : HealthConnection(raw['url'] as String, raw['token'] as String),
    );
  }
}

/// Keep all remembered logins in one encrypted record, most recent first.
class SecureStore {
  SecureStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  bool _legacy = false;
  static const _kCredentials = 'fb_credentials';
  static const _kBaseUrl = 'fb_base_url';
  static const _kUsername = 'fb_username';
  static const _kPassword = 'fb_password';
  static const _kJwt = 'fb_jwt';
  static const _kAutomatic = 'fb_auto_sign_in';
  static const _kHealth = 'nas_health';

  Future<HealthConnection?> readHealth(String server, String user) async {
    final login = await read();
    if (login?.baseUrl != server || login?.username != user) return null;
    return login?.health;
  }

  Future<bool> get automaticSignIn async =>
      await _storage.read(key: _kAutomatic) == 'true';

  Future<void> setAutomaticSignIn(bool enabled) => enabled
      ? _storage.write(key: _kAutomatic, value: 'true')
      : _storage.delete(key: _kAutomatic);

  Future<bool> get hasCredentials async => await read() != null;

  Future<void> saveAccounts(List<DriveLogin> logins) async {
    final saved = logins.where((login) => login.rememberMe).toList();
    if (saved.isEmpty) {
      await clear();
      return;
    }
    await _storage.write(key: _kCredentials, value: jsonEncode(saved));
    if (!_legacy) return;
    for (final key in [_kBaseUrl, _kUsername, _kPassword, _kHealth]) {
      await _storage.delete(key: key);
    }
    _legacy = false;
  }

  Future<DriveLogin?> read() async => (await readAccounts()).firstOrNull;

  Future<List<DriveLogin>> readAccounts() async {
    final values = await _storage.readAll();
    _legacy = values.containsKey(_kBaseUrl) || values.containsKey(_kHealth);
    final raw = values[_kCredentials];
    final data = raw == null ? null : jsonDecode(raw);
    if (data is List) {
      return [
        for (final entry in data)
          DriveLogin.fromJson(entry as Map<String, dynamic>)
      ];
    }

    // Builds through 19 stored a single account and separate monitor settings.
    final DriveLogin login;
    if (data is Map<String, dynamic>) {
      login = DriveLogin.fromJson(data);
    } else {
      final baseUrl = values[_kBaseUrl];
      final username = values[_kUsername];
      final password = values[_kPassword];
      if (baseUrl == null || username == null || password == null) return [];
      login = DriveLogin(
          baseUrl: FileBrowserClient.normalizeBase(baseUrl),
          username: username,
          password: password,
          serverType: ServerType.quantum);
    }
    final health = values[_kHealth];
    if (health != null) {
      final record = jsonDecode(health) as Map;
      if (record['server'] == login.baseUrl &&
          record['user'] == login.username) {
        login.health = HealthConnection(
            record['url'] as String, record['token'] as String);
      }
    }
    return [login];
  }

  Future<void> saveJwt(String jwt, {DriveAccount? account}) => _storage.write(
      key: _kJwt,
      value: account == null
          ? jwt
          : jsonEncode({
              'baseUrl': account.baseUrl,
              'username': account.username,
              'token': jwt,
            }));

  Future<String?> readJwt({DriveAccount? account}) async {
    final raw = await _storage.read(key: _kJwt);
    if (raw == null || !raw.startsWith('{')) return raw;
    final record = jsonDecode(raw) as Map;
    if (account != null &&
        (record['baseUrl'] != account.baseUrl ||
            record['username'] != account.username)) {
      return null;
    }
    return record['token'] as String?;
  }

  Future<void> clearJwt() => _storage.delete(key: _kJwt);
  Future<void> clear() => _storage.deleteAll();
}
