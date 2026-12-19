import 'dart:io';

import 'package:filebrowser_mobile/src/api/media_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const headers = {'Authorization': 'Bearer fixture'};
  final url = Uri.https('files.example', '/api/resources/download');

  test('authenticated previews reject redirects', () async {
    final client = MediaClient(MockClient((request) async {
      expect(request.followRedirects, isFalse);
      expect(request.headers['Authorization'], headers['Authorization']);
      return http.Response('', 302);
    }));
    addTearDown(client.close);
    expect((await client.get(url, headers: headers)).statusCode, 302);
  });

  test('video playback streams ranges from one fixed URL and closes', () async {
    var requests = 0;
    final proxy = await VideoStream.open(url, headers,
        client: MockClient((request) async {
      requests++;
      expect(request.url, url);
      expect(request.followRedirects, isFalse);
      expect(request.headers['authorization'], 'Bearer fixture');
      expect(request.headers['range'], 'bytes=4-6');
      return http.Response('abc', 206, headers: {
        'content-range': 'bytes 4-6/9',
        'accept-ranges': 'bytes',
        'set-cookie': 'test=fixture',
      });
    }));
    addTearDown(proxy.close);
    expect(proxy.url.host, InternetAddress.loopbackIPv4.address);
    expect(proxy.url.toString(), isNot(contains('fixture')));
    expect((await http.get(proxy.url.replace(path: '/'))).statusCode, 404);
    expect((await http.post(proxy.url)).statusCode, 404);
    expect(requests, 0);

    final data = await http.get(proxy.url, headers: {
      'Range': 'bytes=4-6',
      'Authorization': 'ignored',
    });
    expect(data.statusCode, 206);
    expect(data.body, 'abc');
    expect(data.headers['content-range'], 'bytes 4-6/9');
    expect(data.headers['set-cookie'], isNull);
    expect(requests, 1);
    await proxy.close();
    await expectLater(
        http.get(proxy.url), throwsA(isA<http.ClientException>()));
  });

  test('video seeks use the current OpenCloud access token', () async {
    var n = 0;
    final proxy = await VideoStream.open(url, headers,
        freshHeaders: () async => {'Authorization': 'Bearer ${++n}'},
        client: MockClient((request) async {
          expect(request.headers['authorization'], 'Bearer $n');
          return http.Response('x', 200);
        }));
    addTearDown(proxy.close);
    for (var i = 0; i < 2; i++) {
      expect((await http.get(proxy.url)).statusCode, 200);
    }
    expect(n, 2);
  });

  test('a rejected video request expires the session without leaking the error',
      () async {
    var expired = 0;
    final proxy = await VideoStream.open(url, headers,
        onSessionExpired: () => expired++,
        client: MockClient((_) async => http.Response('private', 401)));
    addTearDown(proxy.close);
    final response = await http.get(proxy.url);
    expect(response.statusCode, 502);
    expect(response.body, isEmpty);
    expect(expired, 1);
  });

  test('video playback rejects redirects without exposing the target',
      () async {
    final proxy = await VideoStream.open(url, headers,
        client: MockClient((request) async {
      expect(request.followRedirects, isFalse);
      return http.Response('private', 302,
          headers: {'location': 'https://other.example'});
    }));
    addTearDown(proxy.close);
    final response = await http.get(proxy.url);
    expect(response.statusCode, 502);
    expect(response.body, isEmpty);
    expect(response.headers['location'], isNull);
  });
}
