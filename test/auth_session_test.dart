import 'dart:async';
import 'dart:convert';

import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/api/health.dart';
import 'package:filebrowser_mobile/src/api/models.dart';
import 'package:filebrowser_mobile/src/api/opencloud_client.dart';
import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/auth/secure_store.dart';
import 'package:filebrowser_mobile/src/app.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/ui/item_actions.dart';
import 'package:filebrowser_mobile/src/ui/login_screen.dart';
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
    required FileBrowserClient client,
    required Uri downloadUrl,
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

class _OpenCloudResponses {
  bool rejectLogin = false;
  int freshnessChecks = 0;
  final logins = <({String username, String appToken})>[];
  final spaces = {
    'space-a': FbSource(name: 'Personal'),
    'space-b': FbSource(name: 'Project files'),
  };
}

class _OpenCloudSession extends OpenCloudClient {
  _OpenCloudSession(this.responses, {required super.baseUrl, this.source});

  final _OpenCloudResponses responses;
  @override
  final String? source;
  String? _appToken;
  Map<String, FbSource> _spaces = {};

  @override
  String? get token => _appToken;

  @override
  Future<FbUser> login(String username, String password,
      {String otp = ''}) async {
    responses.logins.add((username: username, appToken: password));
    if (responses.rejectLogin) throw StateError('Rejected token $password');
    _spaces = Map.of(responses.spaces);
    _appToken = password;
    return FbUser(username: username, canCreate: true, canModify: true);
  }

  @override
  Future<Map<String, FbSource>> listSources() async =>
      _spaces = Map.of(responses.spaces);

  @override
  OpenCloudClient forSource(String id) {
    if (!_spaces.containsKey(id)) throw ArgumentError.value(id);
    return _OpenCloudSession(responses, baseUrl: baseUrl, source: id)
      .._spaces = _spaces
      .._appToken = _appToken;
  }

  @override
  Future<void> ensureFreshSession({Duration margin = Duration.zero}) async {
    responses.freshnessChecks++;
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
  late _OpenCloudResponses openCloud;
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
    openCloud = _OpenCloudResponses();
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
        openCloudClientFactory: (url) =>
            _OpenCloudSession(openCloud, baseUrl: url),
      );

  Future<void> signIn(AuthController auth, {bool remember = true}) =>
      auth.beginSetup(
        baseUrl: 'https://demo.example.com/',
        username: 'Sam',
        password: 'sample',
        rememberMe: remember,
      );

  Future<void> signInToOpenCloud(AuthController auth, {bool remember = true}) =>
      auth.beginSetup(
        baseUrl: 'https://cloud.example.com',
        username: 'Sam',
        password: 'sample-app-token',
        serverType: ServerType.openCloud,
        rememberMe: remember,
      );

  Future<bool> addCloud(AuthController auth,
          {bool remember = true, String? space = 'space-b'}) =>
      auth.addDrive(
          baseUrl: 'https://cloud.example.com',
          username: 'Sam',
          password: 'sample-app-token',
          serverType: ServerType.openCloud,
          rememberMe: remember,
          chooseSource: (spaces) async => space);

  test('forget removes credentials even if transfer cleanup needs a retry',
      () async {
    final auth = AuthController(
      prefs: prefs,
      store: vault,
      localAuth: device,
      onForget: () async => throw StateError('Storage unavailable'),
      clientFactory: (url) => FileBrowserClient(baseUrl: url, adapter: adapter),
      openCloudClientFactory: (url) =>
          _OpenCloudSession(openCloud, baseUrl: url),
    );
    await signIn(auth);
    await auth.selectSource('books');
    await addCloud(auth);
    await auth.signOut(forget: true);
    expect(auth.client, isNull);
    expect((await vault.readAccounts()).single.serverType, ServerType.quantum);
    final next = launch();
    await next.bootstrap();
    expect(purges, 1);
    expect(next.client!.source, 'books');
    expect(next.otherAccounts, isEmpty);
    expect(openCloud.logins, hasLength(1));
  });

  test('retry discovery when picking a cached Quantum drive', () async {
    final auth = launch();
    await signIn(auth);
    await auth.selectSource('books');
    var offline = true;
    adapter = MockAdapter((request) {
      if (offline) return MockAdapter.text('Unavailable', status: 503);
      return MockAdapter.json({'books': {}, 'photos': {}});
    });
    final next = launch();
    await next.bootstrap();
    expect(next.client!.source, 'books');
    expect(next.drivesFor(next.currentAccount!).keys, contains('photos'));
    await expectLater(
        next.selectSource('photos'), throwsA(DriveChangeError.unavailable));
    expect(next.client!.source, 'books');
    offline = false;
    await next.selectSource('photos');
    expect(next.client!.source, 'photos');
  });

  test('active transfers block switching without replacing the current login',
      () async {
    final auth = AuthController(
      prefs: prefs,
      store: vault,
      onSwitch: () async => false,
      clientFactory: (url) => FileBrowserClient(baseUrl: url, adapter: adapter),
      openCloudClientFactory: (url) =>
          _OpenCloudSession(openCloud, baseUrl: url),
    );
    await signIn(auth);
    await auth.selectSource('books');
    final before = auth.client;
    await expectLater(addCloud(auth), throwsA(DriveChangeError.transfers));
    expect(auth.client, same(before));
    expect((await vault.readAccounts()).single.serverType, ServerType.quantum);
    expect(prefs.sourceName, 'books');
  });

  test('build 19 login and Health settings survive adding OpenCloud', () async {
    FlutterSecureStorage.setMockInitialValues({
      'fb_credentials': jsonEncode({
        'baseUrl': 'https://demo.example.com',
        'username': 'Sam',
        'password': 'sample',
        'serverType': 'quantum'
      }),
      'fb_jwt': _token(3600),
      'fb_auto_sign_in': 'true',
      'nas_health': jsonEncode({
        'server': 'https://demo.example.com',
        'user': 'Sam',
        'url': 'https://health.example.com',
        'token': 'r' * 40
      }),
    });
    await prefs.setSourceName('books');
    final auth = launch();
    await auth.bootstrap();
    expect(auth.client!.source, 'books');
    expect(logins, 0);
    await addCloud(auth);
    expect(await auth.healthConnection(), isNull);
    await auth.setHealthConnection(
        HealthConnection('https://second.example.com', 's' * 40));
    final next = launch();
    await next.bootstrap();
    expect((await next.healthConnection())!.token, 's' * 40);
    await next.switchAccount(next.otherAccounts.single);
    expect(next.client!.source, 'books');
    expect((await next.healthConnection())!.token, 'r' * 40);
  });

  test('adding a drive preserves both accounts and their last selections',
      () async {
    final auth = launch();
    await signIn(auth);
    await auth.selectSource('books');
    await auth.setHealthConnection(
        HealthConnection('https://health.example.org', 'r' * 40));
    expect(await addCloud(auth), isTrue);
    expect(auth.serverType, ServerType.openCloud);
    expect(auth.client!.source, 'space-b');
    expect(auth.otherAccounts.single.serverType, ServerType.quantum);
    expect(await auth.healthConnection(), isNull);
    expect(await vault.readJwt(), isNull);
    await auth.selectSource('space-a');

    final next = launch();
    await next.bootstrap();
    expect(next.client!.source, 'space-a');
    expect(await next.switchAccount(next.otherAccounts.single), isTrue);
    expect(next.serverType, ServerType.quantum);
    expect(next.client!.source, 'books');
    expect((await next.healthConnection())?.token, 'r' * 40);
    expect(next.otherAccounts.single.serverType, ServerType.openCloud);

    final again = launch();
    await again.bootstrap();
    expect(again.client!.source, 'books');
    expect(await again.switchAccount(again.otherAccounts.single), isTrue);
    expect(again.client!.source, 'space-a');
    await again.signOut(forget: true);
    expect(again.serverType, ServerType.quantum);
    expect(again.client!.source, 'books');
    expect(again.otherAccounts, isEmpty);
    expect((await vault.readAccounts()).single.serverType, ServerType.quantum);
  });

  test('canceled and rejected additions leave Quantum signed in', () async {
    final auth = launch();
    await signIn(auth);
    await auth.selectSource('photos');
    final first = auth.client;
    expect(await addCloud(auth, space: null), isFalse);
    openCloud.rejectLogin = true;
    await expectLater(addCloud(auth), throwsA(isA<DriveChangeError>()));
    expect(auth.client, same(first));
    expect(auth.stage, AuthStage.authenticated);
    expect(auth.otherAccounts, isEmpty);
    expect((await vault.read())?.serverType, ServerType.quantum);
    expect(await vault.readJwt(), first!.token);
    expect(prefs.sourceName, 'photos');
  });

  test('temporary additions never replace the saved login', () async {
    final auth = launch();
    await signIn(auth);
    await auth.selectSource('books');
    expect(await addCloud(auth, remember: false), isTrue);
    expect(auth.hasSavedLogin, isFalse);
    expect((await vault.readAccounts()).single.serverType, ServerType.quantum);
    expect(prefs.sourceName, 'books');
    final next = launch();
    await next.bootstrap();
    expect(next.client!.source, 'books');
    expect(next.otherAccounts, isEmpty);
    await auth.signOut();
    expect(auth.client!.source, 'books');
    expect(auth.hasSavedLogin, isTrue);
  });

  test('a locked account cannot switch to another saved login before unlock',
      () async {
    final auth = launch();
    await signIn(auth);
    await auth.selectSource('books');
    await addCloud(auth);
    final previous = auth.otherAccounts.single;
    await auth.signOut();
    expect(auth.otherAccounts, isEmpty);
    expect(await auth.switchAccount(previous), isFalse);
    expect(auth.stage, AuthStage.locked);
    device.unlocked = true;
    expect(await auth.unlockWithBiometrics(), isTrue);
    expect(await auth.switchAccount(previous), isTrue);
    expect(await vault.automaticSignIn, isFalse);
    expect(auth.client!.source, 'books');
  });

  test('a late addition cannot restore a forgotten account', () async {
    final auth = launch();
    await signIn(auth);
    await auth.selectSource('books');
    final started = Completer<void>();
    final chosen = Completer<String?>();
    final adding = auth.addDrive(
        baseUrl: 'https://cloud.example.com',
        username: 'Sam',
        password: 'sample-app-token',
        serverType: ServerType.openCloud,
        rememberMe: true,
        chooseSource: (spaces) {
          started.complete();
          return chosen.future;
        });
    await started.future;
    await auth.signOut(forget: true);
    chosen.complete('space-a');
    expect(await adding, isFalse);
    expect(auth.stage, AuthStage.needsSetup);
    expect(await vault.hasCredentials, isFalse);
  });

  test('remembered OpenCloud sign-in revalidates spaces and restores by ID',
      () async {
    final auth = launch();
    await signInToOpenCloud(auth);
    expect(auth.stage, AuthStage.needsSource);
    await auth.selectSource('space-b');
    expect(auth.client!.onTokenChanged, isNull);
    expect(await vault.readJwt(), isNull);
    expect(prefs.sourceName, 'space-b');
    expect((await vault.read())?.serverType, ServerType.openCloud);
    expect(await vault.automaticSignIn, isTrue);

    openCloud.spaces['space-b'] = FbSource(name: 'Renamed space');
    final oldQuantumJwt = _token(3600);
    await vault.saveJwt(oldQuantumJwt);
    final restored = launch();
    await restored.bootstrap();
    expect(restored.stage, AuthStage.authenticated);
    expect(restored.client!.source, 'space-b');
    expect(restored.sourceLabel('space-b'), 'Renamed space');
    expect(openCloud.logins, hasLength(2));
    expect(
        openCloud.logins.last, (username: 'Sam', appToken: 'sample-app-token'));
    expect(adapter.requests, isEmpty);
    expect(await vault.readJwt(), oldQuantumJwt);
  });

  testWidgets('space picker shows names and selects the matching ID',
      (tester) async {
    final auth = launch();
    await tester.runAsync(() => signInToOpenCloud(auth, remember: false));
    await tester.pumpWidget(l10nWrap(ChangeNotifierProvider.value(
      value: auth,
      child: const SourceSelectScreen(),
    )));
    await tester.pumpAndSettle();
    expect(find.text('space-b'), findsNothing);
    await tester.tap(find.text('Project files'));
    await tester.pumpAndSettle();
    expect(auth.stage, AuthStage.authenticated);
    expect(auth.client!.source, 'space-b');
  });

  test('switching spaces keeps the previous client on its original space',
      () async {
    final auth = launch();
    await signInToOpenCloud(auth, remember: false);
    await auth.selectSource('space-a');
    final original = auth.client!;
    final onExpired = original.onSessionExpired;
    void onTokenChanged(String token) {}
    original.onTokenChanged = onTokenChanged;
    await auth.selectSource('space-b');
    await auth.refreshSources();
    expect(auth.client!.source, 'space-b');
    expect(auth.client!.onSessionExpired, same(onExpired));
    expect(auth.client!.onTokenChanged, same(onTokenChanged));
    expect(original.source, 'space-a');
    expect(original.onSessionExpired, isNull);
    expect(original.onTokenChanged, isNull);
    expect(auth.availableSources, ['space-a', 'space-b']);
    expect(openCloud.logins, hasLength(1));
    expect(adapter.requests, isEmpty);
  });

  test('refresh returns to the Space picker if the active Space disappears',
      () async {
    final auth = launch();
    await signInToOpenCloud(auth, remember: false);
    await auth.selectSource('space-a');
    openCloud.spaces.remove('space-a');
    await auth.refreshSources();
    expect(auth.stage, AuthStage.needsSource);
    expect(auth.availableSources, ['space-b']);
    await auth.selectSource('space-a');
    expect(auth.stage, AuthStage.needsSource);
    await auth.selectSource('space-b');
    expect(auth.client!.source, 'space-b');
  });

  for (final remember in [true, false]) {
    test(
        'losing access to every Space clears the active session, remember=$remember',
        () async {
      final auth = launch();
      await signInToOpenCloud(auth, remember: remember);
      await auth.selectSource('space-a');
      openCloud.spaces.clear();
      await auth.refreshSources();
      expect(auth.stage, remember ? AuthStage.locked : AuthStage.needsSetup);
      expect(auth.availableSources, isEmpty);
      expect(auth.client, isNull);
      expect(auth.error, contains('Spaces'));
      expect(purges, 1);
      expect(await vault.automaticSignIn, isFalse);
    });
  }

  test('malformed discovery preserves the active Space and transfers',
      () async {
    List<Object?> entries = [
      {'id': 'one', 'name': 'Personal'}
    ];
    final graph = MockAdapter((_) => MockAdapter.json({'value': entries}));
    final auth = AuthController(
        prefs: prefs,
        store: vault,
        onForget: () async {
          purges++;
        },
        openCloudClientFactory: (url) =>
            OpenCloudClient(baseUrl: url, adapter: graph));
    await signInToOpenCloud(auth);
    final original = auth.client;
    expect(auth.stage, AuthStage.authenticated);
    for (final invalid in [
      null,
      {},
      {'deleted': false},
      {
        'root': {'deleted': false}
      },
      {'id': '../invalid', 'name': 'Invalid'}
    ]) {
      entries = [invalid];
      await expectLater(auth.refreshSources(), throwsFormatException);
      expect(auth.client, same(original));
      expect(auth.client!.isAuthenticated, isTrue);
      expect(auth.stage, AuthStage.authenticated);
      expect(auth.availableSources, ['one']);
      expect(auth.client!.sourceName, 'Personal');
      expect(purges, 0);
    }
    entries = [
      {'deleted': {}}
    ];
    await auth.refreshSources();
    expect(auth.stage, AuthStage.locked);
    expect(purges, 1);
  });

  test('repeated OpenCloud expiry callbacks end the temporary session once',
      () async {
    final auth = launch();
    await signInToOpenCloud(auth, remember: false);
    await auth.selectSource('space-a');
    await auth.ensureFreshSession();
    expect(openCloud.freshnessChecks, 0);
    final expire = auth.client!.onSessionExpired!;
    expire();
    expire();
    await pumpEventQueue();
    expect(auth.stage, AuthStage.needsSetup);
    expect(auth.client, isNull);
    expect(openCloud.logins, hasLength(1));
    expect(purges, 1);
    expect(await vault.read(), isNull);
    expect(await vault.readJwt(), isNull);
    expect(prefs.sourceName, isNull);
    expect(adapter.requests, isEmpty);
  });

  test('a rejected OpenCloud restore allows sign-in with a different account',
      () async {
    await signInToOpenCloud(launch());
    openCloud.rejectLogin = true;
    final auth = launch();
    await auth.bootstrap();
    expect(auth.stage, AuthStage.locked);
    expect(auth.client, isNull);
    expect(auth.error, isNot(contains('sample-app-token')));
    expect(openCloud.logins, hasLength(2));
    await auth.signOut(forget: true);
    expect(await vault.read(), isNull);
    openCloud.rejectLogin = false;
    await signIn(auth, remember: false);
    expect(auth.stage, AuthStage.needsSource);
    expect(logins, 1);
  });

  test('OpenCloud discovery with no spaces rejects a new or restored session',
      () async {
    await signInToOpenCloud(launch());
    openCloud.spaces.clear();
    final auth = launch();
    await auth.bootstrap();
    expect(auth.stage, AuthStage.locked);
    expect(auth.client, isNull);
    expect(auth.availableSources, isEmpty);
    await auth.signOut(forget: true);
    await signInToOpenCloud(auth);
    expect(auth.stage, AuthStage.needsSetup);
    expect(auth.client, isNull);
    expect(await vault.read(), isNull);
    expect(await vault.automaticSignIn, isFalse);
    expect(openCloud.logins, hasLength(3));
  });

  test('OpenCloud lock requires unlock and respects Stay signed in', () async {
    final auth = launch();
    await signInToOpenCloud(auth);
    await auth.selectSource('space-a');
    await auth.signOut();
    expect(purges, 1);
    final locked = launch();
    await locked.bootstrap();
    expect(locked.stage, AuthStage.locked);
    expect(openCloud.logins, hasLength(1));

    device.unlocked = true;
    expect(await locked.unlockWithBiometrics(staySignedIn: true), isTrue);
    expect(locked.client!.source, 'space-a');
    expect(await vault.automaticSignIn, isTrue);
    expect(await vault.readJwt(), isNull);
    final next = launch();
    await next.bootstrap();
    expect(next.stage, AuthStage.authenticated);
    expect(openCloud.logins, hasLength(3));
  });

  test('OpenCloud expiry locks a remembered session until explicit unlock',
      () async {
    final auth = launch();
    await signInToOpenCloud(auth);
    await auth.selectSource('space-a');
    final expire = auth.client!.onSessionExpired!;
    expire();
    expire();
    await pumpEventQueue();
    expect(auth.stage, AuthStage.locked);
    expect(auth.client, isNull);
    expect(auth.hasSavedLogin, isTrue);
    expect(purges, 1);
    expect(await vault.automaticSignIn, isFalse);
    expect(openCloud.logins, hasLength(1));

    device.unlocked = true;
    expect(await auth.unlockWithBiometrics(), isTrue);
    expire();
    await pumpEventQueue();
    expect(auth.stage, AuthStage.authenticated);
    expect(openCloud.logins, hasLength(2));
  });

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
    FlutterSecureStorage.setMockInitialValues({
      'fb_base_url': 'https://demo.example.com',
      'fb_username': 'Sam',
      'fb_password': 'sample',
      'fb_jwt': _token(3600),
    });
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
    expect(next.sourceLabel('books'), 'books');
    expect(logins, 0);
    expect(openCloud.logins, isEmpty);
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
