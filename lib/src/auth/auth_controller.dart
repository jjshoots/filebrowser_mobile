import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

import '../api/filebrowser_client.dart';
import '../api/health.dart';
import '../api/models.dart';
import '../data/preferences_store.dart';
import 'secure_store.dart';

enum AuthStage {
  /// No stored credentials — show the setup form (server URL + credentials).
  needsSetup,

  /// Credentials exist; waiting for biometric unlock.
  locked,

  /// Logged in, but the server exposes several sources and none is remembered —
  /// the user must pick one before browsing.
  needsSource,

  /// A valid JWT is held and a source is selected; the file browser is usable.
  authenticated,

  /// A biometric/network step is in flight.
  busy,
}

/// Restores remembered sessions and keeps temporary sign-ins in memory.
class AuthController extends ChangeNotifier {
  AuthController({
    required PreferencesStore prefs,
    SecureStore? store,
    FileBrowserClient Function(String)? clientFactory,
    LocalAuthentication? localAuth,
    Future<void> Function()? onForget,
  })  : _prefs = prefs,
        _store = store ?? SecureStore(),
        _createClient =
            clientFactory ?? ((url) => FileBrowserClient(baseUrl: url)),
        _localAuth = localAuth ?? LocalAuthentication(),
        _onForget = onForget;

  final PreferencesStore _prefs;
  final SecureStore _store;
  final FileBrowserClient Function(String) _createClient;

  bool _hasSavedLogin = false;
  bool get hasSavedLogin => _hasSavedLogin;
  final LocalAuthentication _localAuth;

  /// Invoked on "sign out & forget" so dependent services (e.g. the transfer
  /// service's persisted task database, which caches auth headers) can wipe
  /// any session state they hold outside secure storage.
  final Future<void> Function()? _onForget;

  AuthStage _stage = AuthStage.busy;
  AuthStage get stage => _stage;

  String? _error;
  String? get error => _error;

  FileBrowserClient? _client;
  FileBrowserClient? get client => _client;

  FbUser? _user;
  FbUser? get user => _user;

  HealthConnection? _temporaryHealth;

  Future<HealthConnection?> healthConnection() async {
    final active = client;
    final account = user;
    if (active == null || account == null) return null;
    if (!hasSavedLogin) return _temporaryHealth;
    final saved = await _store.readHealth(active.baseUrl, account.username);
    return identical(active, client) ? saved : null;
  }

  Future<void> setHealthConnection(HealthConnection? connection) async {
    final active = client;
    final account = user;
    if (active == null || account == null) return;
    if (hasSavedLogin) {
      await _store.saveHealth(active.baseUrl, account.username, connection);
    } else {
      _temporaryHealth = connection;
    }
  }

  List<String> _availableSources = const [];

  /// Drives the server lists for this session.
  List<String> get availableSources => _availableSources;

  Future<void> bootstrap() async {
    _setStage(AuthStage.busy);
    try {
      _hasSavedLogin = await _store.hasCredentials;
      if (!_hasSavedLogin) {
        if (_prefs.transferOwner != null) {
          await _finishForget();
        } else {
          _setStage(AuthStage.needsSetup);
        }
      } else if (await _store.automaticSignIn) {
        await _restore();
      } else {
        _setStage(AuthStage.locked);
      }
    } catch (_) {
      _fail('Could not restore your sign-in. Unlock to try again.',
          AuthStage.locked);
    }
  }

  Future<void> beginSetup({
    required String baseUrl,
    required String username,
    required String password,
    bool rememberMe = false,
  }) async {
    _setStage(AuthStage.busy);
    var saving = false;
    try {
      final client = _createClient(baseUrl);
      final user = await client.login(username, password);
      if (rememberMe) {
        saving = true;
        await _store.save(
          baseUrl: client.baseUrl,
          username: username,
          password: password,
        );
        await _store.saveJwt(client.token!);
        await _store.setAutomaticSignIn(true);
      }
      _hasSavedLogin = rememberMe;
      await _startSession(client, user);
    } catch (e) {
      _hasSavedLogin = false;
      if (saving) {
        await _store.clear();
        await _prefs.setSourceName(null);
      }
      _fail('Sign in failed: ${_friendly(e)}', AuthStage.needsSetup);
    }
  }

  Future<bool> unlockWithBiometrics({bool staySignedIn = false}) async {
    _setStage(AuthStage.busy);
    try {
      if (!await _localAuth.isDeviceSupported()) {
        _fail('Set up a screen lock on your device to unlock your account.',
            AuthStage.locked);
        return false;
      }
      final ok = await _localAuth.authenticate(
        localizedReason: 'Unlock Ametsuyu Files',
        options: const AuthenticationOptions(
          stickyAuth: true,
          biometricOnly: false,
        ),
      );
      if (!ok) {
        _fail('Authentication canceled.', AuthStage.locked);
        return false;
      }
      return await _restore(staySignedIn: staySignedIn);
    } catch (e) {
      _fail('Unlock failed: ${_friendly(e)}', AuthStage.locked);
      return false;
    }
  }

  /// Only a successful explicit unlock can change the saved unlock preference.
  Future<bool> _restore({bool? staySignedIn}) async {
    final creds = await _store.read();
    if (creds == null) {
      _hasSavedLogin = false;
      _setStage(AuthStage.needsSetup);
      return false;
    }
    final client = _createClient(creds.baseUrl);
    final cached = await _store.readJwt();
    final FbUser user;
    final fromCache = cached != null && FileBrowserClient.isTokenValid(cached);
    if (fromCache) {
      client.adoptToken(cached);
      final decoded = FileBrowserClient.userFromToken(cached);
      user = FbUser(
        username: creds.username,
        canCreate: decoded.createPermission,
        canModify: decoded.canModify,
      );
    } else {
      user = await client.login(creds.username, creds.password);
      await _store.saveJwt(client.token!);
    }
    if (staySignedIn != null) {
      await _store.setAutomaticSignIn(staySignedIn);
    }
    _hasSavedLogin = true;
    await _startSession(client, user, fromCache: fromCache);
    return true;
  }

  /// Retry discovery if the server didn't list all drives at sign-in.
  Future<void> refreshSources() async {
    final client = _client;
    if (client == null) return;
    final sources = await client.listSources();
    if (_client != client) return;
    _availableSources = List.unmodifiable(sources.keys);
    notifyListeners();
  }

  /// Select a drive without redirecting pending requests and upload retries.
  Future<void> selectSource(String name) async {
    final client = _client;
    if (client == null ||
        client.source == name ||
        !_availableSources.contains(name)) {
      return;
    }
    if (_stage == AuthStage.authenticated) {
      _client = _createClient(client.baseUrl)
        ..adoptToken(client.token!)
        ..onSessionExpired = client.onSessionExpired
        ..onTokenChanged = client.onTokenChanged;
      client.onSessionExpired = null;
      client.onTokenChanged = null;
    }
    _client!.setSource(name);
    _setStage(AuthStage.authenticated);
    if (_hasSavedLogin) await _prefs.setSourceName(name);
  }

  Future<void> signOut({bool forget = false}) async {
    final clear = forget || !_hasSavedLogin;
    _setStage(AuthStage.busy);
    _detachClient();
    if (clear) {
      _hasSavedLogin = false;
      await _store.clear();
      await _prefs.setSourceName(null);
      await _finishForget();
      return;
    } else {
      // Lock must survive process death even if the user enabled automatic sign-in.
      await _store.setAutomaticSignIn(false);
      await _store.clearJwt();
    }
    _setStage(AuthStage.locked);
  }

  Future<void> _finishForget() async {
    try {
      await _onForget?.call();
      _setStage(AuthStage.needsSetup);
    } catch (_) {
      _fail('You’re signed out. Restart the app to retry transfer cleanup.',
          AuthStage.needsSetup);
    }
  }

  void _detachClient() {
    _temporaryHealth = null;
    _client?.onTokenChanged = null;
    _client?.onSessionExpired = null;
    _client = null;
    _user = null;
    _availableSources = const [];
  }

  /// On-demand session freshness check: renews the cached JWT if the server
  /// asked us to or it is nearing expiry. Call on screen resume and when a
  /// transfer is enqueued. A hard failure re-runs the direct login via
  /// [onSessionExpired] (no relock, no loop).
  Future<void> ensureFreshSession() async {
    final client = _client;
    if (client == null) return;
    try {
      await client.ensureFreshSession();
    } on SessionExpiredException {
      // onSessionExpired already re-ran the direct login.
    } catch (_) {
      // Transient network errors keep the current session; the 401 path will
      // handle a genuinely dead token on the next authenticated request.
    }
  }

  Future<void> _startSession(FileBrowserClient client, FbUser user,
      {bool fromCache = false}) async {
    // Source discovery can reject an otherwise unexpired token. Only retry
    // a cached token, never a fresh login that the server already rejected.
    var expired = false;
    client.onSessionExpired = () => expired = true;
    if (_hasSavedLogin) client.onTokenChanged = _store.saveJwt;
    Map<String, FbSource>? sources;
    try {
      sources = await client.listSources();
    } catch (_) {
      if (expired) {
        await _store.clearJwt();
        if (!fromCache) throw const SessionExpiredException();
        await _restore();
        return;
      }
      // Some accounts can browse their source without listing all sources.
    }
    client.onSessionExpired = _handleSessionExpired;
    _client = client;
    _user = user;
    _availableSources = List.unmodifiable(sources?.keys ?? const <String>[]);
    final saved = _hasSavedLogin ? _prefs.sourceName : null;
    if (saved != null && (sources == null || sources.containsKey(saved))) {
      client.setSource(saved);
      _setStage(AuthStage.authenticated);
      return;
    }
    if (sources == null || sources.isEmpty) {
      _setStage(AuthStage.authenticated);
      return;
    }
    if (sources.length == 1) {
      await selectSource(sources.keys.first);
      return;
    }
    _setStage(AuthStage.needsSource);
  }

  Future<void> _handleSessionExpired() async {
    if (!_hasSavedLogin) {
      await signOut(forget: true);
      return;
    }
    _detachClient();
    _setStage(AuthStage.busy);
    try {
      await _store.clearJwt();
      await _restore();
    } catch (_) {
      _fail('Your session expired. Unlock to try again.', AuthStage.locked);
    }
  }

  void _setStage(AuthStage s) {
    _stage = s;
    _error = null;
    notifyListeners();
  }

  void _fail(String message, AuthStage fallback) {
    _error = message;
    _detachClient();
    _stage = fallback;
    notifyListeners();
  }

  String _friendly(Object e) {
    final s = e.toString();
    return s.length > 160 ? '${s.substring(0, 160)}…' : s;
  }
}
