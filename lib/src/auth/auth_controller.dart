import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

import '../api/filebrowser_client.dart';
import '../api/health.dart';
import '../api/models.dart';
import '../api/opencloud_client.dart';
import '../data/preferences_store.dart';
import 'secure_store.dart';

enum DriveChangeError implements Exception {
  signIn,
  transfers,
  storage,
  alreadySaved,
  unavailable
}

typedef ChooseSource = Future<String?> Function(Map<String, String> drives);

enum AuthStage {
  /// No stored credentials — show the setup form (server URL + credentials).
  needsSetup,

  /// Credentials exist; waiting for biometric unlock.
  locked,

  /// Logged in, but the server exposes several sources and none is remembered —
  /// the user must pick one before browsing.
  needsSource,

  /// The session can browse the server.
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
    OpenCloudClient Function(String)? openCloudClientFactory,
    LocalAuthentication? localAuth,
    Future<void> Function()? onForget,
    Future<bool> Function()? onSwitch,
    this.onSessionReady,
  })  : _prefs = prefs,
        _store = store ?? SecureStore(),
        _createClient =
            clientFactory ?? ((url) => FileBrowserClient(baseUrl: url)),
        _createOpenCloudClient =
            openCloudClientFactory ?? ((url) => OpenCloudClient(baseUrl: url)),
        _localAuth = localAuth ?? LocalAuthentication(),
        _onSwitch = onSwitch,
        _onForget = onForget;

  final PreferencesStore _prefs;
  final SecureStore _store;
  final FileBrowserClient Function(String) _createClient;
  final OpenCloudClient Function(String) _createOpenCloudClient;

  bool _hasSavedLogin = false;
  bool get hasSavedLogin => _hasSavedLogin;
  final LocalAuthentication _localAuth;

  /// Clear transfers and cached files on sign-out or OpenCloud lock.
  final Future<void> Function()? _onForget;
  final Future<bool> Function()? _onSwitch;
  final Future<void> Function(DriveAccount, FileBrowserClient, bool)?
      onSessionReady;

  AuthStage _stage = AuthStage.busy;
  AuthStage get stage => _stage;

  ServerType _serverType = ServerType.quantum;
  ServerType get serverType => _serverType;

  String? _error;
  String? get error => _error;

  FileBrowserClient? _client;
  FileBrowserClient? get client => _client;

  FbUser? _user;
  FbUser? get user => _user;

  List<DriveLogin> _logins = [];
  bool _changing = false;
  Completer<void>? _saving;

  DriveAccount? get currentAccount => _logins.firstOrNull?.account;
  List<DriveAccount> get otherAccounts =>
      [for (final login in _logins.skip(1)) login.account];

  // Keep the picker in creation order even when the active login changes.
  List<DriveAccount> get connections {
    final ordered = [..._logins]
      ..sort((a, b) => a.position.compareTo(b.position));
    return [for (final login in ordered) login.account];
  }

  DriveLogin _loginFor(DriveAccount account) =>
      _logins.firstWhere((login) => login.account == account);

  Map<String, String> drivesFor(DriveAccount account) =>
      _loginFor(account).drives;
  String connectionName(DriveAccount account) =>
      _loginFor(account).connectionName;
  bool hasNickname(DriveAccount account) => _loginFor(account).nickname != null;

  bool nameInUse(DriveAccount account, String name) => _logins.any((login) =>
      login.account != account &&
      login.connectionName.toLowerCase() == name.trim().toLowerCase());

  Future<void> renameConnection(DriveAccount account, String name) async {
    if (_changing ||
        _stage != AuthStage.authenticated ||
        name.trim().isEmpty ||
        nameInUse(account, name)) {
      throw DriveChangeError.storage;
    }
    final login = _loginFor(account);
    final old = login.nickname;
    login.nickname = name.trim() == '${login.serverType.label} ${login.number}'
        ? null
        : name.trim();
    try {
      if (login.rememberMe) await _store.saveAccounts(_logins);
    } catch (_) {
      login.nickname = old;
      throw DriveChangeError.storage;
    }
    if (_logins.contains(login)) notifyListeners();
  }

  void _identifyConnection(DriveLogin login, DriveLogin? existing) {
    if (existing != null) {
      login.position = existing.position;
      login.number = existing.number;
      login.nickname = existing.nickname;
      login.health = existing.health;
      return;
    }
    for (final other in _logins) {
      if (other.position >= login.position) login.position = other.position + 1;
      if (other.serverType == login.serverType &&
          other.number >= login.number) {
        login.number = other.number + 1;
      }
    }
    while (nameInUse(login.account, login.connectionName)) {
      login.number++;
    }
  }

  Future<HealthConnection?> healthConnection() async =>
      _logins.firstOrNull?.health;

  Future<void> setHealthConnection(HealthConnection? connection) async {
    final login = _logins.firstOrNull;
    if (login == null) return;
    final previous = login.health;
    login.health = connection;
    try {
      if (login.rememberMe) await _store.saveAccounts(_logins);
    } catch (_) {
      login.health = previous;
      rethrow;
    }
  }

  Map<String, FbSource> _sources = const {};

  /// Drives the server lists for this session.
  List<String> get availableSources => List.unmodifiable(_sources.keys);

  static Map<String, String> _labels(Map<String, FbSource> sources) =>
      Map.unmodifiable(sources.map((id, source) => MapEntry(id, source.name)));

  String sourceLabel(String id) =>
      driveLabel(_logins.firstOrNull?.drives ?? const {}, id);

  /// Keep the current browser open until the new login and drive are valid.
  Future<bool> addDrive({
    required String baseUrl,
    required String username,
    required String password,
    required ServerType serverType,
    required bool rememberMe,
    required ChooseSource chooseSource,
    bool Function()? isOpen,
  }) {
    final login = DriveLogin(
      baseUrl: FileBrowserClient.normalizeBase(baseUrl),
      username: username,
      password: password,
      serverType: serverType,
      rememberMe: rememberMe,
    );
    return _connect(login, chooseSource: chooseSource, isOpen: isOpen);
  }

  Future<bool> signInWithBrowser({
    required String baseUrl,
    required bool rememberMe,
    required Future<String?> Function(DriveAccount, Map<String, String>)
        chooseSource,
    bool Function()? isOpen,
  }) async {
    if (_changing ||
        (_stage != AuthStage.needsSetup && _stage != AuthStage.authenticated)) {
      return false;
    }
    final previous = _client;
    final stage = _stage;
    final OpenCloudClient client;
    final FbUser? user;
    _changing = true;
    try {
      client = _createOpenCloudClient(baseUrl);
      user = await client.loginWithBrowser(
          isOpen: () =>
              _stage == stage &&
              _client == previous &&
              (isOpen?.call() ?? true));
    } catch (_) {
      throw DriveChangeError.signIn;
    } finally {
      _changing = false;
    }
    if (user == null ||
        _stage != stage ||
        previous != _client ||
        isOpen?.call() == false) {
      client.invalidate();
      return false;
    }
    final login = DriveLogin(
        baseUrl: client.baseUrl,
        username: user.username,
        serverType: ServerType.openCloud,
        rememberMe: rememberMe,
        password: '',
        oidcUserId: client.oidcUserId,
        refreshToken: client.refreshToken);
    var accepted = false;
    try {
      accepted = await _connect(login,
          prepared: (client: client, user: user),
          isOpen: isOpen,
          chooseSource: (drives) => chooseSource(login.account, drives));
      return accepted;
    } finally {
      if (!accepted) client.invalidate();
    }
  }

  Future<bool> switchAccount(DriveAccount account,
      {String? source, bool Function()? isOpen}) async {
    final saved =
        _logins.skip(1).where((l) => l.account == account).firstOrNull;
    if (saved == null) return false;
    return _connect(
        DriveLogin(
          baseUrl: saved.baseUrl,
          username: saved.username,
          password: saved.password,
          oidcUserId: saved.oidcUserId,
          refreshToken: saved.refreshToken,
          serverType: saved.serverType,
          rememberMe: saved.rememberMe,
          source: source ?? saved.source,
          drives: saved.drives,
        ),
        isOpen: isOpen);
  }

  Future<bool> _connect(DriveLogin login,
      {ChooseSource? chooseSource,
      bool Function()? isOpen,
      ({OpenCloudClient client, FbUser user})? prepared}) async {
    final previous = _client;
    final setup = prepared != null && _stage == AuthStage.needsSetup;
    if (_changing ||
        (!setup && (previous == null || _stage != AuthStage.authenticated))) {
      return false;
    }
    bool current() => _client == previous && (isOpen?.call() ?? true);
    final existing =
        _logins.where((l) => l.account == login.account).firstOrNull;
    if (existing?.oidcUserId != null &&
        login.oidcUserId != null &&
        existing!.oidcUserId != login.oidcUserId) {
      throw DriveChangeError.signIn;
    }
    if (existing != null && existing.rememberMe && !login.rememberMe) {
      throw DriveChangeError.alreadySaved;
    }
    _identifyConnection(login, existing);
    _changing = true;
    var failure = DriveChangeError.signIn;
    try {
      final client =
          prepared?.client ?? _clientFor(login.serverType, login.baseUrl);
      final user = prepared?.user ??
          await _signInSaved(client, login, _logins,
              interactive: true, current: current);
      final sources = await _discoverSources(client);
      if (!current()) return false;
      if (sources != null) {
        login.drives = _labels(sources);
        if (login.source != null && !sources.containsKey(login.source)) {
          throw DriveChangeError.unavailable;
        }
        if (sources.length == 1) {
          login.source = sources.keys.single;
        } else if (sources.isNotEmpty && chooseSource != null) {
          final id = await chooseSource(Map.unmodifiable(login.drives));
          if (id == null || !current()) return false;
          if (!sources.containsKey(id)) throw DriveChangeError.unavailable;
          login.source = id;
        }
      }
      failure = DriveChangeError.storage;
      if (previous is OpenCloudClient && previous.oidcUserId != null) {
        await previous.pauseRefresh();
        if (!current()) return false;
      }
      if (!setup && await _onSwitch?.call() == false) {
        throw DriveChangeError.transfers;
      }
      if (!current()) return false;
      if (client is OpenCloudClient && login.oidcUserId != null) {
        login.refreshToken = client.refreshToken;
      }
      final updated = [
        login,
        ..._logins.where((l) => l.account != login.account)
      ];
      _saving = Completer<void>();
      await _saveSelection(updated);
      _detachClient();
      _logins = updated;
      _hasSavedLogin = login.rememberMe;
      _serverType = login.serverType;
      await _startSession(client, user, sources);
      return true;
    } on DriveChangeError {
      rethrow;
    } catch (_) {
      throw failure;
    } finally {
      if (previous is OpenCloudClient) previous.resumeRefresh();
      _saving?.complete();
      _saving = null;
      _changing = false;
    }
  }

  Future<void> _saveSelection(List<DriveLogin> updated,
      {bool cleanupPending = false}) async {
    final saved = updated.where((l) => l.rememberMe).firstOrNull;
    await _store.clearJwt();
    await _prefs.setNeedsTransferCleanup(
        cleanupPending || (!updated.first.rememberMe && saved != null));
    await _prefs.setSourceName(saved?.source);
    if (saved != null &&
        !_logins.any((l) => l.rememberMe) &&
        !await _store.hasCredentials) {
      await _store.setAutomaticSignIn(true);
    }
    await _store.saveAccounts(updated);
  }

  Future<void> _removeCurrent(
      List<DriveLogin> remaining, bool wasLocked) async {
    try {
      // Remove the old credentials before cleanup. Retry a failed cleanup
      // before giving the next account access to transfers.
      if (wasLocked) await _store.setAutomaticSignIn(false);
      await _saveSelection(remaining, cleanupPending: true);
      await _onForget?.call();
      final login = remaining.first;
      await _prefs.setNeedsTransferCleanup(
          !login.rememberMe && remaining.any((l) => l.rememberMe));
      _hasSavedLogin = login.rememberMe;
      _serverType = login.serverType;
      if (wasLocked) {
        _setStage(AuthStage.locked);
        return;
      }
      final client = _clientFor(login.serverType, login.baseUrl);
      final user = await _signInSaved(client, login, remaining);
      final sources = await _discoverSources(client);
      _logins = remaining;
      await _startSession(client, user, sources);
    } catch (_) {
      _hasSavedLogin = await _store.hasCredentials;
      _fail(_restoreError,
          _hasSavedLogin ? AuthStage.locked : AuthStage.needsSetup);
    }
  }

  Future<void> _clearPendingTransfers() async {
    if (!_prefs.needsTransferCleanup) return;
    await _onForget?.call();
    await _prefs.setNeedsTransferCleanup(false);
  }

  Future<void> bootstrap() async {
    _setStage(AuthStage.busy);
    try {
      await _clearPendingTransfers();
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
      _fail(_restoreError, AuthStage.locked);
    }
  }

  Future<void> beginSetup({
    required String baseUrl,
    required String username,
    required String password,
    ServerType serverType = ServerType.quantum,
    bool rememberMe = false,
  }) async {
    _serverType = serverType;
    _setStage(AuthStage.busy);
    var saving = false;
    try {
      final client = _clientFor(serverType, baseUrl);
      final user = await client.login(username, password);
      final sources = await _discoverSources(client);
      final login = DriveLogin(
          baseUrl: client.baseUrl,
          username: username,
          password: password,
          serverType: serverType,
          rememberMe: rememberMe);
      if (sources != null) login.drives = _labels(sources);
      _logins = [login];
      if (rememberMe) {
        saving = true;
        await _store.clearJwt();
        await _store.saveAccounts(_logins);
        if (serverType == ServerType.quantum) {
          await _store.saveJwt(client.token!, account: login.account);
        }
        await _store.setAutomaticSignIn(true);
      }
      _hasSavedLogin = rememberMe;
      await _startSession(client, user, sources);
    } catch (e) {
      _hasSavedLogin = false;
      if (saving) {
        await _store.clear();
        await _prefs.setSourceName(null);
      }
      _fail(
        serverType == ServerType.openCloud
            ? 'Could not sign in to OpenCloud. Check your server URL, username, '
                'app token, and access to spaces.'
            : 'Could not sign in. ${_friendly(e)}',
        AuthStage.needsSetup,
      );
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
      await _clearPendingTransfers();
      return await _restore(staySignedIn: staySignedIn);
    } catch (e) {
      _fail(
        _serverType == ServerType.openCloud
            ? _restoreError
            : 'Could not unlock your account. ${_friendly(e)}',
        AuthStage.locked,
      );
      return false;
    }
  }

  Future<FbUser> _signInSaved(
      FileBrowserClient client, DriveLogin login, List<DriveLogin> accounts,
      {bool interactive = false, bool Function()? current}) async {
    if (login.oidcUserId == null) {
      return client.login(login.username, login.password);
    }
    final cloud = client as OpenCloudClient;
    final saved = accounts.firstWhere((item) => item.account == login.account);
    Future<void> rotate(String token) async {
      // Closing the picker cancels selection. The saved account still needs
      // its replacement token unless the session has ended.
      if (current != null && !identical(accounts, _logins)) return;
      login.refreshToken = saved.refreshToken = token;
      if (saved.rememberMe) await _store.saveAccounts(accounts);
    }

    final user = await cloud.restoreBrowser(
        login.refreshToken!, login.oidcUserId!,
        interactive: interactive, isOpen: current, onRefresh: rotate);
    if (user.username != login.username) {
      cloud.invalidate();
      throw DriveChangeError.signIn;
    }
    return user;
  }

  /// Only a successful explicit unlock can change the saved unlock preference.
  Future<bool> _restore(
      {bool? staySignedIn, bool useCachedToken = true}) async {
    final logins = await _store.readAccounts();
    final creds = logins.firstOrNull;
    if (creds == null) {
      _hasSavedLogin = false;
      _setStage(AuthStage.needsSetup);
      return false;
    }
    creds.source ??= _prefs.sourceName;
    _serverType = creds.serverType;
    final client = _clientFor(creds.serverType, creds.baseUrl);
    final isQuantum = creds.serverType == ServerType.quantum;
    final cached = isQuantum && useCachedToken
        ? await _store.readJwt(account: creds.account)
        : null;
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
      user = await _signInSaved(client, creds, logins,
          interactive: staySignedIn != null);
    }
    final Map<String, FbSource>? sources;
    try {
      sources = await _discoverSources(client);
    } on SessionExpiredException {
      if (isQuantum) await _store.clearJwt();
      if (fromCache) {
        return _restore(staySignedIn: staySignedIn, useCachedToken: false);
      }
      rethrow;
    }
    if (isQuantum && client.token != cached) {
      await _store.saveJwt(client.token!, account: creds.account);
    }
    if (staySignedIn != null) {
      await _store.setAutomaticSignIn(staySignedIn);
    }
    _hasSavedLogin = true;
    _logins = logins;
    await _startSession(client, user, sources);
    return true;
  }

  /// Retry discovery if the server didn't list all drives at sign-in.
  Future<void> refreshSources() async {
    final client = _client;
    if (client == null) return;
    final sources = await client.listSources();
    if (_client != client) return;
    _sources = Map.unmodifiable(sources);
    if (_logins.isNotEmpty) _logins.first.drives = _labels(sources);
    if (client.isOpenCloud && _sources.isEmpty) {
      await _handleSessionExpired(reason: 'No OpenCloud Spaces are available.');
      return;
    }
    if (client.isOpenCloud && !_sources.containsKey(client.source)) {
      _setStage(AuthStage.needsSource);
      return;
    }
    notifyListeners();
  }

  /// Select a drive without redirecting pending requests and upload retries.
  Future<void> selectSource(String id) async {
    final client = _client;
    if (_saving != null || client == null || client.source == id) return;
    if (!_sources.containsKey(id)) {
      if (client.isOpenCloud || !_logins.first.drives.containsKey(id)) return;
      try {
        await refreshSources();
      } catch (_) {
        throw DriveChangeError.unavailable;
      }
      if (_client != client) return;
      if (!_sources.containsKey(id)) throw DriveChangeError.unavailable;
    }
    _client = _clientForSource(client, id);
    _setStage(AuthStage.authenticated);
    if (_logins.isNotEmpty) _logins.first.source = id;
    if (_hasSavedLogin) {
      final logins = _logins;
      await _prefs.setSourceName(id);
      if (identical(logins, _logins)) await _store.saveAccounts(logins);
    }
  }

  Future<void> signOut({bool forget = false}) async {
    if (_saving != null) await _saving!.future;
    final clear = forget || !_hasSavedLogin;
    final remaining = _logins.skip(1).toList();
    final wasLocked = _stage == AuthStage.locked;
    _detachClient();
    _setStage(AuthStage.busy);
    if (clear) {
      if (wasLocked) {
        try {
          remaining.addAll((await _store.readAccounts()).skip(1));
        } catch (_) {
          _fail(_restoreError, AuthStage.locked);
          return;
        }
      }
      if (remaining.isNotEmpty) {
        await _removeCurrent(remaining, wasLocked);
        return;
      }
      await _prefs.setNeedsTransferCleanup(false);
      _hasSavedLogin = false;
      _serverType = ServerType.quantum;
      await _store.clear();
      await _prefs.setSourceName(null);
      await _finishForget();
      return;
    } else {
      // Lock must survive process death even if the user enabled automatic sign-in.
      await _store.setAutomaticSignIn(false);
      await _store.clearJwt();
      if (_serverType == ServerType.openCloud) {
        try {
          await _onForget?.call();
        } catch (_) {
          _fail('Your account is locked. Restart the app to clear transfers.',
              AuthStage.locked);
          return;
        }
      }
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
    _logins = [];
    final client = _client;
    if (client is OpenCloudClient) client.invalidate();
    _client?.onTokenChanged = null;
    _client?.onSessionExpired = null;
    _client = null;
    _user = null;
    _sources = const {};
  }

  /// Renew the session on resume or before you queue a transfer.
  Future<void> ensureFreshSession() async {
    final client = _client;
    if (client == null ||
        (client is OpenCloudClient && client.oidcUserId == null)) {
      return;
    }
    try {
      await client.ensureFreshSession();
    } on SessionExpiredException {
      // onSessionExpired already re-ran the direct login.
    } catch (_) {
      // Transient network errors keep the current session; the 401 path will
      // handle a genuinely dead token on the next authenticated request.
    }
  }

  FileBrowserClient _clientFor(ServerType type, String baseUrl) =>
      switch (type) {
        ServerType.quantum => _createClient(baseUrl),
        ServerType.openCloud => _createOpenCloudClient(baseUrl),
      };

  Future<Map<String, FbSource>?> _discoverSources(
      FileBrowserClient client) async {
    if (client is OpenCloudClient) {
      final spaces = await client.listSources();
      if (spaces.isEmpty) {
        throw StateError('Your account has no accessible spaces.');
      }
      return spaces;
    }

    var expired = false;
    client.onSessionExpired = () => expired = true;
    try {
      return await client.listSources();
    } catch (_) {
      if (expired) throw const SessionExpiredException();
      // Some Quantum accounts can browse with their saved source.
      return null;
    } finally {
      client.onSessionExpired = null;
    }
  }

  FileBrowserClient _clientForSource(FileBrowserClient client, String id) {
    final selected = switch (client) {
      OpenCloudClient client => client.forSource(id),
      _ when _stage == AuthStage.authenticated => _createClient(client.baseUrl)
        ..adoptToken(client.token!)
        ..setSource(id),
      _ => client..setSource(id),
    };
    if (!identical(client, selected)) {
      final expired = client.onSessionExpired;
      client.onSessionExpired = null;
      selected.onSessionExpired = expired;
      selected.onTokenChanged = client.onTokenChanged;
      client.onTokenChanged = null;
    }
    return selected;
  }

  Future<void> _startSession(FileBrowserClient client, FbUser user,
      Map<String, FbSource>? sources) async {
    final login = _logins.first;
    final saved = login.source;
    String? id;
    if (saved != null && (sources == null || sources.containsKey(saved))) {
      id = saved;
    } else if (sources != null && sources.length == 1) {
      id = sources.keys.single;
    }
    final selected = id == null ? client : _clientForSource(client, id);
    login.source = id;
    if (sources != null) login.drives = _labels(sources);
    if (_hasSavedLogin && id != _prefs.sourceName) {
      await _prefs.setSourceName(id);
    }

    Future<void> onSessionExpired() async {
      if (_client?.onSessionExpired == onSessionExpired) {
        await _handleSessionExpired();
      }
    }

    selected.onSessionExpired = onSessionExpired;
    if (selected is OpenCloudClient && login.oidcUserId != null) {
      selected.onRefresh = (token) async {
        if (!identical(_logins.firstOrNull, login)) return;
        login.refreshToken = token;
        if (login.rememberMe && _saving == null) {
          await _store.saveAccounts(_logins);
        }
      };
    }
    if (_hasSavedLogin && client is! OpenCloudClient) {
      selected.onTokenChanged = (token) async {
        if (_saving == null &&
            identical(_logins.firstOrNull, login) &&
            _hasSavedLogin) {
          await _store.saveJwt(token, account: login.account);
        }
      };
    }
    await onSessionReady?.call(login.account, selected, login.rememberMe);
    _client = selected;
    _user = user;
    _sources = Map.unmodifiable(sources ?? const <String, FbSource>{});
    _setStage(id != null || _sources.isEmpty
        ? AuthStage.authenticated
        : AuthStage.needsSource);
  }

  Future<void> _handleSessionExpired({String? reason}) async {
    final active = _client;
    if (_saving != null) await _saving!.future;
    if (active != _client) return;
    if (!_hasSavedLogin) {
      await signOut(forget: true);
      if (_stage == AuthStage.needsSetup && reason != null && _error == null) {
        _fail(reason, AuthStage.needsSetup);
      }
      return;
    }
    _detachClient();
    _setStage(AuthStage.busy);
    try {
      if (active is OpenCloudClient) {
        await _store.setAutomaticSignIn(false);
        await _onForget?.call();
        _fail(
            reason ??
                'Your OpenCloud session expired. '
                    'Unlock to retry or forget this account.',
            AuthStage.locked);
        return;
      }
      await _store.clearJwt();
      await _restore();
    } catch (_) {
      _fail('Your session expired. Unlock to try again.', AuthStage.locked);
    }
  }

  String get _restoreError => _serverType == ServerType.openCloud
      ? 'Could not restore your OpenCloud sign-in. '
          'Unlock to retry or forget this account.'
      : 'Could not restore your sign-in. Unlock to try again.';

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
