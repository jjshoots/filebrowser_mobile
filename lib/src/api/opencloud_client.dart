import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

import 'filebrowser_client.dart';
import 'models.dart';
import 'opencloud_dav.dart';
import 'opencloud_links.dart';
import 'opencloud_oidc.dart';
import 'opencloud_pending.dart';
import 'opencloud_upload.dart';

// Each Space has its own client. All clients from one sign-in share revocation.
class _Session {
  String? basic;
  String? userId;
  OidcTokens? grant;
  Future<void>? pending;
  bool switching = false;
  Future<void> Function(String)? onRefresh;
  void Function()? onExpired;
}

/// Connect to Graph and WebDAV on the same OpenCloud server.
class OpenCloudClient extends FileBrowserClient {
  OpenCloudClient(
      {required super.baseUrl,
      super.adapter,
      OpenCloudOidc? oidc,
      DateTime Function()? now})
      : _oidc = oidc ?? OpenCloudOidc(),
        _now = now ?? DateTime.now {
    transport.options
      ..connectTimeout = const Duration(seconds: 20)
      ..receiveTimeout = const Duration(minutes: 2);
    transport.interceptors
        .add(InterceptorsWrapper(onRequest: (request, handler) async {
      if (request.headers['Authorization'] case final String header
          when header.startsWith('Bearer ')) {
        try {
          if (request.uri.origin != Uri.parse(baseUrl).origin ||
              request.uri.userInfo.isNotEmpty) {
            throw const FormatException();
          }
          request.headers.addAll(await freshHeaders());
        } catch (_) {
          handler.reject(DioException(
              requestOptions: request, error: const SessionExpiredException()));
          return;
        }
      }
      handler.next(request);
    }, onError: (error, handler) {
      if (error.response?.statusCode == 401 &&
          isAuthenticated &&
          error.requestOptions.headers['Authorization'] ==
              authHeaders['Authorization']) {
        invalidate();
        onSessionExpired?.call();
      }
      handler.next(error);
    }));
  }

  final OpenCloudOidc _oidc;
  final DateTime Function() _now;
  _Session _session = _Session();

  String? get oidcUserId => _session.userId;
  String? get refreshToken => _session.grant?.refreshToken;
  set onRefresh(Future<void> Function(String)? callback) =>
      _session.onRefresh = callback;

  @override
  void Function()? get onSessionExpired => _session.onExpired;
  @override
  set onSessionExpired(void Function()? callback) =>
      _session.onExpired = callback;

  void invalidate() {
    _session.basic = null;
    _session.grant = null;
    _session.userId = null;
    _session.onRefresh = null;
  }

  Map<String, FbSource> _spaces = const {};
  bool _discovered = false;

  @override
  bool get isOpenCloud => true;

  @override
  String? get sourceName => _spaces[source]?.name;

  @override
  String? get token => _session.grant?.accessToken ?? _session.basic;
  @override
  bool get isAuthenticated => token != null;
  @override
  Map<String, String> get authHeaders => token == null
      ? const {}
      : {
          'Authorization':
              _session.grant == null ? 'Basic $token' : 'Bearer $token'
        };

  Future<Map<String, String>> freshHeaders() async {
    await ensureFreshSession();
    if (!isAuthenticated) throw const SessionExpiredException();
    return authHeaders;
  }

  // Preserve a replacement refresh token before saving the next account.
  Future<void> pauseRefresh() async {
    _session.switching = true;
    try {
      await _session.pending;
    } catch (_) {
      // A failed request on the old account must not block another account.
    }
  }

  void resumeRefresh() => _session.switching = false;

  @override
  Future<void> ensureFreshSession({
    Duration margin = const Duration(seconds: 45),
  }) async {
    final grant = _session.grant;
    if (grant == null) return;
    if (_session.switching) throw const SessionExpiredException();
    final pending = _session.pending;
    if (pending != null) return pending;
    if (grant.expiresAt.isAfter(_now().add(margin))) return;
    return _session.pending = _renew(grant).whenComplete(() {
      _session.pending = null;
    });
  }

  Future<void> _renew(OidcTokens grant) async {
    try {
      final next = await _oidc.refresh(baseUrl, grant.refreshToken);
      if (!identical(_session.grant, grant)) {
        throw const SessionExpiredException();
      }
      _session.grant = next;
      if (grant.refreshToken != next.refreshToken) {
        await _session.onRefresh?.call(next.refreshToken);
      }
    } on OidcExpired {
      if (identical(_session.grant, grant)) {
        invalidate();
        onSessionExpired?.call();
      }
      throw const SessionExpiredException();
    }
  }

  Future<FbUser?> loginWithBrowser({bool Function()? isOpen}) async {
    final grant = await _oidc.authorize(baseUrl, isOpen: isOpen);
    if (grant == null || isOpen?.call() == false) return null;
    return _identify(grant);
  }

  Future<FbUser> restoreBrowser(String refreshToken, String userId,
      {bool interactive = false,
      bool Function()? isOpen,
      required Future<void> Function(String) onRefresh}) async {
    final OidcTokens grant;
    try {
      grant = await _oidc.refresh(baseUrl, refreshToken);
    } on OidcExpired {
      if (!interactive) rethrow;
      final replacement = await _oidc.authorize(baseUrl, isOpen: isOpen);
      if (replacement == null) rethrow;
      final user = await _identify(replacement, expectedId: userId);
      // Only save a new browser grant after Graph confirms the same account.
      this.onRefresh = onRefresh;
      await onRefresh(_session.grant!.refreshToken);
      return user;
    }
    // Profile and Space requests can renew short-lived tokens again.
    this.onRefresh = onRefresh;
    if (refreshToken != grant.refreshToken) await onRefresh(grant.refreshToken);
    return _identify(grant, expectedId: userId);
  }

  Future<FbUser> _identify(OidcTokens grant, {String? expectedId}) async {
    _session.grant = grant;
    try {
      final profile = (await transport.get<Map<String, dynamic>>(
              '$baseUrl/graph/v1.0/me',
              options: Options(
                  headers: authHeaders, responseType: ResponseType.json)))
          .data;
      final id = profile?['id'];
      if (id is! String ||
          id.trim().isEmpty ||
          (expectedId != null && expectedId != id)) {
        throw const FormatException('Check your OpenCloud account.');
      }
      _session.userId = id;
      final username = [
        profile?['onPremisesSamAccountName'],
        profile?['userPrincipalName'],
        profile?['mail'],
        id
      ].whereType<String>().firstWhere((name) => name.trim().isNotEmpty);
      return FbUser(username: username, canCreate: true, canModify: true);
    } catch (_) {
      invalidate();
      rethrow;
    }
  }

  @override
  Future<FbUser> login(String username, String password,
      {String otp = ''}) async {
    if (username.contains(':') ||
        username.trim().isEmpty ||
        password.trim().isEmpty) {
      throw const FormatException(
          'Enter your OpenCloud username and app token.');
    }
    _session.basic = base64Encode(utf8.encode('$username:$password'));
    try {
      _spaces = await _discover();
      if (_spaces.isEmpty) {
        throw const FormatException('No OpenCloud Spaces are available.');
      }
      _discovered = true;
      return FbUser(username: username, canCreate: true, canModify: true);
    } catch (_) {
      invalidate();
      rethrow;
    }
  }

  OpenCloudClient forSource(String id) {
    if (!isAuthenticated || !_spaces.containsKey(id)) {
      throw StateError('Select an available OpenCloud Space.');
    }
    return OpenCloudClient(
        baseUrl: baseUrl,
        adapter: transport.httpClientAdapter,
        oidc: _oidc,
        now: _now)
      .._session = _session
      .._spaces = _spaces
      ..setSource(id);
  }

  Future<Map<String, FbSource>> _discover() async {
    final endpoint = Uri.parse('$baseUrl/graph/v1.0/me/drives');
    Uri? next = endpoint;
    final pages = <Uri>{};
    final spaces = <String, FbSource>{};
    while (next != null) {
      if (next.path != endpoint.path ||
          next.origin != endpoint.origin ||
          next.userInfo.isNotEmpty ||
          next.hasFragment ||
          !pages.add(next) ||
          pages.length > 100) {
        throw const FormatException('Invalid OpenCloud Space list.');
      }
      final response = await transport.getUri<Map<String, dynamic>>(next,
          options:
              Options(headers: authHeaders, responseType: ResponseType.json));
      final data = response.data;
      final entries = data?['value'];
      if (entries is! List) {
        throw const FormatException('Expected OpenCloud Spaces.');
      }
      for (final entry in entries) {
        if (entry is! Map) {
          throw const FormatException('Invalid OpenCloud Space.');
        }
        final root = entry['root'];
        final deleted = entry['deleted'];
        final rootDeleted = root is Map ? root['deleted'] : null;
        if ((deleted != null && deleted is! Map) ||
            (rootDeleted != null && rootDeleted is! Map)) {
          throw const FormatException('Invalid OpenCloud deletion status.');
        }
        if (deleted != null || rootDeleted != null) continue;
        final id = entry['id'];
        final name = entry['name'];
        if (id is! String ||
            !isSafeFileName(id) ||
            name is! String ||
            name.trim().isEmpty ||
            (root != null && root is! Map)) {
          throw const FormatException('Invalid OpenCloud Space.');
        }
        final quota = entry['quota'];
        spaces[id] = FbSource(
            name: name,
            usage: quota is Map<String, dynamic>
                ? FbUsage.fromJsonOrNull(quota)
                : null);
      }
      final more = data?['@odata.nextLink'];
      if (more != null && more is! String) {
        throw const FormatException('Invalid OpenCloud Space list.');
      }
      next = more is String && more.isNotEmpty ? endpoint.resolve(more) : null;
    }
    return Map.unmodifiable(spaces);
  }

  @override
  Future<Map<String, FbSource>> listSources() async {
    if (!_discovered) _spaces = await _discover();
    _discovered = false;
    return _spaces;
  }

  @override
  Future<FbUsage?> diskUsage({bool refresh = true}) async {
    // Keep the picker and its validated Space IDs on the same snapshot.
    final spaces = refresh ? await _discover() : _spaces;
    return spaces[source]?.usage;
  }

  Uri _dav(String path, {bool allowRoot = true}) {
    final id = source;
    if (id == null || !_spaces.containsKey(id)) {
      throw StateError('Select an OpenCloud Space.');
    }
    final parts = path.split('/').where((part) => part.isNotEmpty).toList();
    if (!path.startsWith('/') ||
        (!allowRoot && parts.isEmpty) ||
        !parts.every(isSafeFileName)) {
      throw ArgumentError('Invalid OpenCloud path.');
    }
    final root = Uri.parse('$baseUrl/dav/spaces');
    return root.replace(pathSegments: [
      ...root.pathSegments,
      id,
      ...parts,
      if (path.endsWith('/')) ''
    ]);
  }

  @override
  Uri rawUri(String path, {bool inline = false}) =>
      _dav(path, allowRoot: false);

  @override
  Future<Uint8List> downloadBytes(String path,
          {int? maxBytes, CancelToken? cancelToken}) =>
      waitForOpenCloud(() {
        if (!isAuthenticated) throw const SessionExpiredException();
        return super
            .downloadBytes(path, maxBytes: maxBytes, cancelToken: cancelToken);
      });

  @override
  Uri rawDownloadUri(String path, {String? algo}) {
    if (algo != null) {
      throw UnsupportedError('OpenCloud does not use Quantum archives.');
    }
    return rawUri(path);
  }

  @override
  Uri archiveUri(String dirPath, List<FbResource> items) {
    final ids = [for (final item in items) item.davId];
    if (ids.isEmpty || ids.any((id) => id == null || !isSafeFileName(id))) {
      throw ArgumentError('Choose files with OpenCloud IDs.');
    }
    return Uri.parse('$baseUrl/archiver').replace(queryParameters: {'id': ids});
  }

  @override
  Uri previewUri(String path, {String size = 'small'}) {
    final side = size == 'small' ? '320' : '2048';
    return rawUri(path).replace(
        queryParameters: {'preview': '1', 'x': side, 'y': side, 'a': '1'});
  }

  @override
  bool acceptsTransferUrl(String url, {required bool upload}) {
    final uri = Uri.tryParse(url);
    final prefix = Uri.parse('$baseUrl/dav/spaces/');
    if (upload ||
        uri == null ||
        !uri.hasAuthority ||
        !uri.isScheme(prefix.scheme) ||
        uri.origin != prefix.origin ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      return false;
    }
    if (uri.path == Uri.parse('$baseUrl/archiver').path) {
      final params = uri.queryParametersAll;
      return params.length == 1 &&
          params.containsKey('id') &&
          params['id']!.every(isSafeFileName);
    }
    if (uri.hasQuery || !uri.path.startsWith(prefix.path)) return false;
    final parts = uri.pathSegments.skip(prefix.pathSegments.length - 1);
    return parts.length >= 2 &&
        _spaces.containsKey(parts.first) &&
        parts.every(isSafeFileName);
  }

  Future<FbResource> _read(String path,
      {String? query, String depth = '1', CancelToken? cancelToken}) async {
    final clean = path == '/' ? path : path.replaceFirst(RegExp(r'/+$'), '');
    final uri = _dav(clean);
    final response = await transport.requestUri<String>(uri,
        data: query == null ? davListing : davSearch(query),
        cancelToken: cancelToken,
        options: Options(
            method: query == null ? 'PROPFIND' : 'REPORT',
            headers: {
              ...authHeaders,
              'Depth': query == null ? depth : 'infinity'
            },
            contentType: 'application/xml; charset=utf-8',
            responseType: ResponseType.plain));
    if (response.statusCode != 207) {
      throw const FormatException('Expected a WebDAV response.');
    }
    return readDav(response.data!, uri, clean, search: query != null);
  }

  @override
  Future<FbResource> listDirectory(String path) => _read(path);

  @override
  Future<List<FbSearchResult>> search(String scope, String query,
      {CancelToken? cancelToken}) async {
    final result = await _read(scope, query: query, cancelToken: cancelToken);
    return [
      for (final file in result.items)
        FbSearchResult(
            path: file.path,
            isDir: file.isDir,
            source: source,
            davPermissions: file.davPermissions)
    ];
  }

  @override
  Future<bool> resourceExists(String path) async {
    try {
      await _read(path, depth: '0');
      return true;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return false;
      rethrow;
    }
  }

  @override
  Future<void> makeDirectory(String path, {CancelToken? cancelToken}) async {
    await transport.requestUri(_dav(path, allowRoot: false),
        cancelToken: cancelToken,
        options: Options(method: 'MKCOL', headers: authHeaders));
  }

  @override
  Future<bool> directoryAlreadyExists(
          String path, DioException error, CancelToken? cancelToken) async =>
      error.response?.statusCode == 405 &&
      (await _read(path, depth: '0', cancelToken: cancelToken)).isDir;

  @override
  Future<void> delete(String path) async {
    final result = await transport.deleteUri(_dav(path, allowRoot: false),
        options: Options(headers: authHeaders));
    if (result.statusCode == 207) {
      throw const FormatException('OpenCloud could not delete every item.');
    }
  }

  Future<void> _transfer(String method, String src, String dst, bool overwrite,
      bool keepBoth) async {
    final from = _dav(src, allowRoot: false);
    var target = dst;
    if (keepBoth) {
      final dir = p.posix.dirname(dst);
      final existing =
          (await listDirectory(dir)).items.map((e) => e.name).toSet();
      final name = p.posix.basename(dst);
      final ext = p.posix.extension(name);
      final stem = p.posix.basenameWithoutExtension(name);
      for (var n = 2; existing.contains(p.posix.basename(target)); n++) {
        target = p.posix.join(dir, '$stem ($n)$ext');
      }
    }
    final to = _dav(target, allowRoot: false);
    if (from == to || to.path.startsWith('${from.path}/')) {
      throw ArgumentError('Choose a different destination.');
    }
    await OpenCloudUpload.publish(to, () async {
      final result = await transport.requestUri(from,
          options: Options(method: method, headers: {
            ...authHeaders,
            'Destination': to.toString(),
            'Overwrite': overwrite && !keepBoth ? 'T' : 'F'
          }));
      if (result.statusCode == 207) {
        throw const FormatException('OpenCloud could not transfer every item.');
      }
    });
  }

  @override
  Future<void> move(String src, String dst,
          {bool overwrite = false, bool keepBoth = false}) =>
      _transfer('MOVE', src, dst, overwrite, keepBoth);
  @override
  Future<void> copy(String src, String dst,
          {bool overwrite = false, bool keepBoth = false}) =>
      _transfer('COPY', src, dst, overwrite, keepBoth);
  @override
  Future<void> rename(String from, String to) => move(from, to);

  late final _uploads = OpenCloudUpload(transport, _dav, () => authHeaders);
  OpenCloudUpload get uploadSessions => _uploads;

  @override
  Future<void> uploadChunk(
    String path, {
    required int offset,
    required int totalSize,
    required Uint8List bytes,
    String? session,
    bool override = false,
    void Function(int sent, int total)? onSendProgress,
    CancelToken? cancelToken,
  }) =>
      _uploads.uploadChunk(path,
          offset: offset,
          totalSize: totalSize,
          bytes: bytes,
          session: session,
          override: override,
          onSendProgress: onSendProgress,
          cancelToken: cancelToken);

  @override
  Future<void> pauseUpload(String path, {String? session}) =>
      _uploads.pauseUpload(path, session: session);

  @override
  Future<void> discardUpload(String path, {required String session}) =>
      _uploads.discardUpload(path, session: session);

  late final _links =
      OpenCloudLinks(transport, baseUrl, () => source, () => authHeaders);

  @override
  Future<List<FbShare>> listShares() async {
    await ensureFreshSession();
    return _links.listShares();
  }

  @override
  Future<FbShare> createShare(String path,
      {String? password, String? expires, String? unit}) async {
    await ensureFreshSession();
    return _links.createShare(path,
        password: password, expires: expires, unit: unit);
  }

  @override
  Future<void> deleteShare(String hash) async {
    await ensureFreshSession();
    return _links.deleteShare(hash);
  }

  @override
  Future<FbServerCaps> getSettings() async =>
      FbServerCaps(signup: false, createUserDir: false, name: 'OpenCloud');
}
