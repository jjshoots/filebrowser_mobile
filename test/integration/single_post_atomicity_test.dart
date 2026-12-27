@Tags(['integration'])
library;

// Pins the server behaviour the single-POST engine relies on (G11): an upload
// sent as ONE chunk in chunk mode (`X-File-Chunk-Offset: 0`,
// `X-File-Total-Size: <bytes>`) is atomic — a cut upload leaves nothing at the
// final path and never destroys a file it overwrites — while a PLAIN POST cut
// mid-body leaves a partial file (the control case: if a future server
// changes that, this test says so).
//
// The cut needs a raw socket: an HTTP client cannot stop half-way through a
// body. Run like the other integration tests (`make e2e`).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:flutter_test/flutter_test.dart';

String get _baseUrl =>
    Platform.environment['FB_TEST_URL'] ?? 'http://localhost:8080';

void main() {
  late FileBrowserClient client;
  final raw = Dio();
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final workDir = '/qm_atomic_$stamp';
  String p(String name) => '$workDir/$name';

  setUpAll(() async {
    client = FileBrowserClient(baseUrl: _baseUrl);
    await client.login('admin', 'admin12345');
    client.setSource('files');
    await client.makeDirectory(workDir);
  });

  tearDownAll(() async {
    try {
      await client.delete(workDir);
    } catch (_) {/* already gone */}
  });

  /// POSTs [body] to [path] over a raw socket. In chunk mode it declares the
  /// body as one chunk of the whole file. With [cutAfter] it sends only that
  /// many body bytes, then closes the connection, and returns null; otherwise
  /// it returns the HTTP status.
  Future<int?> post(String path, List<int> body,
      {required bool override, bool chunkMode = true, int? cutAfter}) async {
    final uri = client.uploadUri(path, override: override);
    final socket = await Socket.connect(uri.host, uri.port);
    final head = [
      'POST ${uri.path}?${uri.query} HTTP/1.1',
      'Host: ${uri.host}:${uri.port}',
      ...client.authHeaders.entries.map((e) => '${e.key}: ${e.value}'),
      'Content-Type: application/octet-stream',
      'Content-Length: ${body.length}',
      if (chunkMode)
        ...FileBrowserClient.chunkModeHeaders(
                offset: 0,
                totalSize: body.length,
                // One stable session per path, the way a real retry reuses it.
                sessionId:
                    'atomic-${path.hashCode.toUnsigned(32).toRadixString(16)}')
            .entries
            .map((e) => '${e.key}: ${e.value}'),
      'Connection: close',
      '',
      '',
    ].join('\r\n');
    // The server may answer (e.g. 409) before it reads the body and then
    // reset the connection; keep what it answered and ignore the send error.
    final reply = <int>[];
    final closed = Completer<void>();
    void finish([Object? _]) {
      if (!closed.isCompleted) closed.complete();
    }

    socket.listen(reply.addAll, onError: finish, onDone: finish);
    unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
    socket.add(utf8.encode(head));
    if (cutAfter != null) {
      socket.add(body.sublist(0, cutAfter));
      await socket.flush();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      socket.destroy();
      // Give the server time to notice the cut and clean up.
      await Future<void>.delayed(const Duration(seconds: 1));
      return null;
    }
    // A refusal (409) comes on the headers alone, before the body; reading
    // it before sending the body avoids losing it to the reset that follows.
    await Future.any([
      closed.future,
      Future<void>.delayed(const Duration(milliseconds: 300)),
    ]);
    if (reply.isNotEmpty) {
      socket.destroy();
      return _status(reply);
    }
    try {
      socket.add(body);
      await socket.flush();
    } on Object {
      // Broken pipe after an early answer; the answer is read below.
    }
    await closed.future.timeout(const Duration(seconds: 30));
    socket.destroy();
    return _status(reply);
  }

  Future<Uint8List> download(String path) async {
    final resp = await raw.getUri<List<int>>(
      client.rawDownloadUri(path),
      options: Options(
          headers: client.authHeaders, responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(resp.data!);
  }

  final big = List<int>.generate(3000000, (i) => i % 253);
  final other = List<int>.generate(2000000, (i) => (i * 7) % 251);

  test('a one-chunk POST cut mid-body leaves nothing; the same POST then '
      'succeeds without override', () async {
    final file = p('cut_new.bin');
    await post(file, big, override: false, cutAfter: 1000000);
    expect(await client.resourceExists(file), isFalse);

    expect(await post(file, big, override: false), 200);
    expect(await download(file), big);
  });

  test('a cut one-chunk overwrite leaves the old file intact', () async {
    final file = p('cut_overwrite.bin');
    expect(await post(file, other, override: false), 200);

    await post(file, big, override: true, cutAfter: 1000000);

    expect(await download(file), other);
  });

  test('a complete one-chunk POST repeated without override is refused and '
      'the file is whole', () async {
    final file = p('twice.bin');
    expect(await post(file, other, override: false), 200);
    expect(await post(file, other, override: false), 409);
    expect(await download(file), other);
  });

  test('a one-chunk POST of 0 bytes creates an empty file', () async {
    final file = p('empty.bin');
    expect(await post(file, const [], override: false), 200);
    expect(await client.resourceExists(file), isTrue);
    expect(await download(file), isEmpty);
  });

  test('CONTROL: a plain POST cut mid-body leaves a partial file', () async {
    final file = p('plain_cut.bin');
    await post(file, big,
        override: false, chunkMode: false, cutAfter: 1000000);

    expect(await client.resourceExists(file), isTrue,
        reason: 'v1.4.0 writes a plain POST straight to the final path');
    final got = await download(file);
    expect(got.length, lessThan(big.length));
  });
}

/// The status code of a raw HTTP reply.
int _status(List<int> reply) =>
    int.parse(latin1.decode(reply).split('\r\n').first.split(' ')[1]);
