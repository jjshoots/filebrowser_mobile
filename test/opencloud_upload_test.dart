import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:filebrowser_mobile/src/api/opencloud_upload.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/mock_adapter.dart';

const _path = '/Team space/réport.txt';
const _parentPath = '/dav/spaces/space-id/Team%20space/';
const _destination = 'https://cloud.example${_parentPath}r%C3%A9port.txt';
const _location = '/data/tus/upload-id/test-signature';
const _session = 'recovery-session';
const _stage = '.ametsuyu-12345678-1234-4234-8234-123456789abc';
const _checkpoint = {
  'target': _destination,
  'session': _session,
  'totalSize': '6',
  'override': 'false',
  'stage': _stage,
  'location': 'https://cloud.example$_location',
};

OpenCloudUpload _upload(MockAdapter adapter, {String space = 'space-id'}) {
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  return OpenCloudUpload(
    dio,
    (path) => Uri.https('cloud.example', '/dav/spaces/$space$path'),
    () => {'Authorization': 'Basic test-auth'},
  );
}

ResponseBody _created([String location = _location]) =>
    MockAdapter.text('', status: 201, headers: {
      'location': [location]
    });

ResponseBody _patched(int offset) =>
    MockAdapter.text('', status: 204, headers: {
      'upload-offset': ['$offset']
    });

ResponseBody _head(int offset) => MockAdapter.text('', headers: {
      'upload-offset': ['$offset'],
      'upload-length': ['6'],
    });

void main() {
  test('waits for checkpoint persistence before sending the first patch',
      () async {
    final callbackStarted = Completer<void>();
    final saved = Completer<void>();
    final adapter = MockAdapter((request) => switch (request.method) {
          'POST' => _created(),
          'PATCH' => _patched(2),
          _ => throw StateError('Unexpected request'),
        });
    final upload = _upload(adapter);
    expect(upload.checkpoint(_path, session: _session), isNull);
    upload.watch(_path, session: _session, onCreated: () async {
      callbackStarted.complete();
      await saved.future;
    });
    final sending = upload.uploadChunk(_path,
        offset: 0,
        totalSize: 6,
        session: _session,
        bytes: Uint8List.fromList([1, 2]));
    await callbackStarted.future;
    try {
      expect(adapter.requests.map((request) => request.method), ['POST']);
      final post = adapter.requests.single;
      final metadata = post.headers['Upload-Metadata'] as String;
      final stage = utf8.decode(base64.decode(metadata.split(' ').last));
      expect(upload.checkpoint(_path, session: _session),
          {..._checkpoint, 'stage': stage});
      expect(upload.checkpoint(_path, session: 'other-session'), isNull);
    } finally {
      saved.complete();
    }
    await sending;
    expect(
        adapter.requests.map((request) => request.method), ['POST', 'PATCH']);
  });

  for (final committed in [0, 2]) {
    test('restores a serialized upload from offset $committed', () async {
      var acknowledged = 0;
      final adapter = MockAdapter((request) {
        switch (request.method) {
          case 'POST':
            return _created();
          case 'HEAD':
            return _head(acknowledged);
          case 'PATCH':
            expect(request.headers['Upload-Offset'], '$acknowledged');
            acknowledged += request.headers[Headers.contentLengthHeader] as int;
            return _patched(acknowledged);
          case 'MOVE':
            return MockAdapter.text('', status: 201);
          default:
            throw StateError('Unexpected request');
        }
      });
      final first = _upload(adapter);
      Map<String, String>? checkpoint;
      first.watch(_path, session: _session, onCreated: () async {
        checkpoint = first.checkpoint(_path, session: _session);
      });
      await first.uploadChunk(_path,
          offset: 0,
          totalSize: 6,
          session: _session,
          bytes: Uint8List.fromList([1, 2]));
      if (committed != 0) {
        await first.uploadChunk(_path,
            offset: 2,
            totalSize: 6,
            session: _session,
            bytes: Uint8List.fromList([3, 4]));
      }
      first.unwatch(_path, session: _session);
      final beforeRestore = adapter.requests.length;

      final serialized = jsonEncode(checkpoint);
      final restored = Map<String, String>.from(jsonDecode(serialized) as Map);
      final second = _upload(adapter);
      second.restore(_path,
          session: _session,
          offset: committed,
          totalSize: 6,
          override: false,
          checkpoint: restored);
      final bytes = Uint8List.fromList([1, 2, 3, 4, 5, 6]);
      await second.uploadChunk(_path,
          offset: committed,
          totalSize: 6,
          session: _session,
          bytes: Uint8List.sublistView(bytes, committed));

      final resumed = adapter.requests.skip(beforeRestore).toList();
      expect(
          resumed.map((request) => request.method), ['HEAD', 'PATCH', 'MOVE']);
      final [head, patch, move] = resumed;
      expect(head.uri.toString(), restored['location']);
      expect(patch.uri, head.uri);
      expect(patch.headers['Upload-Offset'], '${committed + 2}');
      expect(adapter.bodies[beforeRestore + 1], bytes.skip(committed + 2));
      expect(move.uri.pathSegments.last, restored['stage']);
      expect(move.headers['Destination'], _destination);
      expect(move.headers['Overwrite'], 'F');
      expect(second.checkpoint(_path, session: _session), isNull);
    });
  }

  test('skips chunks that HEAD reports as fully acknowledged', () async {
    final adapter = MockAdapter((request) => switch (request.method) {
          'HEAD' => _head(4),
          'PATCH' => _patched(6),
          'MOVE' => MockAdapter.text('', status: 201),
          _ => throw StateError('Unexpected request'),
        });
    final upload = _upload(adapter);
    upload.restore(_path,
        session: _session,
        offset: 0,
        totalSize: 6,
        override: false,
        checkpoint: _checkpoint);
    (int, int)? progress;
    await upload.uploadChunk(_path,
        offset: 0,
        totalSize: 6,
        session: _session,
        bytes: Uint8List.fromList([1, 2]),
        onSendProgress: (sent, total) => progress = (sent, total));
    expect(progress, (2, 2));
    await upload.uploadChunk(_path,
        offset: 2,
        totalSize: 6,
        session: _session,
        bytes: Uint8List.fromList([3, 4, 5, 6]));
    expect(adapter.requests.map((request) => request.method),
        ['HEAD', 'PATCH', 'MOVE']);
    expect(adapter.requests[1].headers['Upload-Offset'], '4');
    expect(adapter.bodies[1], [5, 6]);
  });

  test('discards only the recovered session and its staged file', () async {
    final adapter = MockAdapter((_) => MockAdapter.text('', status: 204));
    final upload = _upload(adapter);
    upload.restore(_path,
        session: _session,
        offset: 2,
        totalSize: 6,
        override: false,
        checkpoint: _checkpoint);
    await upload.discardUpload(_path, session: 'other-session');
    expect(adapter.requests, isEmpty);

    await upload.discardUpload(_path, session: _session);
    expect(adapter.requests.map((request) => request.method),
        ['DELETE', 'DELETE']);
    expect(adapter.requests.map((request) => request.uri.toString()), [
      'https://cloud.example$_location',
      'https://cloud.example$_parentPath$_stage',
    ]);
    expect(upload.checkpoint(_path, session: _session), isNull);
  });

  test('canceling a recovered overwrite keeps the destination intact',
      () async {
    final headStarted = Completer<void>();
    final reply = Completer<ResponseBody>();
    final adapter = MockAdapter((request) {
      switch (request.method) {
        case 'HEAD':
          headStarted.complete();
          return reply.future;
        case 'DELETE':
          return MockAdapter.text('', status: 204);
        default:
          throw StateError('Unexpected request');
      }
    });
    final upload = _upload(adapter);
    upload.restore(_path,
        session: _session,
        offset: 0,
        totalSize: 6,
        override: true,
        checkpoint: {
          ..._checkpoint,
          'stage': 'réport.txt',
          'override': 'true'
        });
    final token = CancelToken();
    final canceled = expectLater(
      upload.uploadChunk(_path,
          offset: 0,
          totalSize: 6,
          session: _session,
          override: true,
          bytes: Uint8List.fromList([1]),
          cancelToken: token),
      throwsA(isA<DioException>()
          .having((error) => error.type, 'type', DioExceptionType.cancel)),
    );
    await headStarted.future;
    token.cancel();
    await canceled;
    reply.complete(_head(0));
    expect(
        adapter.requests.map((request) => request.method), ['HEAD', 'DELETE']);
    expect(adapter.requests.every((request) => request.uri.path == _location),
        isTrue);
    expect(upload.checkpoint(_path, session: _session), isNull);
  });

  test('returns a retryable error for an expired restored upload', () async {
    final adapter = MockAdapter((request) => switch (request.method) {
          'HEAD' || 'DELETE' => MockAdapter.text('', status: 410),
          'POST' => _created('/data/tus/new-id/new-signature'),
          'PATCH' => _patched(6),
          'MOVE' => MockAdapter.text('', status: 201),
          _ => throw StateError('Unexpected request'),
        });
    final upload = _upload(adapter);
    upload.restore(_path,
        session: _session,
        offset: 0,
        totalSize: 6,
        override: false,
        checkpoint: _checkpoint);
    final bytes = Uint8List.fromList([1, 2, 3, 4, 5, 6]);
    await expectLater(
      upload.uploadChunk(_path,
          offset: 0, totalSize: 6, session: _session, bytes: bytes),
      throwsA(isA<DioException>()
          .having((error) => error.response?.statusCode, 'status', isNull)
          .having((error) => '$error', 'message',
              isNot(contains('test-signature')))),
    );
    expect(upload.checkpoint(_path, session: _session), isNull);
    await upload.uploadChunk(_path,
        offset: 0, totalSize: 6, session: _session, bytes: bytes);
    expect(adapter.requests.map((request) => request.method),
        ['HEAD', 'DELETE', 'DELETE', 'POST', 'PATCH', 'MOVE']);
    expect(adapter.requests[2].uri.pathSegments.last, _stage);
    expect(adapter.requests.last.uri.pathSegments.last, isNot(_stage));
    expect(adapter.requests.last.headers['Overwrite'], 'F');
  });

  test('rejects invalid checkpoints before issuing requests', () {
    final adapter = MockAdapter((_) => throw StateError('Unexpected request'));
    final upload = _upload(adapter);
    void restore(Map<String, String> checkpoint) => upload.restore(_path,
        session: _session,
        offset: 0,
        totalSize: 6,
        override: false,
        checkpoint: checkpoint);
    for (final changes in [
      {'target': 'https://cloud.example/dav/spaces/other/Team/report.txt'},
      {'target': 'https://cloud.example$_parentPath/different.txt'},
      {'session': 'other-session'},
      {'totalSize': '7'},
      {'override': 'true'},
      {'stage': 'réport.txt'},
      {'stage': '../$_stage'},
      {'stage': '$_stage\n'},
      {'stage': '$_stage%2fother'},
      {'location': 'https://other.example$_location'},
      {'location': 'http://cloud.example$_location'},
      {'location': 'https://cloud.example:444$_location'},
      {'location': 'https://user@cloud.example$_location'},
      {'location': _location},
      {'location': 'https://cloud.example/data/../data/tus/id/sig'},
      {'location': 'https://cloud.example/data/tus/id%2fother/sig'},
      {'location': 'https://cloud.example$_location?x=1'},
      {'location': 'https://cloud.example$_location#fragment'},
    ]) {
      expect(() => restore({..._checkpoint, ...changes}),
          throwsA(isA<FormatException>()));
    }
    expect(
      () => _upload(adapter, space: 'other-space').restore(_path,
          session: _session,
          offset: 0,
          totalSize: 6,
          override: false,
          checkpoint: _checkpoint),
      throwsA(isA<FormatException>()),
    );
    for (final path in ['/../report.txt', '/Team//report.txt', '/Team/']) {
      expect(
        () => upload.restore(path,
            session: _session,
            offset: 0,
            totalSize: 6,
            override: false,
            checkpoint: _checkpoint),
        throwsArgumentError,
      );
    }
    expect(adapter.requests, isEmpty);
    expect(upload.checkpoint(_path, session: _session), isNull);
  });

  test('publishes a staged upload after the final chunk', () async {
    final responses = [
      _created(),
      _patched(3),
      _patched(5),
      MockAdapter.text('', status: 201),
    ].iterator;
    final adapter = MockAdapter((_) {
      expect(responses.moveNext(), isTrue);
      return responses.current;
    });
    final upload = _upload(adapter);

    await upload.uploadChunk(_path,
        offset: 0, totalSize: 5, bytes: Uint8List.fromList([1, 2, 3]));
    expect(
        adapter.requests.map((request) => request.method), ['POST', 'PATCH']);
    await upload.uploadChunk(_path,
        offset: 3, totalSize: 5, bytes: Uint8List.fromList([4, 5]));

    final [post, first, last, move] = adapter.requests;
    expect(post.uri.toString(), 'https://cloud.example$_parentPath');
    expect(post.headers['Tus-Resumable'], '1.0.0');
    expect(post.headers['Upload-Length'], '5');
    final metadata = (post.headers['Upload-Metadata'] as String).split(' ');
    expect(metadata[0], 'filename');
    final stagedName = utf8.decode(base64.decode(metadata[1]));
    expect(stagedName, matches(r'^\.ametsuyu-[0-9a-f-]{36}$'));
    expect(first.uri.toString(), 'https://cloud.example$_location');
    expect(last.uri, first.uri);
    expect(first.method, 'PATCH');
    expect(last.method, 'PATCH');
    expect(first.contentType, 'application/offset+octet-stream');
    expect(first.headers['Tus-Resumable'], '1.0.0');
    expect(first.headers['Authorization'], 'Basic test-auth');
    expect(first.followRedirects, isFalse);
    expect(first.headers['Upload-Offset'], '0');
    expect(last.headers['Upload-Offset'], '3');
    expect(adapter.bodies[1], [1, 2, 3]);
    expect(adapter.bodies[2], [4, 5]);
    expect(move.method, 'MOVE');
    expect(move.uri.toString(), 'https://cloud.example$_parentPath$stagedName');
    expect(move.headers['Destination'], _destination);
    expect(move.headers['Overwrite'], 'F');
  });

  test('creates an empty file when OpenCloud omits Location', () async {
    final adapter = MockAdapter((_) => MockAdapter.text('', status: 201));

    await _upload(adapter).uploadChunk(
      _path,
      offset: 0,
      totalSize: 0,
      bytes: Uint8List(0),
    );

    final [post, move] = adapter.requests;
    expect(post.method, 'POST');
    expect(post.headers['Upload-Length'], '0');
    expect(adapter.bodies.first, isEmpty);
    expect(move.method, 'MOVE');
    expect(move.headers['Destination'], _destination);
    expect(move.headers['Overwrite'], 'F');
  });

  test('removes only the staged file after a destination conflict', () async {
    final adapter = MockAdapter((request) => switch (request.method) {
          'POST' => _created(),
          'PATCH' => _patched(1),
          'MOVE' => MockAdapter.text('', status: 412),
          'DELETE' => MockAdapter.text('', status: 204),
          _ => throw StateError('Unexpected request'),
        });

    await expectLater(
      _upload(adapter).uploadChunk(_path,
          offset: 0, totalSize: 1, bytes: Uint8List.fromList([1])),
      throwsA(isA<DioException>()
          .having((error) => error.response?.statusCode, 'status', 412)),
    );

    final [post, _, move, cleanup] = adapter.requests;
    final metadata = post.headers['Upload-Metadata'] as String;
    final stagedName = utf8.decode(base64.decode(metadata.split(' ').last));
    expect(move.uri.toString(), 'https://cloud.example$_parentPath$stagedName');
    expect(move.headers['Destination'], _destination);
    expect(move.headers['Overwrite'], 'F');
    expect(cleanup.method, 'DELETE');
    expect(cleanup.uri, move.uri);
  });

  test('retries a pending MOVE without replaying the upload body', () async {
    var moves = 0;
    final adapter = MockAdapter((r) => switch (r.method) {
          'POST' => _created(),
          'PATCH' => _patched(1),
          'MOVE' => MockAdapter.text('', status: ++moves == 1 ? 425 : 201),
          _ => throw StateError('Unexpected request'),
        });
    await _upload(adapter)
        .uploadChunk(_path, offset: 0, totalSize: 1, bytes: Uint8List(1));
    expect(adapter.requests.map((r) => r.method),
        ['POST', 'PATCH', 'MOVE', 'MOVE']);
    expect(adapter.requests.last.headers['Overwrite'], 'F');
  });

  test('allows a retry when OpenCloud returns Too Early', () async {
    final adapter = MockAdapter((request) => switch (request.method) {
          'POST' => _created(),
          'PATCH' => _patched(1),
          'MOVE' => MockAdapter.text('', status: 425),
          'DELETE' => MockAdapter.text('', status: 204),
          _ => throw StateError('Unexpected request'),
        });

    await expectLater(
      _upload(adapter).uploadChunk(_path,
          offset: 0, totalSize: 1, bytes: Uint8List.fromList([1])),
      throwsA(isA<DioException>()
          .having((error) => error.response?.statusCode, 'status', isNull)),
    );

    expect(adapter.requests.last.method, 'DELETE');
    expect(adapter.requests.last.uri, adapter.requests[2].uri);
  });

  test('resumes from bytes OpenCloud receives during a paused chunk', () async {
    final inFlight = Completer<void>();
    final interrupted = Completer<ResponseBody>();
    final adapter = MockAdapter((request) => switch (request.method) {
          'POST' => _created('https://cloud.example$_location'),
          'PATCH' => switch (request.headers['Upload-Offset']) {
              '0' => _patched(2),
              '2' => (() {
                  inFlight.complete();
                  return interrupted.future;
                })(),
              '4' => _patched(6),
              _ => throw StateError('Unexpected upload offset'),
            },
          'HEAD' => MockAdapter.text('', headers: {
              'upload-offset': ['4'],
              'upload-length': ['6'],
            }),
          'MOVE' => MockAdapter.text('', status: 201),
          _ => throw StateError('Unexpected request'),
        });
    final upload = _upload(adapter);
    const session = 'paused-session';
    final bytes = Uint8List.fromList([3, 4, 5, 6]);
    await upload.uploadChunk(_path,
        offset: 0,
        totalSize: 6,
        session: session,
        bytes: Uint8List.fromList([1, 2]));

    final token = CancelToken();
    final canceled = expectLater(
      upload.uploadChunk(_path,
          offset: 2,
          totalSize: 6,
          session: session,
          bytes: bytes,
          cancelToken: token),
      throwsA(isA<DioException>()
          .having((error) => error.type, 'type', DioExceptionType.cancel)),
    );
    await inFlight.future;
    await upload.pauseUpload(_path, session: session);
    token.cancel();
    await canceled;
    expect(token.requestOptions?.uri.path, isNot(_location));
    interrupted.complete(_patched(4));

    (int, int)? progress;
    await upload.uploadChunk(_path,
        offset: 2,
        totalSize: 6,
        session: session,
        bytes: bytes,
        onSendProgress: (sent, total) => progress = (sent, total));

    expect(adapter.requests.map((request) => request.method),
        ['POST', 'PATCH', 'PATCH', 'HEAD', 'PATCH', 'MOVE']);
    expect(
        adapter.requests[3].uri.toString(), 'https://cloud.example$_location');
    expect(adapter.bodies[4], [5, 6]);
    expect(progress, (4, 4));
  });

  test('a retry from zero discards its old upload and picks a new stage',
      () async {
    var creates = 0;
    final adapter = MockAdapter((request) => switch (request.method) {
          'POST' => _created('/data/tus/upload-${++creates}/test-signature'),
          'PATCH' => _patched(1),
          'MOVE' => MockAdapter.text('', status: 201),
          'DELETE' => MockAdapter.text('', status: 204),
          _ => throw StateError('Unexpected request'),
        });
    final upload = _upload(adapter);
    const session = 'retry-session';

    await upload.uploadChunk(_path,
        offset: 0,
        totalSize: 2,
        session: session,
        bytes: Uint8List.fromList([1]));
    await upload.pauseUpload(_path, session: session);
    await upload.uploadChunk(_path,
        offset: 0,
        totalSize: 1,
        session: session,
        bytes: Uint8List.fromList([2]));

    expect(adapter.requests.map((request) => request.method),
        ['POST', 'PATCH', 'DELETE', 'DELETE', 'POST', 'PATCH', 'MOVE']);
    expect(adapter.requests[2].uri, adapter.requests[1].uri);
    expect(adapter.requests[3].uri.toString(),
        startsWith('https://cloud.example$_parentPath.ametsuyu-'));
    expect(adapter.requests[3].uri, isNot(adapter.requests.last.uri));
    expect(adapter.bodies[5], [2]);
  });

  test('canceling a paused upload removes its session and staged file',
      () async {
    final adapter = MockAdapter((request) => switch (request.method) {
          'POST' => _created(),
          'PATCH' => _patched(1),
          'DELETE' => MockAdapter.text('', status: 204),
          _ => throw StateError('Unexpected request'),
        });
    final upload = _upload(adapter);
    final bytes = Uint8List.fromList([1]);
    await upload.uploadChunk(_path,
        offset: 0, totalSize: 2, bytes: bytes, session: 'paused');
    await upload.pauseUpload(_path, session: 'paused');
    await upload.discardUpload(_path, session: 'paused');
    await expectLater(
        upload.uploadChunk(_path,
            offset: 1, totalSize: 2, bytes: bytes, session: 'paused'),
        throwsA(isA<DioException>()));
    expect(adapter.requests.map((request) => request.method),
        ['POST', 'PATCH', 'DELETE', 'DELETE']);
  });

  test('an expired upload offset lets the transfer retry from zero', () async {
    final adapter = MockAdapter((request) => switch (request.method) {
          'POST' => _created(),
          'PATCH' => _patched(1),
          'HEAD' || 'DELETE' => MockAdapter.text('', status: 404),
          _ => throw StateError('Unexpected request'),
        });
    final upload = _upload(adapter);
    final bytes = Uint8List.fromList([1]);
    await upload.uploadChunk(_path, offset: 0, totalSize: 2, bytes: bytes);
    await upload.pauseUpload(_path);

    await expectLater(
      upload.uploadChunk(_path, offset: 1, totalSize: 2, bytes: bytes),
      throwsA(isA<DioException>()
          .having((error) => error.response?.statusCode, 'status', isNull)),
    );

    expect(adapter.requests.map((request) => request.method),
        ['POST', 'PATCH', 'HEAD', 'DELETE', 'DELETE']);
  });

  test('a retry waits for cleanup of the canceled chunk in its session',
      () async {
    final patchStarted = Completer<void>();
    final patchReply = Completer<ResponseBody>();
    var creates = 0;
    final adapter = MockAdapter((request) {
      switch (request.method) {
        case 'POST':
          return _created('/data/tus/upload-${++creates}/test-signature');
        case 'PATCH':
          if (creates == 1) {
            patchStarted.complete();
            return patchReply.future;
          }
          return _patched(1);
        case 'DELETE':
          return MockAdapter.text('', status: 204);
        case 'MOVE':
          return MockAdapter.text('', status: 201);
        default:
          throw StateError('Unexpected request');
      }
    });
    final upload = _upload(adapter);
    final token = CancelToken();
    final bytes = Uint8List.fromList([1]);
    final canceled = expectLater(
      upload.uploadChunk(_path,
          offset: 0, totalSize: 1, bytes: bytes, cancelToken: token),
      throwsA(isA<DioException>()
          .having((error) => error.type, 'type', DioExceptionType.cancel)),
    );
    await patchStarted.future;
    token.cancel();
    final retry =
        upload.uploadChunk(_path, offset: 0, totalSize: 1, bytes: bytes);
    await canceled;
    patchReply.complete(_patched(0));
    await retry;

    expect(adapter.requests.map((request) => request.method),
        ['POST', 'PATCH', 'DELETE', 'DELETE', 'POST', 'PATCH', 'MOVE']);
    expect(adapter.requests[2].uri, adapter.requests[1].uri);
    expect(adapter.requests[3].uri, isNot(adapter.requests.last.uri));
  });

  test('rejects upload locations outside the same-origin tus endpoint',
      () async {
    for (final location in [
      'https://other.example$_location',
      'http://cloud.example$_location',
      'https://cloud.example:444$_location',
      'https://user@cloud.example$_location',
      '/dav/spaces/upload-id/test-signature',
      '/data/tus/upload-id/test%2Fsignature',
      '$_location?query=1',
      '$_location#fragment',
    ]) {
      final adapter = MockAdapter((request) => switch (request.method) {
            'POST' => _created(location),
            'DELETE' => MockAdapter.text('', status: 404),
            _ => throw StateError('Unexpected request'),
          });
      await expectLater(
        _upload(adapter).uploadChunk(_path,
            offset: 0, totalSize: 1, bytes: Uint8List.fromList([1])),
        throwsA(isA<FormatException>()
            .having((error) => error.source, 'source', isNull)),
      );
      expect(adapter.requests.map((request) => request.method),
          ['POST', 'DELETE']);
      expect(adapter.requests.last.uri.host, 'cloud.example');
    }
  });

  test('rejects an incorrect PATCH offset and cleans up the upload', () async {
    final adapter = MockAdapter((request) => switch (request.method) {
          'POST' => _created(),
          'PATCH' => _patched(0),
          'DELETE' => MockAdapter.text('', status: 204),
          _ => throw StateError('Unexpected request'),
        });

    await expectLater(
      _upload(adapter).uploadChunk(_path,
          offset: 0, totalSize: 1, bytes: Uint8List.fromList([1])),
      throwsA(isA<DioException>()),
    );

    expect(adapter.requests.map((request) => request.method),
        ['POST', 'PATCH', 'DELETE', 'DELETE']);
    expect(adapter.requests[2].uri, adapter.requests[1].uri);
    expect(adapter.requests[3].uri.toString(),
        startsWith('https://cloud.example$_parentPath.ametsuyu-'));
  });

  test('preserves error status without exposing signed upload URLs', () async {
    final adapter = MockAdapter((request) => switch (request.method) {
          'POST' => _created(),
          'PATCH' => MockAdapter.text(_location, status: 503, headers: {
              'location': ['https://cloud.example$_location'],
            }),
          'DELETE' => MockAdapter.text('', status: 204),
          _ => throw StateError('Unexpected request'),
        });

    await expectLater(
      _upload(adapter).uploadChunk(_path,
          offset: 0, totalSize: 1, bytes: Uint8List.fromList([1])),
      throwsA(isA<DioException>()
          .having((error) => error.response?.statusCode, 'status', 503)
          .having((error) => error.requestOptions.path, 'path', isEmpty)
          .having((error) => error.requestOptions.headers, 'headers', isEmpty)
          .having((error) => error.response?.headers['location'], 'Location',
              isNull)
          .having((error) => error.response?.data, 'body', isNull)
          .having((error) => '$error', 'message',
              isNot(contains('test-signature')))),
    );
  });

  test('uses the original Unicode filename for an explicit overwrite',
      () async {
    final adapter = MockAdapter((request) => switch (request.method) {
          'POST' => _created(),
          'PATCH' => _patched(1),
          _ => throw StateError('Unexpected request'),
        });

    await _upload(adapter).uploadChunk(_path,
        offset: 0,
        totalSize: 1,
        override: true,
        bytes: Uint8List.fromList([1]));

    expect(
        adapter.requests.map((request) => request.method), ['POST', 'PATCH']);
    expect(adapter.requests.first.headers['Upload-Metadata'],
        'filename csOpcG9ydC50eHQ=');
  });

  test('serializes publication when two clients upload to the same path',
      () async {
    final moveStarted = Completer<void>();
    final releaseMove = Completer<void>();
    var creates = 0;
    var moves = 0;
    var published = false;
    final adapter = MockAdapter((request) async {
      switch (request.method) {
        case 'POST':
          return _created('/data/tus/upload-${++creates}/test-signature');
        case 'PATCH':
          return _patched(
              int.parse(request.headers['Upload-Offset'] as String) + 1);
        case 'MOVE':
          if (++moves == 1) {
            moveStarted.complete();
            await releaseMove.future;
            published = true;
            return MockAdapter.text('', status: 201);
          }
          return MockAdapter.text('', status: published ? 412 : 201);
        case 'DELETE':
          return MockAdapter.text('', status: 204);
        default:
          throw StateError('Unexpected request');
      }
    });
    final first = _upload(adapter);
    final second = _upload(adapter);
    final bytes = Uint8List.fromList([1]);
    await first.uploadChunk(_path, offset: 0, totalSize: 2, bytes: bytes);
    await second.uploadChunk(_path, offset: 0, totalSize: 2, bytes: bytes);

    final winningUpload =
        first.uploadChunk(_path, offset: 1, totalSize: 2, bytes: bytes);
    await moveStarted.future;
    final conflictingUpload = expectLater(
      second.uploadChunk(_path, offset: 1, totalSize: 2, bytes: bytes),
      throwsA(isA<DioException>()
          .having((error) => error.response?.statusCode, 'status', 412)),
    );
    for (var turn = 0; turn < 20 && moves == 1; turn++) {
      await Future<void>.delayed(Duration.zero);
    }
    final movesBeforeRelease = moves;
    releaseMove.complete();
    await winningUpload;
    await conflictingUpload;

    expect(movesBeforeRelease, 1);
    expect(moves, 2);
  });
}
