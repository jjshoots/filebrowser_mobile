import 'dart:async';

import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/api/media_transport.dart';
import 'package:filebrowser_mobile/src/api/opencloud_client.dart';
import 'package:filebrowser_mobile/src/api/opencloud_oidc.dart';
import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/auth/secure_store.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/ui/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n.dart';
import 'support/mock_adapter.dart';

const server = 'https://cloud.example';

class _Browser extends OpenCloudOidc {
  bool cancel = false;
  bool revoked = false;
  bool shortRenewal = false;
  int launches = 0;
  int renewals = 0;
  Completer<void>? pending;

  OidcTokens tokens(int version) => OidcTokens(
        accessToken: 'access-$version',
        refreshToken: 'refresh-$version',
        expiresAt: DateTime.now().add(shortRenewal && version == 1
            ? const Duration(seconds: 20)
            : Duration(minutes: 5 * (version + 1))),
      );

  @override
  Future<OidcTokens?> authorize(String baseUrl,
      {bool Function()? isOpen}) async {
    if (isOpen?.call() == false) return null;
    expect(baseUrl, server);
    launches++;
    return cancel ? null : tokens(0);
  }

  @override
  Future<OidcTokens> refresh(String baseUrl, String refreshToken) async {
    expect(baseUrl, server);
    expect(refreshToken, 'refresh-$renewals');
    if (revoked) throw const OidcExpired();
    renewals++;
    await pending?.future;
    return tokens(renewals);
  }
}

void main() {
  late _Browser browser;
  late PreferencesStore prefs;
  late MockAdapter adapter;
  late String id;
  late DateTime now;
  late AuthController auth;
  final store = SecureStore();

  AuthController controller() => AuthController(
        prefs: prefs,
        store: store,
        clientFactory: (url) => FileBrowserClient(
            baseUrl: url,
            adapter: MockAdapter((req) => req.uri.path.endsWith('/auth/login')
                ? MockAdapter.text('jwt')
                : MockAdapter.json({'files': {}}))),
        openCloudClientFactory: (url) => OpenCloudClient(
            baseUrl: url, adapter: adapter, oidc: browser, now: () => now),
      );
  Future<bool> login({bool remember = true}) => auth.signInWithBrowser(
      baseUrl: server,
      rememberMe: remember,
      chooseSource: (account, spaces) async {
        expect(account.username, 'alex');
        expect(spaces.keys, ['a', 'b']);
        return 'b';
      });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    prefs = await PreferencesStore.create();
    browser = _Browser();
    id = 'account';
    now = DateTime.now();
    adapter = MockAdapter((request) {
      expect(request.headers['Authorization'],
          'Bearer access-${browser.renewals}');
      if (request.uri.path == '/graph/v1.0/me') {
        return MockAdapter.json({'id': id, 'onPremisesSamAccountName': 'alex'});
      }
      expect(request.uri.path, '/graph/v1.0/me/drives');
      return MockAdapter.json({
        'value': [
          for (final key in ['a', 'b']) {'id': key, 'name': 'Photos'},
        ]
      });
    });
    auth = controller();
    await auth.bootstrap();
  });

  testWidgets('Add drive returns from the browser to matching Space names',
      (tester) async {
    await tester.runAsync(() => auth.beginSetup(
        baseUrl: 'https://files.example',
        username: 'alex',
        password: 'fixture',
        rememberMe: true));
    final old = auth.currentAccount;
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: auth,
        child: l10nWrap(Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                            builder: (_) => const LoginScreen(adding: true))),
                    child: const Text('Open form')))))));
    Future<void> tap(String text) async {
      final button = find.text(text);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await tap('Open form');
    expect(find.byType(TextFormField), findsOneWidget);
    await tester.enterText(find.byType(TextField), server);
    browser.cancel = true;
    await tap('Sign in with OpenCloud');
    expect(auth.currentAccount, old);
    expect(find.text(server), findsOneWidget);
    browser.cancel = false;
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    await tap('Sign in with OpenCloud');
    expect(find.text('Photos · a'), findsOneWidget);
    await tap('Photos · b');
    expect(auth.client!.source, 'b');
    expect(auth.currentAccount!.username, 'alex');
    expect(auth.otherAccounts.single, old);
    expect(find.text('Open form'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('only saves refresh credentials and restores the selected Space',
      () async {
    expect(await login(), isTrue);
    final saved = (await store.read())!.toJson();
    expect(saved['refreshToken'], 'refresh-0');
    expect(saved.containsKey('password'), isFalse);
    expect(saved.toString(), isNot(contains('access-')));
    auth = controller();
    await auth.bootstrap();
    expect(auth.stage, AuthStage.authenticated);
    expect(auth.client!.source, 'b');
    expect(auth.client!.authHeaders['Authorization'], 'Bearer access-1');
    expect(browser.launches, 1);
    expect((await store.read())!.refreshToken, 'refresh-1');
    await auth.signOut(forget: true);
    expect(await store.hasCredentials, isFalse);
  });

  test('cancel and a closed sheet preserve the active temporary account',
      () async {
    expect(await login(remember: false), isTrue);
    final original = auth.client;
    browser.cancel = true;
    expect(await login(), isFalse);
    browser.cancel = false;
    expect(
        await auth.signInWithBrowser(
            baseUrl: server,
            rememberMe: true,
            isOpen: () => false,
            chooseSource: (_, __) async => 'a'),
        isFalse);
    expect(auth.client, same(original));
    expect(await store.hasCredentials, isFalse);
  });

  test('concurrent requests across Spaces share one rotation', () async {
    await login();
    final previous = auth.client!;
    await auth.selectSource('a');
    now = now.add(const Duration(minutes: 5));
    browser.pending = Completer<void>();
    final reads =
        Future.wait([previous.listSources(), auth.client!.listSources()]);
    await Future<void>.delayed(Duration.zero);
    browser.pending!.complete();
    await reads;
    expect(browser.renewals, 1);
    expect((await store.read())!.refreshToken, 'refresh-1');
    expect(previous.authHeaders, auth.client!.authHeaders);
  });

  Future<bool> addQuantum() => auth.addDrive(
      baseUrl: 'https://files.example',
      username: 'alex',
      password: 'fixture',
      serverType: ServerType.quantum,
      rememberMe: true,
      chooseSource: (_) async => 'files');

  test('dismissed picker keeps a replacement token without switching',
      () async {
    await login();
    final cloud = auth.currentAccount!;
    await addQuantum();
    var open = true;
    browser.pending = Completer<void>();
    final switching = auth.switchAccount(cloud, isOpen: () => open);
    await Future<void>.delayed(Duration.zero);
    expect(browser.renewals, 1);
    open = false;
    browser.pending!.complete();
    expect(await switching, isFalse);
    expect(auth.serverType, ServerType.quantum);
    expect((await store.readAccounts()).last.refreshToken, 'refresh-1');
    expect(await auth.switchAccount(cloud), isTrue);
    expect(browser.launches, 1);
  });

  test('discovery keeps a second rotation after the picker closes', () async {
    await login();
    final cloud = auth.currentAccount!;
    await addQuantum();
    browser.shortRenewal = true;
    var open = true;
    browser.pending = Completer<void>();
    final switching = auth.switchAccount(cloud, isOpen: () => open);
    await Future<void>.delayed(Duration.zero);
    open = false;
    browser.pending!.complete();
    expect(await switching, isFalse);
    expect(auth.serverType, ServerType.quantum);
    expect(browser.renewals, 2);
    expect((await store.readAccounts()).last.refreshToken, 'refresh-2');
    expect(await auth.switchAccount(cloud), isTrue);
    expect(browser.launches, 1);
  });

  test('switch keeps the outgoing account’s in-flight refresh', () async {
    await login();
    final cloud = auth.currentAccount!;
    now = now.add(const Duration(minutes: 5));
    browser.pending = Completer<void>();
    final refreshing = auth.ensureFreshSession();
    final switching = addQuantum();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(browser.renewals, 1);
    browser.pending!.complete();
    await refreshing;
    expect(await switching, isTrue);
    expect((await store.readAccounts()).last.refreshToken, 'refresh-1');
    expect(await auth.switchAccount(cloud), isTrue);
    expect(browser.launches, 1);
  });

  test('idle previews refresh once and stay bound to the original login',
      () async {
    await login();
    final client = auth.client!;
    final url = client.previewUri('/photo.jpg').toString();
    final headers = PreviewCache.headersFor(client);
    now = now.add(const Duration(minutes: 5));
    final resolved = await PreviewCache.resolve(url, headers);
    expect(resolved?['Authorization'], 'Bearer access-1');
    await expectLater(
        PreviewCache.resolve('https://other.example/image', headers),
        throwsA(isA<Exception>()));
    await auth.signOut(forget: true);
    await expectLater(
        PreviewCache.resolve(url, headers), throwsA(isA<Exception>()));
  });

  test('late refresh cannot resurrect a forgotten account', () async {
    await login();
    final client = auth.client!;
    now = now.add(const Duration(minutes: 5));
    browser.pending = Completer<void>();
    final refresh = auth.ensureFreshSession();
    await auth.signOut(forget: true);
    browser.pending!.complete();
    await refresh;
    expect(client.authHeaders, isEmpty);
    expect(await store.hasCredentials, isFalse);
  });

  test('revoked refresh locks the session without opening the browser',
      () async {
    await login();
    browser.revoked = true;
    now = now.add(const Duration(minutes: 5));
    await auth.ensureFreshSession();
    await Future<void>.delayed(Duration.zero);
    expect(auth.stage, AuthStage.locked);
    expect(browser.launches, 1);
    expect(await store.automaticSignIn, isFalse);
  });

  test('rejects a different Graph identity on restore', () async {
    await login();
    id = 'someone-else';
    auth = controller();
    await auth.bootstrap();
    expect(auth.stage, AuthStage.locked);
    expect(auth.client, isNull);
    expect(browser.launches, 1);
  });
}
