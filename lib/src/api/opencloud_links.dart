import 'dart:convert';

import 'package:dio/dio.dart';

import 'models.dart';

/// Manages public links for an authenticated OpenCloud account.
class OpenCloudLinks {
  OpenCloudLinks(this._dio, String baseUrl, this._source, this._authHeaders)
      : _base = Uri.parse(baseUrl.replaceFirst(RegExp(r'/+$'), ''));

  final Dio _dio;
  final Uri _base;
  final String? Function() _source;
  final Map<String, String> Function() _authHeaders;

  static const _invalidResponse =
      FormatException('OpenCloud returned an invalid link response.');

  Future<List<FbShare>> listShares() async {
    final response =
        await _request('GET', 'v1beta1/me/drive/sharedByMe', _sessionHeaders());
    final data = _decode(response);
    final items = data['value'];
    if (data['@odata.nextLink'] != null) {
      throw const FormatException('OpenCloud returned a paginated link list.');
    }
    if (items is! List) throw _invalidResponse;

    final shares = <FbShare>[];
    for (final rawItem in items) {
      final item = _object(rawItem);
      final permissions = item['permissions'];
      if (permissions is! List) throw _invalidResponse;
      for (final rawPermission in permissions) {
        final permission = _object(rawPermission);
        final rawLink = permission['link'];
        if (rawLink == null) continue;
        final link = _object(rawLink);
        if (link['type'] == 'internal') continue;

        final parent = _object(item['parentReference']);
        final drive = _id(parent['driveId']);
        final itemId = _id(item['id']);
        final folder = parent['path'];
        final name = item['name'];
        if (folder is! String || name is! String) throw _invalidResponse;
        final path = folder.endsWith('/') ? '$folder$name' : '$folder/$name';
        shares.add(_share(drive, itemId, path, permission));
      }
    }
    return shares;
  }

  Future<FbShare> createShare(
    String path, {
    String? password,
    String? expires,
    String? unit,
  }) async {
    if (password == null || password.trim().isEmpty) {
      throw ArgumentError('Enter a link password.');
    }
    final headers = _sessionHeaders();
    final source = _source();
    if (source == null || source.isEmpty) {
      throw StateError('Select a drive to share a file or folder.');
    }
    final drive = _id(source);
    final expiration = _expiration(expires, unit);
    final encodedPath = path
        .split('/')
        .where((part) => part.isNotEmpty)
        .map(Uri.encodeComponent)
        .join('/');
    if (path != '/' && (encodedPath.isEmpty || !isUsableRemotePath(path))) {
      throw ArgumentError('Choose a file or folder to share.');
    }

    String? itemId;
    if (encodedPath.isNotEmpty) {
      final item = await _request(
        'GET',
        'v1.0/drives/${Uri.encodeComponent(drive)}/root:/$encodedPath',
        headers,
      );
      itemId = _id(_decode(item)['id']);
      if (itemId == drive) throw _invalidResponse;
    }

    final response = await _request(
      'POST',
      '${_itemPath(drive, itemId)}/createLink',
      headers,
      data: {
        'type': 'view',
        'password': password,
        if (expiration != null) 'expirationDateTime': expiration,
      },
    );
    final permission = _decode(response);
    try {
      final share = _share(drive, itemId, path, permission);
      if (!share.hasPassword || _object(permission['link'])['type'] != 'view') {
        throw const FormatException(
            'OpenCloud did not confirm a password-protected view link.');
      }
      final confirmed = permission['expirationDateTime'];
      if (expiration != null &&
          (confirmed is! String ||
              DateTime.tryParse(confirmed)?.toUtc() !=
                  DateTime.parse(expiration))) {
        throw const FormatException(
            'OpenCloud did not confirm the selected expiration date.');
      }
      return share;
    } on FormatException {
      // OpenCloud returns HTTP 200 for newly created links as well as 201.
      try {
        final permissionId = Uri.encodeComponent(_id(permission['id']));
        await _request('DELETE',
            '${_itemPath(drive, itemId)}/permissions/$permissionId', headers);
      } on Exception {
        throw const FormatException(
            'OpenCloud could not confirm or revoke the link. Check Links and remove it.');
      }
      rethrow;
    }
  }

  Future<void> deleteShare(String hash) async {
    final headers = _sessionHeaders();
    final Object? key;
    try {
      key = jsonDecode(hash);
    } on FormatException {
      throw const FormatException('Invalid OpenCloud link identifier.');
    }
    if (key is! List || key.length != 3) {
      throw const FormatException('Invalid OpenCloud link identifier.');
    }
    final drive = _id(key[0]);
    final itemId = key[1] == null ? null : _id(key[1]);
    final permission = Uri.encodeComponent(_id(key[2]));
    await _request('DELETE',
        '${_itemPath(drive, itemId)}/permissions/$permission', headers);
  }

  static String _itemPath(String drive, String? item) {
    final resource =
        item == null ? 'root' : 'items/${Uri.encodeComponent(item)}';
    return 'v1beta1/drives/${Uri.encodeComponent(drive)}/$resource';
  }

  Map<String, String> _sessionHeaders() {
    final headers = _authHeaders();
    if (headers['Authorization']?.trim().isNotEmpty != true) {
      throw StateError('Sign in to manage OpenCloud links.');
    }
    return Map.of(headers);
  }

  Future<String?> _request(
    String method,
    String path,
    Map<String, String> headers, {
    Map<String, Object?>? data,
  }) async {
    void checkSession() {
      if (headers['Authorization'] != _authHeaders()['Authorization']) {
        throw StateError('Your OpenCloud session changed.');
      }
    }

    checkSession();
    final response = await _dio.requestUri<String>(
      Uri.parse('$_base/graph/$path'),
      data: data,
      options: Options(
        method: method,
        headers: headers,
        contentType: data == null ? null : Headers.jsonContentType,
        responseType: ResponseType.plain,
        followRedirects: false,
        maxRedirects: 0,
        receiveDataWhenStatusError: false,
        validateStatus: (code) => switch (method) {
          'POST' => code == 200 || code == 201,
          'DELETE' => code == 204,
          _ => code == 200,
        },
      ),
    );
    checkSession();
    return response.data;
  }

  FbShare _share(
    String drive,
    String? item,
    String path,
    Map<String, dynamic> permission,
  ) {
    final link = _object(permission['link']);
    final webUrl = link['webUrl'];
    final uri =
        webUrl is String && !RegExp(r'[\s\\\x00-\x1f\x7f]').hasMatch(webUrl)
            ? Uri.tryParse(webUrl)
            : null;
    if (uri == null ||
        !uri.hasAuthority ||
        uri.authority.contains('@') ||
        uri.scheme != _base.scheme ||
        uri.host != _base.host ||
        uri.port != _base.port) {
      throw const FormatException(
          'OpenCloud returned an invalid public link URL.');
    }
    final hasPassword = permission['hasPassword'];
    final rawExpiry = permission['expirationDateTime'];
    final expiry = rawExpiry is String ? DateTime.tryParse(rawExpiry) : null;
    if (hasPassword is! bool || (rawExpiry != null && expiry == null)) {
      throw _invalidResponse;
    }
    return FbShare(
      hash: jsonEncode(
          [drive, item == drive ? null : item, _id(permission['id'])]),
      source: drive,
      path: path,
      expire: (expiry?.millisecondsSinceEpoch ?? 0) ~/ 1000,
      hasPassword: hasPassword,
      webUrl: uri,
    );
  }

  static String? _expiration(String? expires, String? unit) {
    if ((expires == null || expires.isEmpty) &&
        (unit == null || unit.isEmpty)) {
      return null;
    }
    // OpenCloud stores the last second of the selected UTC day.
    final end = DateTime.tryParse('${expires}T23:59:59Z');
    if (unit != 'date' ||
        end == null ||
        end.toIso8601String().split('T').first != expires ||
        !end.isAfter(DateTime.now().toUtc())) {
      throw ArgumentError('Choose a valid expiration date.');
    }
    return end.toIso8601String();
  }

  static String _id(Object? value) {
    if (value is! String || !isSafeFileName(value)) throw _invalidResponse;
    return value;
  }

  static Map<String, dynamic> _object(Object? value) {
    if (value is! Map<String, dynamic>) throw _invalidResponse;
    return value;
  }

  static Map<String, dynamic> _decode(String? value) {
    try {
      return _object(jsonDecode(value ?? ''));
    } on FormatException {
      throw _invalidResponse;
    }
  }
}
