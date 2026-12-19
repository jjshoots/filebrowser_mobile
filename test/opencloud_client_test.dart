import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:filebrowser_mobile/src/api/opencloud_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/mock_adapter.dart';

const _spaces = {
  'value': [
    {
      'id': 'abc\$123',
      'name': 'Archive',
      'driveType': 'personal',
      'quota': {'total': 1000, 'used': 200}
    },
    {'id': 'team', 'name': 'Projects', 'driveType': 'project'},
    {
      'id': 'old',
      'name': 'Closed',
      'root': {'deleted': {}}
    },
  ]
};

String _row(String href, {bool folder = false, String permissions = 'R'}) => '''
<d:response><d:href>$href</d:href>
<d:propstat><d:prop><d:resourcetype>${folder ? '<d:collection/>' : ''}</d:resourcetype>
<d:getlastmodified>Fri, 18 Dec 2026 16:47:24 GMT</d:getlastmodified>
<d:getcontentlength>3</d:getcontentlength><oc:permissions>$permissions</oc:permissions>
</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
<d:propstat><d:prop><oc:permissions>RDNVCK</oc:permissions></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>
</d:response>''';

ResponseBody _dav(String body) => MockAdapter.text(
    '<d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">$body</d:multistatus>',
    status: 207);

void main() {
  const base = 'https://cloud.example.org/files';
  const root = '/files/dav/spaces/abc\$123';
  late MockAdapter adapter;
  late OpenCloudClient client;
  setUp(() async {
    adapter = MockAdapter((r) {
      if (r.uri.path.endsWith('/me/drives')) return MockAdapter.json(_spaces);
      if (r.method == 'GET') return MockAdapter.text('abc');
      if (r.method == 'REPORT') {
        return _dav(_row('$root/docs/nested/file.txt', permissions: 'X') +
            _row('$root/other/file.txt'));
      }
      if (r.uri.path.endsWith('/expired')) {
        return MockAdapter.text('', status: 401);
      }
      return _dav(_row('$root/docs/', folder: true, permissions: 'RCK') +
          _row('$root/docs/caf%C3%A9+%23%20%252F.txt') +
          _row('$root/docs/%2Fetc') +
          _row('$root/docs/bad%5Cpath') +
          _row('$root/docs/hidden/%2E%2e/alias.txt') +
          _row('$root/docs/bad%FF') +
          _row('$root/docs/folder/hidden') +
          _row('$root/other/name') +
          _row('https://outside.example.org$root/docs/evil'));
    });
    client = OpenCloudClient(baseUrl: base, adapter: adapter);
    await client.login('user', 'app token');
    client.setSource('abc\$123');
  });

  test('retries a pending read with the same range', () async {
    var reads = 0;
    final adapter = MockAdapter((r) {
      if (r.uri.path.endsWith('/me/drives')) return MockAdapter.json(_spaces);
      expect(r.headers['Range'], 'bytes=0-10');
      return ++reads == 1
          ? MockAdapter.text('', status: 425)
          : MockAdapter.text('abc');
    });
    final cloud = OpenCloudClient(baseUrl: base, adapter: adapter);
    await cloud.login('user', 'app token');
    cloud.setSource('abc\$123');
    expect(await cloud.downloadBytes('/copy', maxBytes: 10), [97, 98, 99]);
    expect(reads, 2);
  });

  test('uses space IDs, quota and separate sessions without replaying a JWT',
      () async {
    final spaces = await client.listSources();
    expect(spaces.keys, ['abc\$123', 'team']);
    expect(spaces['abc\$123']!.name, 'Archive');
    expect((await client.diskUsage(refresh: false))!.free, 800);
    final other = client.forSource('team');
    expect(other.rawUri('/test').path, '/files/dav/spaces/team/test');
    expect(client.source, 'abc\$123');
    expect(client.previewCacheKey(client.rawUri('/test')),
        isNot(other.previewCacheKey(client.rawUri('/test'))));
    await client.ensureFreshSession();
    expect(
        adapter.requests
            .every((r) => r.uri.path == '/files/graph/v1.0/me/drives'),
        isTrue);
  });
  test('keeps only direct children, decodes once and respects property status',
      () async {
    final folder = await client.listDirectory('/docs');
    expect(folder.isDir, isTrue);
    expect(folder.davPermissions, 'RCK');
    expect(folder.hasSkippedItems, isTrue);
    final file = folder.items.single;
    expect(file.name, 'café+# %2F.txt');
    expect(file.path, '/docs/café+# %2F.txt');
    expect(file.davPermissions, 'R');
    expect(file.size, 3);
    expect(file.modifiedAt, DateTime.utc(2026, 12, 18, 16, 47, 24));
    expect(client.rawUri(file.path).pathSegments.last, file.name);
    expect(utf8.decode(await client.downloadBytes(file.path, maxBytes: 100)),
        'abc');
    for (final request in adapter.requests) {
      expect(request.followRedirects, isFalse);
      expect(request.headers['Authorization'],
          'Basic ${base64Encode(utf8.encode("user:app token"))}');
    }
  });
  test('limits transfer retries to DAV files on discovered spaces', () {
    final url = client.rawDownloadUri('/one + é #.txt').toString();
    expect(client.acceptsTransferUrl(url, upload: false), isTrue);
    expect(client.acceptsTransferUrl(url, upload: true), isFalse);
    for (final target in [
      '$base/dav/spaces/other/doc',
      '$base/dav/spaces/team/../other/doc',
      '$base/dav/spaces/team/%2Fdoc',
      '$base/dav/spaces/team/doc?preview=1',
      '$base/archiver?id=test&path=other',
      'https://evil.example.org$root/doc',
      'https://user@cloud.example.org$root/doc',
      'https://cloud.example.org:8443$root/doc',
    ]) {
      expect(client.acceptsTransferUrl(target, upload: false), isFalse);
    }
  });

  test('decodes large server listings without losing entries', () async {
    final rows = List.generate(550, (i) => _row('$root/folder/$i.txt'));
    final mock = MockAdapter((r) => r.method == 'GET'
        ? MockAdapter.json(_spaces)
        : _dav(_row('$root/folder/', folder: true) + rows.join()));
    final large = OpenCloudClient(baseUrl: base, adapter: mock);
    await large.login('sam', 'token');
    large.setSource('abc\$123');
    final result = await large.listDirectory('/folder/');
    expect(result.items, hasLength(550));
    expect(result.items.last.path, '/folder/549.txt');
  });

  test('scopes recursive search and escapes XML', () async {
    final hits = await client.search('/docs', 'file & <hi>');
    expect(hits.single.path, 'nested/file.txt');
    expect(hits.single.davPermissions, 'X');
    expect(utf8.decode(adapter.bodies.last), contains('file &amp; &lt;hi>'));
  });
  test('rejects traversal and destructive actions at the space root', () async {
    for (final name in ['/', '/a/../b', '/a\\b', '/./a', '//']) {
      await expectLater(client.delete(name), throwsArgumentError);
    }
    expect(adapter.requests.length, 1);
  });
  test('reports expiration once without trying Quantum renewal', () async {
    var count = 0;
    final selected = client.forSource('team');
    selected.onSessionExpired = () => count++;
    await expectLater(
        client.listDirectory('/expired'), throwsA(isA<DioException>()));
    expect(count, 1);
    expect(selected.authHeaders, isEmpty);
    expect(client.authHeaders, isEmpty);
    expect(adapter.requests.length, 2);
  });
  test('rejects invalid credentials, empty spaces and cross-origin paging',
      () async {
    for (final reply in [
      MockAdapter.text('', status: 401),
      MockAdapter.json({'value': []}),
      MockAdapter.json(
          {..._spaces, '@odata.nextLink': 'https://evil.example.org/path'})
    ]) {
      final fake = MockAdapter((_) => reply);
      final denied = OpenCloudClient(baseUrl: base, adapter: fake);
      await expectLater(denied.login('user', 'secret'), throwsA(anything));
      expect(denied.isAuthenticated, isFalse);
      expect(fake.requests.length, 1);
    }
  });
}
