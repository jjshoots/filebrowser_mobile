import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/health.dart';

/// Keeps remembered sign-in details and the unlock choice in secure storage.
class SecureStore {
  SecureStore([FlutterSecureStorage? storage])
      // Since v10 the Android backend encrypts with its own ciphers by default
      // (Jetpack Security is deprecated); data written under v9's
      // encryptedSharedPreferences option is migrated on first access.
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _kBaseUrl = 'fb_base_url';
  static const _kUsername = 'fb_username';
  static const _kPassword = 'fb_password';
  static const _kJwt = 'fb_jwt';
  static const _kAutomatic = 'fb_auto_sign_in';
  static const _kHealth = 'nas_health';

  Future<HealthConnection?> readHealth(String server, String user) async {
    final raw = await _storage.read(key: _kHealth);
    if (raw == null) return null;
    final record = jsonDecode(raw) as Map<String, dynamic>;
    if (record['server'] != server || record['user'] != user) return null;
    return HealthConnection(record['url'] as String, record['token'] as String);
  }

  Future<void> saveHealth(
      String server, String user, HealthConnection? connection) {
    if (connection == null) return _storage.delete(key: _kHealth);
    return _storage.write(
        key: _kHealth,
        value: jsonEncode({
          'server': server,
          'user': user,
          'url': connection.baseUrl,
          'token': connection.token,
        }));
  }

  // Accounts saved before this option existed still require device unlock.
  Future<bool> get automaticSignIn async =>
      await _storage.read(key: _kAutomatic) == 'true';

  Future<void> setAutomaticSignIn(bool enabled) => enabled
      ? _storage.write(key: _kAutomatic, value: 'true')
      : _storage.delete(key: _kAutomatic);

  Future<bool> get hasCredentials async {
    final values = await _storage.readAll();
    return values.containsKey(_kBaseUrl) &&
        values.containsKey(_kUsername) &&
        values.containsKey(_kPassword);
  }

  Future<void> save({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    await _storage.write(key: _kBaseUrl, value: baseUrl);
    await _storage.write(key: _kUsername, value: username);
    await _storage.write(key: _kPassword, value: password);
  }

  Future<({String baseUrl, String username, String password})?> read() async {
    final baseUrl = await _storage.read(key: _kBaseUrl);
    final username = await _storage.read(key: _kUsername);
    final password = await _storage.read(key: _kPassword);
    if (baseUrl == null || username == null || password == null) return null;
    return (baseUrl: baseUrl, username: username, password: password);
  }

  /// The cached JWT (kept fresh via renew). Null until a login succeeds.
  Future<void> saveJwt(String jwt) => _storage.write(key: _kJwt, value: jwt);
  Future<String?> readJwt() => _storage.read(key: _kJwt);
  Future<void> clearJwt() => _storage.delete(key: _kJwt);

  Future<void> clear() => _storage.deleteAll();
}
