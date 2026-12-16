import 'dart:async';
import 'dart:convert';

import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/api/health.dart';
import 'package:filebrowser_mobile/src/api/models.dart';
import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/auth/secure_store.dart';
import 'package:filebrowser_mobile/src/app.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/ui/item_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n.dart';
import 'support/mock_adapter.dart';

class _ShareDownloads extends TransferService {
  _ShareDownloads(this.auth);

  final AuthController auth;
  final drives = <String?>[];

  @override
  Future<String> downloadToCache({
    required Uri downloadUrl,
    required String token,
    required String filename,
  }) async {
    drives.add(downloadUrl.queryParameters['source']);
    if (drives.length == 2) throw StateError('Stop before system sharing');
    await auth.selectSource('photos');
    return '/cache/$filename';
  }
}

class _DeviceAuth extends LocalAuthentication {
  bool supported = true;
  bool unlocked = false;
  int prompts = 0;

  @override
  Future<bool> isDeviceSupported() async => supported;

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

  test('health connection follows a saved account across drives and lock',
      () async {
    final auth = launch();
    await signIn(auth);
    await auth.selectSource('books');
    await auth.setHealthConnection(
        HealthConnection('https://health.example.org', 'r' * 40));
    await auth.selectSource('photos');
    expect((await auth.healthConnection())?.token, 'r' * 40);
    expect(await vault.readHealth('https://other.example.org', 'Sam'), isNull);
    expect(await vault.readHealth('https://demo.example.com', 'Other'), isNull);
    await auth.signOut();
    expect(await auth.healthConnection(), isNull);
    device.unlocked = true;
    expect(await auth.unlockWithBiometrics(), isTrue);
    expect(
        (await auth.healthConnection())?.baseUrl, 'https://health.example.org');
    await auth.signOut(forget: true);
    expect(await vault.readHealth('https://demo.example.com', 'Sam'), isNull);
  });

  test('temporary health connection stays in memory until sign-out', () async {
    final auth = launch();
    await signIn(auth, remember: false);
    await auth.selectSource('books');
    await auth.setHealthConnection(
        HealthConnection('https://health.example.org', 'r' * 40));
    expect((await auth.healthConnection())?.token, 'r' * 40);
    expect(await vault.readHealth('https://demo.example.com', 'Sam'), isNull);
    await auth.signOut();
    await signIn(auth, remember: false);
    await auth.selectSource('books');
    expect(await auth.healthConnection(), isNull);
  });

  test('remembered login restores token and source without a prompt', () async {
    final first = launch();
    await signIn(first);
    expect(first.stage, AuthStage.needsSource);
    await first.selectSource('books');
    final next = launch();
    await next.bootstrap();
    expect(next.stage, AuthStage.authenticated);
    expect(next.client!.source, 'books');
    expect(next.availableSources, ['photos', 'books']);
    expect(next.user!.username, 'Sam');
    expect(logins, 1);
    expect(device.prompts, 0);
  });

  test('switching drives keeps pending transfers on their original drive',
      () async {
    final auth = launch();
    await signIn(auth);
    await auth.selectSource('books');
    final original = auth.client!;
    await auth.selectSource('photos');
    await original.pauseUpload('/same.mp4');
    expect(adapter.requests.last.uri.queryParameters['source'], 'books');
    expect(auth.client!.uploadUri('/same.mp4').queryParameters['source'],
        'photos');
    expect(auth.client!.token, original.token);
    expect(auth.availableSources, ['photos', 'books']);
    expect(logins, 1);

    original.onSessionExpired?.call();
    original.onTokenChanged?.call(_token(900));
    await pumpEventQueue();
    expect(await vault.readJwt(), auth.client!.token);
    final next = launch();
    await next.bootstrap();
    expect(next.client!.source, 'photos');
    expect(logins, 1);
  });

  testWidgets('sending copies keeps all files on the original drive',
      (tester) async {
    final auth = launch();
    await tester.runAsync(() => signIn(auth, remember: false));
    await auth.selectSource('books');
    final downloads = _ShareDownloads(auth);
    addTearDown(downloads.dispose);
    final actions = ItemActions(auth: auth, transfers: downloads, prefs: prefs);
    await tester.pumpWidget(l10nWrap(const Scaffold()));
    await actions.shareNative(tester.element(find.byType(Scaffold)), [
      for (final name in ['a', 'b'])
        FbResource(path: '/$name', name: name, isDir: false, size: 1),
    ]);
    expect(auth.client!.source, 'photos');
    expect(downloads.drives, ['books', 'books']);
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
    await auth.selectSource('photos');
    expect(auth.client!.source, 'photos');
    await auth.selectSource('unknown');
    expect(auth.client!.source, 'photos');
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

  test('cleanup failure cannot strand an account after sign-out', () async {
    await prefs.setTransferOwner('previous');
    final auth = AuthController(
      prefs: prefs,
      store: vault,
      onForget: () async => throw StateError('Storage unavailable'),
      clientFactory: (url) => FileBrowserClient(baseUrl: url, adapter: adapter),
    );
    await auth.bootstrap();
    expect(auth.stage, AuthStage.needsSetup);
    await signIn(auth);
    await auth.signOut(forget: true);
    expect(auth.stage, AuthStage.needsSetup);
    expect(auth.client, isNull);
    expect(await vault.read(), isNull);
    expect(auth.error, isNotNull);
  });

  testWidgets('signing out dismisses private routes', (tester) async {
    final auth = launch();
    await tester.runAsync(() => signIn(auth, remember: false));
    await auth.selectSource('books');
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: prefs),
        Provider<TransferService>(
            create: (_) => TransferService(), dispose: (_, s) => s.dispose()),
        ChangeNotifierProvider.value(value: auth),
      ],
      child: const SessionApp(),
    ));
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(navigator.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Private file')))));
    await tester.pumpAndSettle();
    expect(find.text('Private file'), findsOneWidget);
    await auth.signOut();
    await tester.pumpAndSettle();
    expect(find.text('Private file'), findsNothing);
    expect(find.text('Continue'), findsOneWidget);
  });

  test('an unavailable device lock cannot unlock a saved account', () async {
    final auth = launch();
    await signIn(auth);
    await auth.signOut();
    device.supported = false;
    expect(await auth.unlockWithBiometrics(staySignedIn: true), isFalse);
    expect(auth.stage, AuthStage.locked);
    expect(auth.client, isNull);
    expect(await vault.automaticSignIn, isFalse);
    expect(logins, 1);
  });

  test('a rejected setup session leaves no saved credentials', () async {
    adapter = MockAdapter((request) => request.uri.path.endsWith('/auth/login')
        ? MockAdapter.text(_token(3600))
        : MockAdapter.text('Unauthorized', status: 401));
    final auth = launch();
    await signIn(auth);
    expect(auth.stage, AuthStage.needsSetup);
    expect(await vault.read(), isNull);
    expect(await vault.readJwt(), isNull);
    expect(await vault.automaticSignIn, isFalse);
    expect(auth.hasSavedLogin, isFalse);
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
    expect(auth.availableSources, isEmpty);
    expect(purges, 1);
    expect(await vault.read(), isNull);
    expect(await vault.readJwt(), isNull);
    expect(prefs.sourceName, isNull);
    final next = launch();
    await next.bootstrap();
    expect(next.stage, AuthStage.needsSetup);
  });
}
