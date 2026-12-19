import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:filebrowser_mobile/src/api/opencloud_links.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/mock_adapter.dart';

const _base = 'https://cloud.example/files';
const _drive = r'storage$drive';
const _path = '/Team files/résumé #1%.txt';
const _webUrl = 'https://cloud.example/s/example';

Map<String, Object?> _permission({
  String id = 'p1',
  Object? webUrl = _webUrl,
  bool hasPassword = true,
  String? expiration,
}) =>
    {
      'id': id,
      'hasPassword': hasPassword,
      if (expiration != null) 'expirationDateTime': expiration,
      'link': {'type': 'view', 'webUrl': webUrl},
    };

Map<String, Object?> _listing(List<Object> permissions) => {
      'value': [
        {
          'id': 'drive!item',
          'name': 'résumé #1%.txt',
          'parentReference': {'driveId': _drive, 'path': '/Team files'},
          'permissions': permissions,
        },
      ],
    };

void main() {
  const signedIn = {'Authorization': 'Basic fixture'};
  late Map<String, String> headers;
  late String? source;

  setUp(() {
    headers = signedIn;
    source = _drive;
  });

  OpenCloudLinks links(MockAdapter adapter) => OpenCloudLinks(
        Dio()..httpClientAdapter = adapter,
        _base,
        () => source,
        () => headers,
      );

  test('looks up the encoded path and creates a password-protected view link',
      () async {
    const expiration = '2099-04-05T23:59:59Z';
    const password = 'password fixture';
    final adapter = MockAdapter((request) => request.method == 'GET'
        ? MockAdapter.json({'id': 'drive!item'})
        : MockAdapter.json(_permission(expiration: expiration)));
    final share = await links(adapter).createShare(
      _path,
      password: password,
      expires: '2099-04-05',
      unit: 'date',
    );

    final (lookup, create) = (adapter.requests.first, adapter.requests.last);
    expect(lookup.uri.toString(),
        '$_base/graph/v1.0/drives/storage%24drive/root:/Team%20files/r%C3%A9sum%C3%A9%20%231%25.txt');
    expect(create.method, 'POST');
    expect(create.uri.toString(),
        '$_base/graph/v1beta1/drives/storage%24drive/items/drive!item/createLink');
    expect(create.headers['Authorization'], signedIn['Authorization']);
    expect(create.followRedirects, isFalse);
    final body = jsonDecode(utf8.decode(adapter.bodies.last)) as Map;
    expect(body['type'], 'view');
    expect(body['password'] == password, isTrue);
    final sentExpiry = DateTime.parse(body['expirationDateTime'] as String);
    expect(sentExpiry.isUtc, isTrue);
    expect(sentExpiry, DateTime.parse(expiration));
    expect(share.webUrl, Uri.parse(_webUrl));
    expect(share.path, _path);
    expect(share.hasPassword, isTrue);
    expect(share.expiresAt!.toUtc(), DateTime.parse(expiration));
  });

  test('revokes a new link if the server omits or extends the requested expiry',
      () async {
    for (final expiration in [
      null,
      '2099-04-05T23:59:59.999Z',
      '2099-04-06T00:00:00Z'
    ]) {
      final adapter = MockAdapter((request) => switch (request.method) {
            'GET' => MockAdapter.json({'id': 'drive!item'}),
            'POST' => MockAdapter.json(_permission(expiration: expiration)),
            'DELETE' => MockAdapter.text('', status: 204),
            _ => throw StateError('Unexpected request'),
          });
      await expectLater(
          links(adapter).createShare(_path,
              password: 'fixture', expires: '2099-04-05', unit: 'date'),
          throwsFormatException);
      expect(adapter.requests.last.method, 'DELETE');
      expect(adapter.requests.last.uri.path, endsWith('/permissions/p1'));
    }
  });

  test('requires a nonblank password before sending a request', () async {
    final adapter = MockAdapter((_) => MockAdapter.json({}));
    for (final password in [null, '', '  ']) {
      await expectLater(
        links(adapter).createShare(_path, password: password),
        throwsArgumentError,
      );
    }
    expect(adapter.requests, isEmpty);
  });

  test('rejects an empty item path before creating a drive link', () async {
    final adapter = MockAdapter((_) => MockAdapter.json(_permission()));

    await expectLater(
      links(adapter).createShare('', password: 'fixture'),
      throwsArgumentError,
    );
    expect(adapter.requests, isEmpty);
  });

  test('does not create a drive link when item lookup returns the root',
      () async {
    final adapter = MockAdapter((request) => request.method == 'GET'
        ? MockAdapter.json({'id': _drive})
        : MockAdapter.json(_permission()));

    await expectLater(
      links(adapter).createShare(_path, password: 'fixture'),
      throwsFormatException,
    );
    expect(adapter.requests.single.method, 'GET');
  });

  test('omits expiry for a non-expiring link', () async {
    final adapter = MockAdapter((request) => request.method == 'GET'
        ? MockAdapter.json({'id': 'drive!item'})
        : MockAdapter.json(_permission(), status: 201));
    final share = await links(adapter).createShare(_path, password: 'fixture');
    final body = jsonDecode(utf8.decode(adapter.bodies.last)) as Map;
    expect(body.containsKey('expirationDateTime'), isFalse);
    expect(share.expire, 0);
  });

  test('uses listed permission IDs to revoke links across drives', () async {
    final adapter = MockAdapter((request) => request.method == 'DELETE'
        ? MockAdapter.text('', status: 204)
        : MockAdapter.json(_listing([
            {
              'id': 'user-grant',
              'roles': ['viewer']
            },
            {
              'id': 'internal-grant',
              'link': {'type': 'internal'},
            },
            _permission(hasPassword: false),
            _permission(id: 'p2'),
          ])));
    final listed = await links(adapter).listShares();
    expect(adapter.requests.first.uri.path,
        '/files/graph/v1beta1/me/drive/sharedByMe');
    expect(listed, hasLength(2));
    expect(listed.first.path, _path);
    expect(listed.first.hasPassword, isFalse);
    expect(listed.last.hasPassword, isTrue);
    source = 'another-drive';

    await links(adapter).deleteShare(listed.last.hash);
    expect(adapter.requests.last.method, 'DELETE');
    expect(adapter.requests.last.uri.toString(),
        '$_base/graph/v1beta1/drives/storage%24drive/items/drive!item/permissions/p2');
  });

  test('rejects invalid and different-origin links without exposing their URL',
      () async {
    for (final url in [
      '/s/example',
      'http://cloud.example/s/example',
      'https://cloud.example:444/s/example',
      'https://elsewhere.example/s/example',
      'https://name@cloud.example/s/example',
      r'https://cloud.example\host/s/example',
      null,
    ]) {
      final adapter = MockAdapter(
        (_) => MockAdapter.json(_listing([_permission(webUrl: url)])),
      );
      await expectLater(
        links(adapter).listShares(),
        throwsA(isA<FormatException>().having((e) => e.source, 'source', null)),
      );
    }
  });

  test('reports list and revoke HTTP failures using the status from OpenCloud',
      () async {
    final adapter = MockAdapter((request) => request.method == 'DELETE'
        ? MockAdapter.json({}, status: 403)
        : MockAdapter.json(_listing([_permission()])));
    final client = links(adapter);
    final share = (await client.listShares()).single;

    await expectLater(
      client.deleteShare(share.hash),
      throwsA(isA<DioException>()
          .having((e) => e.response?.statusCode, 'status', 403)),
    );
    final unavailable =
        links(MockAdapter((_) => MockAdapter.json({}, status: 503)));
    await expectLater(
      unavailable.listShares(),
      throwsA(isA<DioException>()
          .having((e) => e.response?.statusCode, 'status', 503)),
    );
  });

  test('rejects requests after logout', () async {
    final adapter = MockAdapter((_) => MockAdapter.json({'value': []}));
    final client = links(adapter);
    headers = {};

    await expectLater(client.listShares(), throwsStateError);
    expect(adapter.requests, isEmpty);
  });

  test('does not create a link if logout happens during item lookup', () async {
    final requested = Completer<void>();
    final lookup = Completer<ResponseBody>();
    final adapter = MockAdapter((_) {
      requested.complete();
      return lookup.future;
    });
    final creating = links(adapter).createShare(_path, password: 'fixture');
    await requested.future;
    headers = {};
    lookup.complete(MockAdapter.json({'id': 'drive!item'}));

    await expectLater(creating, throwsStateError);
    expect(adapter.requests, hasLength(1));
  });
}
