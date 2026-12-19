import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:filebrowser_mobile/src/api/opencloud_oidc.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/mock_adapter.dart';

const _base = 'https://cloud.example.test:8443';
const _discovery = '$_base/.well-known/openid-configuration';
const _authorization = '$_base/signin/v1/identifier/_/authorize';
const _token = '$_base/konnect/v1/token';
const _redirect = 'net.ametsuyu.files://signin/opencloud';
const _channel = MethodChannel('crossingthestreams.io/flutter_appauth');

const _metadata = <String, Object>{
  'issuer': _base,
  'authorization_endpoint': _authorization,
  'token_endpoint': _token,
  'response_types_supported': ['code id_token', 'code id_token token'],
};

const _browserResult = {
  'authorizationCode': 'test+code&value=',
  'codeVerifier': '123456789abcdefghijklmnopqrstuvwxyzABCDEFGH',
};

void _mockBrowser(Future<Object?> Function(MethodCall) handler) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, handler);
  addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
}

MockAdapter _withTokenResponse(ResponseBody response) => MockAdapter(
      (request) =>
          request.method == 'GET' ? MockAdapter.json(_metadata) : response,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('exchanges an AppAuth code and verifier using hybrid discovery',
      () async {
    final browserCalls = <MethodCall>[];
    _mockBrowser((call) async {
      browserCalls.add(call);
      return _browserResult;
    });
    final adapter = MockAdapter((request) => request.method == 'GET'
        ? MockAdapter.json(_metadata)
        : MockAdapter.json({
            'access_token': 'access-token',
            'refresh_token': 'refresh-token',
            'token_type': 'Bearer',
            'expires_in': 300,
            'id_token': 'unused',
          }));
    final before = DateTime.now().toUtc();

    final tokens =
        (await OpenCloudOidc(adapter: adapter).authorize('$_base/'))!;

    expect(tokens.accessToken, 'access-token');
    expect(tokens.refreshToken, 'refresh-token');
    expect(tokens.expiresAt.isUtc, isTrue);
    const lifetime = Duration(minutes: 5);
    expect(tokens.expiresAt.isBefore(before.add(lifetime)), isFalse);
    expect(tokens.expiresAt.isAfter(DateTime.now().toUtc().add(lifetime)),
        isFalse);
    expect(browserCalls.single.method, 'authorize');
    final args = browserCalls.single.arguments as Map<Object?, Object?>;
    expect(args['clientId'], 'AmetsuyuFilesAndroid');
    expect(args['redirectUrl'], _redirect);
    expect(args['scopes'], ['openid', 'profile', 'email', 'offline_access']);
    expect(args['promptValues'], ['login', 'consent']);
    expect(args['allowInsecureConnections'], isFalse);
    expect(args['discoveryUrl'], isNull);
    expect(args['issuer'], isNull);
    expect(args['serviceConfiguration'],
        containsPair('authorizationEndpoint', _authorization));
    expect(args['serviceConfiguration'], containsPair('tokenEndpoint', _token));
    expect(adapter.requests.map((request) => request.uri.toString()), [
      _discovery,
      _token,
    ]);
    final exchange = adapter.requests.last;
    expect(exchange.method, 'POST');
    expect(exchange.contentType, Headers.formUrlEncodedContentType);
    expect(Uri.splitQueryString(utf8.decode(adapter.bodies.last)), {
      'client_id': 'AmetsuyuFilesAndroid',
      'grant_type': 'authorization_code',
      'redirect_uri': _redirect,
      'code': 'test+code&value=',
      'code_verifier': '123456789abcdefghijklmnopqrstuvwxyzABCDEFGH',
    });
  });

  test('closing Add drive during discovery cancels browser launch', () async {
    var open = true;
    var launches = 0;
    _mockBrowser((_) async {
      launches++;
      return _browserResult;
    });
    final adapter = MockAdapter((_) {
      open = false;
      return MockAdapter.json(_metadata);
    });
    final result = await OpenCloudOidc(adapter: adapter)
        .authorize(_base, isOpen: () => open);
    expect(result, isNull);
    expect(launches, 0);
    expect(adapter.requests, hasLength(1));
  });

  test('rotates the refresh token and keeps it when no replacement arrives',
      () async {
    var grants = 0;
    final adapter = MockAdapter((request) {
      if (request.method == 'GET') return MockAdapter.json(_metadata);
      return MockAdapter.json({
        'access_token': 'access-token',
        'expires_in': 300,
        if (grants++ == 0) 'refresh_token': 'rotated+token&value=',
      });
    });
    final oidc = OpenCloudOidc(adapter: adapter);

    final first = await oidc.refresh(_base, 'previous-token');
    final second = await oidc.refresh(_base, first.refreshToken);

    expect(first.refreshToken, 'rotated+token&value=');
    expect(second.refreshToken, 'rotated+token&value=');
    expect(second.accessToken, 'access-token');
    expect(adapter.requests.map((request) => request.uri.toString()), [
      _discovery,
      _token,
      _discovery,
      _token,
    ]);
    expect(Uri.splitQueryString(utf8.decode(adapter.bodies[1])), {
      'client_id': 'AmetsuyuFilesAndroid',
      'grant_type': 'refresh_token',
      'refresh_token': 'previous-token',
    });
    expect(Uri.splitQueryString(utf8.decode(adapter.bodies[3])), {
      'client_id': 'AmetsuyuFilesAndroid',
      'grant_type': 'refresh_token',
      'refresh_token': 'rotated+token&value=',
    });
  });

  test('reports invalid_grant as expired after one refresh request', () async {
    final adapter = _withTokenResponse(
      MockAdapter.json({'error': 'invalid_grant'}, status: 400),
    );

    await expectLater(
      OpenCloudOidc(adapter: adapter).refresh(_base, 'expired-token'),
      throwsA(isA<OidcExpired>()),
    );
    expect(adapter.requests.map((request) => request.method), ['GET', 'POST']);
  });

  test('returns null when the user closes the browser', () async {
    _mockBrowser((_) async => throw PlatformException(
          code: 'authorize_failed',
          details: {'user_did_cancel': 'true'},
        ));
    final adapter = MockAdapter((_) => MockAdapter.json(_metadata));

    expect(await OpenCloudOidc(adapter: adapter).authorize(_base), isNull);
    expect(adapter.requests.single.method, 'GET');
  });

  test('redacts browser failure details', () async {
    _mockBrowser((_) async => throw PlatformException(
          code: 'authorize_failed',
          message: 'private browser error',
          details: {'user_did_cancel': 'false'},
        ));
    final adapter = MockAdapter((_) => MockAdapter.json(_metadata));

    await expectLater(
      OpenCloudOidc(adapter: adapter).authorize(_base),
      throwsA(isA<Exception>().having(
        (error) => error.toString(),
        'message',
        'Exception: OpenCloud browser sign-in failed.',
      )),
    );
    expect(adapter.requests.single.method, 'GET');
  });

  test('requires a PKCE verifier before exchanging the code', () async {
    _mockBrowser((_) async => {'authorizationCode': 'test-code'});
    final adapter = MockAdapter((_) => MockAdapter.json(_metadata));

    await expectLater(
        OpenCloudOidc(adapter: adapter).authorize(_base), throwsException);
    expect(adapter.requests.single.method, 'GET');
  });

  test('rejects unsafe base URLs before sending a request', () async {
    final adapter = MockAdapter((_) => MockAdapter.json(_metadata));
    final oidc = OpenCloudOidc(adapter: adapter);

    for (final base in [
      'http://cloud.example.test:8443',
      'https://user:password@cloud.example.test:8443',
      'https://@cloud.example.test:8443',
      '$_base?query',
      '$_base#fragment',
      'https://cloud.example.test:999999999999999999999',
    ]) {
      await expectLater(oidc.authorize(base), throwsArgumentError);
    }
    expect(adapter.requests, isEmpty);
  });

  test('rejects untrusted discovery before opening the browser', () async {
    var openedBrowser = false;
    _mockBrowser((_) async {
      openedBrowser = true;
      return _browserResult;
    });

    for (final override in [
      {'issuer': '$_base/other-issuer'},
      {'authorization_endpoint': 'https://other.example.test/authorize'},
      {'token_endpoint': 'https://cloud.example.test/token'},
      {'token_endpoint': 'http://cloud.example.test:8443/token'},
      {'token_endpoint': 'https://user:password@cloud.example.test:8443/token'},
      {'token_endpoint': '$_token#fragment'},
    ]) {
      final adapter =
          MockAdapter((_) => MockAdapter.json({..._metadata, ...override}));

      await expectLater(
          OpenCloudOidc(adapter: adapter).authorize(_base), throwsException);
      expect(adapter.requests.single.method, 'GET');
    }
    expect(openedBrowser, isFalse);
  });

  for (final redirectedMethod in ['GET', 'POST']) {
    test('rejects redirects on $redirectedMethod requests', () async {
      final adapter =
          MockAdapter((request) => request.method == redirectedMethod
              ? MockAdapter.text('', status: 307, headers: {
                  'location': ['https://other.example.test/redirect'],
                })
              : MockAdapter.json(_metadata));

      await expectLater(
        OpenCloudOidc(adapter: adapter).refresh(_base, 'previous-token'),
        throwsException,
      );
      expect(adapter.requests.map((request) => request.method),
          redirectedMethod == 'GET' ? ['GET'] : ['GET', 'POST']);
      expect(adapter.requests.every((request) => !request.followRedirects),
          isTrue);
    });
  }

  test('redacts failed refresh responses and leaves the grant usable',
      () async {
    final adapter = _withTokenResponse(MockAdapter.json({
      'error': 'invalid_grant',
      'error_description': 'private server error: previous-token',
    }, status: 503));

    await expectLater(
      OpenCloudOidc(adapter: adapter).refresh(_base, 'previous-token'),
      throwsA(isA<Exception>().having(
        (error) => error.toString(),
        'message',
        'Exception: OpenCloud token request failed.',
      )),
    );
    expect(adapter.requests.map((request) => request.method), ['GET', 'POST']);
  });

  test('requires a refresh token on the initial exchange', () async {
    _mockBrowser((_) async => _browserResult);
    final adapter = _withTokenResponse(MockAdapter.json({
      'access_token': 'access-token',
      'expires_in': 300,
    }));

    await expectLater(
        OpenCloudOidc(adapter: adapter).authorize(_base), throwsException);
  });
}
