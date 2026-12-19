import 'package:dio/dio.dart';
import 'package:flutter_appauth/flutter_appauth.dart';

class OidcTokens {
  const OidcTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
}

class OidcExpired implements Exception {
  const OidcExpired();
}

class OpenCloudOidc {
  OpenCloudOidc({HttpClientAdapter? adapter}) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  static const _appAuth = FlutterAppAuth();
  static const _clientId = 'AmetsuyuFilesAndroid';
  static const _redirectUrl = 'net.ametsuyu.files://signin/opencloud';

  final _dio = Dio(BaseOptions(
    followRedirects: false,
    maxRedirects: 0,
    connectTimeout: const Duration(seconds: 10),
    sendTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 10),
  ));

  Future<OidcTokens?> authorize(String baseUrl,
      {bool Function()? isOpen}) async {
    final endpoints = await _discover(baseUrl);
    if (isOpen?.call() == false) return null;
    final AuthorizationResponse response;
    try {
      response = await _appAuth.authorize(AuthorizationRequest(
        _clientId,
        _redirectUrl,
        serviceConfiguration: AuthorizationServiceConfiguration(
          authorizationEndpoint: endpoints.authorization.toString(),
          tokenEndpoint: endpoints.token.toString(),
        ),
        scopes: const ['openid', 'profile', 'email', 'offline_access'],
        promptValues: const ['login', 'consent'],
      ));
    } on FlutterAppAuthUserCancelledException {
      return null;
    } catch (_) {
      throw Exception('OpenCloud browser sign-in failed.');
    }

    final code = response.authorizationCode;
    final verifier = response.codeVerifier;
    if (code == null || code.isEmpty || verifier == null || verifier.isEmpty) {
      throw Exception(
          'OpenCloud browser sign-in returned an incomplete response.');
    }
    return _requestTokens(endpoints.token, {
      'grant_type': 'authorization_code',
      'redirect_uri': _redirectUrl,
      'code': code,
      'code_verifier': verifier,
    });
  }

  Future<OidcTokens> refresh(String baseUrl, String refreshToken) async {
    if (refreshToken.trim().isEmpty) {
      throw ArgumentError('Provide an OpenCloud refresh token.');
    }
    final endpoints = await _discover(baseUrl);
    return _requestTokens(endpoints.token, {
      'grant_type': 'refresh_token',
      'refresh_token': refreshToken,
    });
  }

  Future<({Uri authorization, Uri token})> _discover(String baseUrl) async {
    final base = _httpsUrl(baseUrl);
    if (base == null || base.hasQuery) {
      throw ArgumentError(
        'Enter an HTTPS OpenCloud address without credentials, a query, or a fragment.',
      );
    }

    final issuer = base.toString().replaceFirst(RegExp(r'/+$'), '');
    final Object? metadata;
    try {
      final response = await _dio.getUri<Object?>(
        Uri.parse('$issuer/.well-known/openid-configuration'),
        options: Options(receiveDataWhenStatusError: false),
      );
      metadata = response.data;
    } on DioException {
      throw Exception('Unable to read OpenCloud sign-in configuration.');
    }
    if (metadata is! Map<String, Object?> || metadata['issuer'] != issuer) {
      throw Exception('OpenCloud sign-in configuration has an invalid issuer.');
    }

    final authorization = _httpsUrl(metadata['authorization_endpoint']);
    final token = _httpsUrl(metadata['token_endpoint']);
    if (authorization?.origin != base.origin || token?.origin != base.origin) {
      throw Exception(
          'OpenCloud sign-in endpoints must use the server origin.');
    }
    return (authorization: authorization!, token: token!);
  }

  Future<OidcTokens> _requestTokens(
      Uri endpoint, Map<String, String> fields) async {
    final Object? data;
    try {
      final response = await _dio.postUri<Object?>(
        endpoint,
        data: {'client_id': _clientId, ...fields},
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      data = response.data;
    } on DioException catch (error) {
      final response = error.response;
      final body = response?.data;
      if (response?.statusCode == 400 &&
          body is Map<String, Object?> &&
          body['error'] == 'invalid_grant') {
        throw const OidcExpired();
      }
      throw Exception('OpenCloud token request failed.');
    }

    if (data is! Map<String, Object?>) {
      throw Exception('OpenCloud returned an invalid token response.');
    }
    final accessToken = data['access_token'];
    final refreshToken = data.containsKey('refresh_token')
        ? data['refresh_token']
        : fields['refresh_token'];
    final expiresIn = data['expires_in'];
    final now = DateTime.now().toUtc();
    // DateTime supports up to 100 million days from the Unix epoch.
    final maxLifetime = (8640000000000000 - now.millisecondsSinceEpoch) ~/ 1000;
    if (accessToken is! String ||
        !_bearerToken.hasMatch(accessToken) ||
        refreshToken is! String ||
        refreshToken.trim().isEmpty ||
        expiresIn is! int ||
        expiresIn <= 0 ||
        expiresIn >= maxLifetime) {
      throw Exception('OpenCloud returned an invalid token response.');
    }
    return OidcTokens(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: now.add(Duration(seconds: expiresIn)),
    );
  }

  static final _bearerToken = RegExp(r'^[A-Za-z0-9._~+/-]+=*$');
  static final _invalidUrl = RegExp(
    r'^https://[^/?#]*@|[\s\\\x00-\x1f\x7f]',
    caseSensitive: false,
  );

  static Uri? _httpsUrl(Object? value) {
    if (value is! String || _invalidUrl.hasMatch(value)) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.host.contains('%') ||
        uri.hasFragment) {
      return null;
    }
    try {
      return uri.port > 0 && uri.port <= 65535 ? uri : null;
    } on FormatException {
      return null;
    }
  }
}
