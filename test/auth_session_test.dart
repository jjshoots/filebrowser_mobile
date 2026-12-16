import 'dart:convert';

import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/auth/secure_store.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/mock_adapter.dart';

class _DeviceAuth extends LocalAuthentication {
  bool unlocked = false;
  int prompts = 0;

  @override
  Future<bool> isDeviceSupported() async => true;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    Iterable<Object> authMessages = const [],
    AuthenticationOptions options = const AuthenticationOptions(),
  }) async {
    prompts++;
    return unlocked;
  }
}

String _token(int seconds) {
  final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + seconds;
  final payload = base64Url.encode(utf8.encode(jsonEncode({'exp': exp})));
  return 'e30.$payload.sig';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _DeviceAuth device;
  late SecureStore vault;
  late PreferencesStore prefs;
  late MockAdapter adapter;
  late bool rejectLogin;
  late int logins;
  late int purges;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    vault = SecureStore();
    prefs = await PreferencesStore.create();
    device = _DeviceAuth();
    rejectLogin = false;
    logins = 0;
    purges = 0;
    adapter = MockAdapter((request) {
      if (request.uri.path.endsWith('/auth/login')) {
        logins++;
        if (rejectLogin) return MockAdapter.text('Denied', status: 401);
        return MockAdapter.text(_token(3600));
      }
      return MockAdapter.json({'photos': {}, 'books': {}});
    });
  });

  AuthController launch() => AuthController(
        prefs: prefs,
        store: vault,
        localAuth: device,
        onForget: () async {
          purges++;
        },
        clientFactory: (url) =>
            FileBrowserClient(baseUrl: url, adapter: adapter),
      );

  Future<void> signIn(AuthController auth, {bool remember = true}) =>
      auth.beginSetup(
        baseUrl: 'https://demo.example.com/',
        username: 'Sam',
        password: 'sample',
        rememberMe: remember,
      );

  test('remembered login restores token and source without a prompt', () async {
    final first = launch();
    await signIn(first);
    expect(first.stage, AuthStage.needsSource);
    await first.selectSource('books');
    final next = launch();
    await next.bootstrap();
    expect(next.stage, AuthStage.authenticated);
    expect(next.client!.source, 'books');
    expect(next.user!.username, 'Sam');
    expect(logins, 1);
    expect(device.prompts, 0);
  });

  test('remembered login refreshes an expired token on restart', () async {
    await signIn(launch());
    await vault.saveJwt(_token(-10));
    final next = launch();
    await next.bootstrap();
    expect(next.stage, AuthStage.needsSource);
    expect(logins, 2);
    expect(FileBrowserClient.isTokenValid((await vault.readJwt())!), isTrue);
  });

  test('session-only login stores no sign-in data, including on renewal',
      () async {
    final auth = launch();
    await signIn(auth, remember: false);
    await auth.selectSource('books');
    auth.client!.onTokenChanged?.call(_token(500));
    await pumpEventQueue();
    expect(auth.stage, AuthStage.authenticated);
    expect(await vault.read(), isNull);
    expect(await vault.readJwt(), isNull);
    expect(prefs.sourceName, isNull);
    final next = launch();
    await next.bootstrap();
    expect(next.stage, AuthStage.needsSetup);
  });

  test('rejected credentials never reach secure storage', () async {
    rejectLogin = true;
    final auth = launch();
    await signIn(auth);
    expect(auth.stage, AuthStage.needsSetup);
    expect(auth.client, isNull);
    expect(await vault.read(), isNull);
    expect(await vault.readJwt(), isNull);
  });

  test('upgrades stay locked until successful unlock with explicit consent',
      () async {
    await vault.save(
        baseUrl: 'https://demo.example.com',
        username: 'Sam',
        password: 'sample');
    await vault.saveJwt(_token(3600));
    final auth = launch();
    await auth.bootstrap();
    expect(auth.stage, AuthStage.locked);
    expect(adapter.requests, isEmpty);
    expect(await auth.unlockWithBiometrics(staySignedIn: true), isFalse);
    await auth.bootstrap();
    expect(auth.stage, AuthStage.locked);
    device.unlocked = true;
    expect(await auth.unlockWithBiometrics(staySignedIn: true), isTrue);
    final next = launch();
    await next.bootstrap();
    expect(next.stage, AuthStage.needsSource);
    expect(device.prompts, 2);
  });

  test('manual lock persists, including after late renewal from old client',
      () async {
    final auth = launch();
    await signIn(auth);
    final old = auth.client!;
    await auth.signOut();
    old.onTokenChanged?.call(_token(3600));
    await pumpEventQueue();
    final next = launch();
    await next.bootstrap();
    expect(next.stage, AuthStage.locked);
    expect(await vault.readJwt(), isNull);
    device.unlocked = true;
    expect(await next.unlockWithBiometrics(), isTrue);
    final third = launch();
    await third.bootstrap();
    expect(third.stage, AuthStage.locked);
  });

  test('a revoked cached session retries login only once on startup', () async {
    await signIn(launch());
    var attempts = 0;
    adapter = MockAdapter((request) {
      if (request.uri.path.endsWith('/auth/login')) {
        attempts++;
        if (attempts <= 2) return MockAdapter.text(_token(3600));
      }
      return MockAdapter.text('Unauthorized', status: 401);
    });
    final next = launch();
    await next.bootstrap();
    await pumpEventQueue(times: 40);
    expect(attempts, 1);
    expect(next.client, isNull);
    expect(next.stage, AuthStage.locked);
    expect(await vault.readJwt(), isNull);
  });

  test('expired temporary session returns to sign-in without saving details',
      () async {
    final auth = launch();
    await signIn(auth, remember: false);
    auth.client!.onSessionExpired!();
    await pumpEventQueue();
    expect(auth.client, isNull);
    expect(auth.stage, AuthStage.needsSetup);
    expect(logins, 1);
    expect(purges, 1);
  });

  test('sign out forgets saved login, token, source and auto sign-in',
      () async {
    final auth = launch();
    await signIn(auth);
    await auth.selectSource('books');
    await auth.signOut(forget: true);
    expect(purges, 1);
    expect(await vault.read(), isNull);
    expect(await vault.readJwt(), isNull);
    expect(prefs.sourceName, isNull);
    final next = launch();
    await next.bootstrap();
    expect(next.stage, AuthStage.needsSetup);
  });
}
