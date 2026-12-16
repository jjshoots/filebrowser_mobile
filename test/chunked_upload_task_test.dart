import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/data/local_tree.dart';
import 'package:filebrowser_mobile/src/transfers/chunked_upload_task.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_record.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_local_tree.dart';
import 'support/mock_adapter.dart';

// A JWT-shaped token whose payload decodes; the client only reads exp/perms.
const _jwt =
    'eyJhbGciOiJIUzI1NiJ9.'
    'eyJleHAiOjk5OTk5OTk5OTksInVzZXJuYW1lIjoidCJ9.'
    'sig';

FileBrowserClient _client(MockAdapter adapter) {
  final c = FileBrowserClient(baseUrl: 'https://s.example', adapter: adapter);
  c.adoptToken(_jwt);
  c.setSource('files');
  return c;
}

/// Writes [bytes] to a temp file the task can read; cleaned up by addTearDown.
Future<String> _tempFile(List<int> bytes) async {
  final dir = await Directory.systemTemp.createTemp('chunked_test');
  addTearDown(() => dir.delete(recursive: true));
  final f = File('${dir.path}/big.bin');
  await f.writeAsBytes(bytes);
  return f.path;
}

ChunkedUploadTask _task(
  FileBrowserClient client,
  String localPath, {
  int chunkSize = 10,
  bool override = false,
  int maxAttempts = 3,
}) =>
    _readerTask(client, FileChunkReader(localPath),
        chunkSize: chunkSize, override: override, maxAttempts: maxAttempts);

ChunkedUploadTask _readerTask(
  FileBrowserClient client,
  ChunkReader reader, {
  int chunkSize = 10,
  bool override = false,
  int maxAttempts = 3,
  Duration retryBaseDelay = const Duration(milliseconds: 1),
  String remotePath = '/dest/big.bin',
}) =>
    ChunkedUploadTask(
      client: client,
      remotePath: remotePath,
      reader: reader,
      id: 'c1',
      override: override,
      chunkSize: chunkSize,
      maxAttempts: maxAttempts,
      retryBaseDelay: retryBaseDelay,
    );

final _uri = Uri.parse('content://tree/doc/big.bin');

/// An in-memory reader over [tree]'s file at [_uri].
ChunkReader _memReader(FakeLocalTree tree) => UriChunkReader(tree, _uri);

/// Yields to the event loop until [done] holds (or fails the test).
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 1000 && !done(); i++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(done(), isTrue, reason: 'condition not reached');
}

bool _isChunk(RequestOptions r) => r.headers.containsKey('X-File-Chunk-Offset');

bool _isMkdir(RequestOptions r) => r.uri.queryParameters['isDir'] == 'true';

List<String?> _offsets(MockAdapter adapter) => adapter.requests
    .where(_isChunk)
    .map((r) => r.headers['X-File-Chunk-Offset'] as String?)
    .toList();

/// The chunk requests with their bodies, in order (folder creation and pause
/// signals left out).
List<(RequestOptions, Uint8List)> _chunks(MockAdapter adapter) => [
      for (final (i, r) in adapter.requests.indexed)
        if (_isChunk(r)) (r, adapter.bodies[i]),
    ];

/// Every request in order: `mkdir <path>` for a folder creation, or the
/// chunk offset.
List<String> _trace(MockAdapter adapter) => [
      for (final r in adapter.requests)
        if (_isMkdir(r))
          'mkdir ${r.uri.queryParameters['path']}'
        else if (_isChunk(r))
          '${r.headers['X-File-Chunk-Offset']}',
    ];

/// Answers chunk requests with [chunkStatus] (by chunk number, from 1) and
/// everything else (folder creation, pause) with 200.
MockAdapter _chunkAdapter(int Function(int chunk) chunkStatus) {
  var chunks = 0;
  return MockAdapter((r) => _isChunk(r)
      ? MockAdapter.json({}, status: chunkStatus(++chunks))
      : MockAdapter.json({}));
}

void main() {
  test('uploads sequential chunks with offset/total headers and completes',
      () async {
    final adapter = MockAdapter((_) => MockAdapter.json({}));
    final client = _client(adapter);
    final path = await _tempFile(List.generate(25, (i) => i));

    final task = _task(client, path, chunkSize: 10);
    final statuses = <TransferStatus>[];
    final sub = task.updates.listen((r) => statuses.add(r.status));
    await task.start();
    await sub.cancel();

    // The parent folder is made sure of first, then the three chunks.
    expect(_trace(adapter), ['mkdir /dest', '0', '10', '20']);
    final chunks = _chunks(adapter);
    for (final (i, expected) in const [(0, 10), (10, 10), (20, 5)].indexed) {
      final (req, body) = chunks[i];
      expect(req.headers['X-File-Chunk-Offset'], '${expected.$1}');
      expect(req.headers['X-File-Total-Size'], '25');
      expect(req.uri.queryParameters['path'], '/dest/big.bin');
      expect(req.uri.queryParameters['source'], 'files');
      expect(body, hasLength(expected.$2));
    }
    // Chunk bodies carry the right slices.
    expect(chunks[1].$2.first, 10);
    expect(chunks[2].$2.last, 24);
    expect(statuses.last, TransferStatus.complete);
    expect(task.snapshot.progress, 1.0);
  });

  test('reuse one session across chunks and retries for each upload', () async {
    final adapter = _chunkAdapter((n) => n == 2 ? 500 : 200);
    final client = _client(adapter);
    final path = await _tempFile(List.filled(15, 7));
    for (var i = 0; i < 2; i++) {
      final task = _task(client, path, chunkSize: 10);
      addTearDown(task.dispose);
      await task.start();
      expect(task.snapshot.isComplete, isTrue);
    }
    final sessions = _chunks(adapter)
        .map((r) => r.$1.headers['X-File-Upload-Session'])
        .toList();
    expect(sessions, hasLength(6));
    expect(sessions.first, isNotEmpty);
    expect(sessions.take(4).toSet(), hasLength(1));
    expect(sessions.skip(4).toSet(), hasLength(1));
    expect(sessions.first, isNot(sessions.last));
  });

  test('a 409 conflict fails immediately without retrying', () async {
    final adapter = _chunkAdapter((_) => 409);
    final client = _client(adapter);
    final path = await _tempFile(List.filled(15, 1));

    final task = _task(client, path, chunkSize: 10);
    await task.start();

    expect(_trace(adapter), ['mkdir /dest', '0']); // no second attempt
    expect(task.snapshot.status, TransferStatus.failed);
  });

  test('a transient 500 restarts from offset 0 and then succeeds', () async {
    // Fail the second chunk of the first attempt; succeed afterwards.
    final adapter = _chunkAdapter((n) => n == 2 ? 500 : 200);
    final client = _client(adapter);
    final path = await _tempFile(List.filled(15, 7));

    final task = _task(client, path, chunkSize: 10);
    final statuses = <TransferStatus>[];
    final sub = task.updates.listen((r) => statuses.add(r.status));
    await task.start();
    await sub.cancel();

    // Attempt 1: offsets 0, 10 (fails). Attempt 2 restarts from 0, so it
    // makes sure of the folder again.
    expect(_trace(adapter),
        ['mkdir /dest', '0', '10', 'mkdir /dest', '0', '10']);
    expect(statuses, contains(TransferStatus.retrying));
    expect(task.snapshot.status, TransferStatus.complete);
  });

  test('exhausting maxAttempts settles to failed', () async {
    final adapter = _chunkAdapter((_) => 500);
    final client = _client(adapter);
    final path = await _tempFile(List.filled(15, 7));

    final task = _task(client, path, chunkSize: 10, maxAttempts: 3);
    await task.start();

    // 3 attempts, each dying on its first chunk.
    expect(_offsets(adapter), ['0', '0', '0']);
    expect(task.snapshot.status, TransferStatus.failed);
  });

  test('pause between chunks parks the task; resume continues from offset',
      () async {
    final adapter = MockAdapter((_) => MockAdapter.json({}));
    final client = _client(adapter);
    final path = await _tempFile(List.filled(30, 3));

    final task = _task(client, path, chunkSize: 10);
    // Pause as soon as the first chunk is committed.
    Future<void>? pauseFuture;
    late StreamSubscription<ChunkedUploadRecord> sub;
    sub = task.updates.listen((r) {
      if (pauseFuture == null &&
          r.status == TransferStatus.running &&
          r.progress > 0) {
        pauseFuture = task.pause();
        unawaited(sub.cancel());
      }
    });
    await task.start();
    await pauseFuture;

    expect(task.snapshot.status, TransferStatus.paused);
    final sentBeforeResume = adapter.requests
        .where((r) => r.headers.containsKey('X-File-Chunk-Offset'))
        .length;
    expect(sentBeforeResume, lessThan(3));
    // The graceful-pause signal went out.
    expect(
        adapter.requests.any((r) => r.path.contains('/resources/pause')), isTrue);

    await task.resume();
    expect(task.snapshot.status, TransferStatus.complete);
    final offsets = adapter.requests
        .where((r) => r.headers.containsKey('X-File-Chunk-Offset'))
        .map((r) => r.headers['X-File-Chunk-Offset'])
        .toList();
    expect(offsets, ['0', '10', '20']); // no chunk repeated, none skipped
    // Resuming at offset > 0 does not ask for the folder again.
    expect(adapter.requests.where(_isMkdir), hasLength(1));
  });

  test('cancel settles to canceled and stops sending', () async {
    final adapter = MockAdapter((_) => MockAdapter.json({}));
    final client = _client(adapter);
    final path = await _tempFile(List.filled(30, 3));

    final task = _task(client, path, chunkSize: 10);
    late StreamSubscription<ChunkedUploadRecord> sub;
    sub = task.updates.listen((r) {
      if (r.status == TransferStatus.running && r.progress > 0) {
        task.cancel();
        unawaited(sub.cancel());
      }
    });
    await task.start();

    expect(task.snapshot.status, TransferStatus.canceled);
    expect(task.snapshot.canRetry, isTrue);
    expect(_offsets(adapter).length, lessThan(3));
  });

  test('a vanished local file fails cleanly', () async {
    final adapter = MockAdapter((_) => MockAdapter.json({}));
    final client = _client(adapter);

    final task = _task(client, '/nonexistent/nope.bin');
    await task.start();

    expect(task.snapshot.status, TransferStatus.failed);
    expect(adapter.requests, isEmpty);
  });

  test('override is carried on every chunk', () async {
    final adapter = MockAdapter((_) => MockAdapter.json({}));
    final client = _client(adapter);
    final path = await _tempFile(List.filled(15, 1));

    final task = _task(client, path, chunkSize: 10, override: true);
    await task.start();

    final chunks = _chunks(adapter);
    expect(chunks, isNotEmpty);
    for (final (req, _) in chunks) {
      expect(req.uri.queryParameters['override'], 'true');
    }
  });

  test('a failed upload restarts from offset 0 on start() (FileChunkReader)',
      () async {
    final adapter = _chunkAdapter((n) => n == 1 ? 409 : 200);
    final client = _client(adapter);
    final path = await _tempFile(List.filled(15, 2));

    final task = _task(client, path, chunkSize: 10);
    await task.start();
    expect(task.snapshot.status, TransferStatus.failed);

    await task.start();
    expect(task.snapshot.status, TransferStatus.complete);
    // The manual Retry restarts from 0, so it makes sure of the folder again.
    expect(_trace(adapter), ['mkdir /dest', '0', 'mkdir /dest', '0', '10']);
  });

  group('with an in-memory reader', () {
    test('a reader that throws fails the task and sends nothing', () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)})
        ..readError = const LocalTreeException('denied');

      final task = _readerTask(_client(adapter), _memReader(tree));
      await task.start();

      expect(task.snapshot.status, TransferStatus.failed);
      expect(adapter.requests, isEmpty);
    });

    test('a reader throwing a non-IO exception fails the task, from length() '
        'and from read()', () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final reader = _ThrowingReader()..lengthThrows = true;

      final task = _readerTask(_client(adapter), reader);
      await task.start();
      expect(task.snapshot.status, TransferStatus.failed);

      reader.lengthThrows = false; // now only read() throws
      await task.start();
      expect(task.snapshot.status, TransferStatus.failed);
      expect(adapter.requests, isEmpty);
    });

    test('a source whose length cannot be read fails the task', () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(); // no file at _uri: size() throws

      final task = _readerTask(_client(adapter), _memReader(tree));
      await task.start();

      expect(task.snapshot.status, TransferStatus.failed);
      expect(adapter.requests, isEmpty);
    });

    test('a short chunk fails the task without a retry', () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)})
        ..shortBy = 1;

      final task = _readerTask(_client(adapter), _memReader(tree));
      final statuses = <TransferStatus>[];
      final sub = task.updates.listen((r) => statuses.add(r.status));
      await task.start();
      await sub.cancel();

      expect(task.snapshot.status, TransferStatus.failed);
      expect(statuses, isNot(contains(TransferStatus.retrying)));
      expect(adapter.requests, isEmpty);
    });

    test('cancel during a slow read that then throws stays canceled, once',
        () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)})
        ..holdReads = true;

      final task = _readerTask(_client(adapter), _memReader(tree));
      final statuses = <TransferStatus>[];
      final sub = task.updates.listen((r) => statuses.add(r.status));
      final run = task.start();
      await _until(() => tree.heldReads.length == 1);
      task.cancel();
      tree.heldReads.single.completeError(const LocalTreeException('gone'));
      await run;
      await sub.cancel();

      expect(task.snapshot.status, TransferStatus.canceled);
      expect(statuses.where((s) => s == TransferStatus.canceled), hasLength(1));
      expect(statuses, isNot(contains(TransferStatus.failed)));
      expect(adapter.requests, isEmpty);
    });

    test('cancel during the backoff wait stays canceled, emitted once',
        () async {
      final adapter = _chunkAdapter((_) => 500);
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)});

      final task = _readerTask(_client(adapter), _memReader(tree),
          retryBaseDelay: const Duration(milliseconds: 50));
      final statuses = <TransferStatus>[];
      final sub = task.updates.listen((r) {
        statuses.add(r.status);
        if (r.status == TransferStatus.retrying && statuses.length < 10) {
          task.cancel();
        }
      });
      await task.start();
      // Outlast the backoff the cancelled run was waiting in.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await sub.cancel();

      expect(task.snapshot.status, TransferStatus.canceled);
      expect(statuses.where((s) => s == TransferStatus.canceled), hasLength(1));
      expect(statuses.last, TransferStatus.canceled);
      expect(_trace(adapter), ['mkdir /dest', '0']); // no restart after the wait
    });

    test('pause during a slow read that then throws parks as paused',
        () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)})
        ..holdReads = true;

      final task = _readerTask(_client(adapter), _memReader(tree));
      final run = task.start();
      await _until(() => tree.heldReads.length == 1);
      final pausing = task.pause();
      tree.heldReads.single.completeError(const LocalTreeException('gone'));
      await run;
      await pausing;

      expect(task.snapshot.status, TransferStatus.paused);
      expect(_offsets(adapter), isEmpty);
    });

    test('pause during a slow length() that then throws fails, not paused',
        () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)})
        ..holdSizes = true;

      final task = _readerTask(_client(adapter), _memReader(tree));
      final run = task.start();
      await _until(() => tree.heldSizes.length == 1);
      final pausing = task.pause();
      tree.heldSizes.single.completeError(const LocalTreeException('gone'));
      await run;
      await pausing;

      expect(task.snapshot.status, TransferStatus.failed);
      expect(_offsets(adapter), isEmpty);
    });

    test('pause during a slow read that comes back short parks as paused',
        () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)})
        ..holdReads = true
        ..shortBy = 1;

      final task = _readerTask(_client(adapter), _memReader(tree));
      final run = task.start();
      await _until(() => tree.heldReads.length == 1);
      final pausing = task.pause();
      tree.heldReads.single.complete();
      await run;
      await pausing;

      expect(task.snapshot.status, TransferStatus.paused);
      expect(_offsets(adapter), isEmpty);
    });

    test('cancel during a slow read sends nothing after the read', () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)})
        ..holdReads = true;

      final task = _readerTask(_client(adapter), _memReader(tree));
      final run = task.start();
      await _until(() => tree.heldReads.length == 1);
      task.cancel();
      tree.heldReads.single.complete();
      await run;

      expect(task.snapshot.status, TransferStatus.canceled);
      expect(adapter.requests, isEmpty);
    });

    test('cancel then start() during a slow read: exactly one loop sends',
        () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)})
        ..holdReads = true;

      final task = _readerTask(_client(adapter), _memReader(tree));
      final first = task.start();
      await _until(() => tree.heldReads.length == 1);
      task.cancel();
      final second = task.start();
      await _until(() => tree.heldReads.length == 2);
      // Let the superseded read return first, then the live one; later reads
      // pass straight through.
      tree.holdReads = false;
      tree.heldReads[0].complete();
      await Future<void>.delayed(Duration.zero);
      tree.heldReads[1].complete();
      await Future.wait([first, second]);

      expect(_offsets(adapter), ['0', '10']);
      expect(task.snapshot.status, TransferStatus.complete);
    });

    test('cancel then start() during a slow length(): exactly one loop sends',
        () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)})
        ..holdSizes = true;

      final task = _readerTask(_client(adapter), _memReader(tree));
      final first = task.start(); // measures 15 bytes, then waits
      await _until(() => tree.heldSizes.length == 1);
      task.cancel();
      tree.files[_uri] = Uint8List.fromList(List.filled(25, 2));
      final second = task.start(); // measures 25 bytes, then waits
      await _until(() => tree.heldSizes.length == 2);
      // The live run measures first and starts sending; the stale run's
      // answer (15) then arrives and must not overwrite the live total.
      tree.heldSizes[1].complete();
      tree.heldSizes[0].complete();
      await Future.wait([first, second]);

      expect(_offsets(adapter), ['0', '10', '20']);
      expect(_chunks(adapter).map((c) => c.$1.headers['X-File-Total-Size']).toSet(),
          {'25'});
      expect(task.snapshot.status, TransferStatus.complete);
    });

    test('a stale run whose read throws does not fail the live run',
        () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)})
        ..holdReads = true;

      final task = _readerTask(_client(adapter), _memReader(tree));
      final first = task.start();
      await _until(() => tree.heldReads.length == 1);
      task.cancel();
      final second = task.start();
      await _until(() => tree.heldReads.length == 2);
      tree.holdReads = false;
      tree.heldReads[0].completeError(const LocalTreeException('gone'));
      await Future<void>.delayed(Duration.zero);
      tree.heldReads[1].complete();
      await Future.wait([first, second]);

      expect(task.snapshot.status, TransferStatus.complete);
      expect(_offsets(adapter), ['0', '10']);
    });

    test('canceling a pending directory request releases the upload slot',
        () async {
      final gate = Completer<ResponseBody>();
      final adapter = MockAdapter((r) => gate.future);
      final tree = FakeLocalTree(files: {
        _uri: [1]
      });
      final task = _readerTask(_client(adapter), _memReader(tree));
      final run = task.start();
      await _until(() => adapter.requests.isNotEmpty);
      task.cancel();
      expect(adapter.requests.single.cancelToken?.isCancelled, isTrue);
      await run;
      gate.complete(MockAdapter.json({}));
      expect(_chunks(adapter), isEmpty);
    });

    test('retry delays leave capacity for other files', () async {
      final queue = ChunkedUploadQueue();
      final tree = FakeLocalTree(files: {
        _uri: [1]
      });
      final adapter = MockAdapter((r) => r.uri.queryParameters['path'] == '/2'
          ? MockAdapter.text('')
          : MockAdapter.text('', status: 500));
      final tasks = [
        for (var i = 0; i < 3; i++)
          ChunkedUploadTask(
            client: _client(adapter),
            reader: _memReader(tree),
            remotePath: '/$i',
            id: '$i',
            maxAttempts: 2,
            retryBaseDelay: Duration.zero,
            queue: queue,
          ),
      ];
      await Future.wait(tasks.map((task) => task.start()));
      expect(tasks[2].snapshot.isComplete, isTrue);
      final paths =
          _chunks(adapter).map((r) => r.$1.uri.queryParameters['path']);
      expect(paths.take(3), unorderedEquals(['/0', '/1', '/2']));
      expect(paths.skip(3), unorderedEquals(['/0', '/1']));
      for (final task in tasks) {
        task.dispose();
      }
    });

    test('cancel during a slow folder creation sends no chunk', () async {
      final gate = Completer<void>();
      final adapter = MockAdapter((r) async {
        if (_isMkdir(r)) await gate.future;
        return MockAdapter.json({});
      });
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)});

      final task = _readerTask(_client(adapter), _memReader(tree));
      final statuses = <TransferStatus>[];
      final sub = task.updates.listen((r) => statuses.add(r.status));
      final run = task.start();
      await _until(() => adapter.requests.any(_isMkdir));
      task.cancel();
      gate.complete();
      await run;
      await sub.cancel();

      expect(task.snapshot.status, TransferStatus.canceled);
      expect(statuses.where((s) => s == TransferStatus.canceled), hasLength(1));
      expect(_offsets(adapter), isEmpty);
    });

    test('a 0-byte source sends the folder request and one empty chunk, '
        'then completes', () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(files: {_uri: const []});

      final task = _readerTask(_client(adapter), _memReader(tree));
      await task.start();

      expect(task.snapshot.status, TransferStatus.complete);
      expect(_trace(adapter), ['mkdir /dest', '0']);
      final (chunk, body) = _chunks(adapter).single;
      expect(chunk.headers['X-File-Total-Size'], '0');
      expect(body, isEmpty);
    });

    test('a non-network error before the chunk fails the task', () async {
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final tree = FakeLocalTree(files: {_uri: List.filled(5, 1)});

      // ensureDirectory rejects a `..` segment with an ArgumentError.
      final task = _readerTask(_client(adapter), _memReader(tree),
          remotePath: '/dest/../big.bin');
      await task.start();

      expect(task.snapshot.status, TransferStatus.failed);
      expect(_offsets(adapter), isEmpty);
    });

    test('start() after the source changed length uploads the new length',
        () async {
      final adapter = _chunkAdapter((n) => n == 1 ? 409 : 200);
      final tree = FakeLocalTree(files: {_uri: List.filled(15, 1)});

      final task = _readerTask(_client(adapter), _memReader(tree));
      await task.start();
      expect(task.snapshot.status, TransferStatus.failed);

      tree.files[_uri] = Uint8List.fromList(List.filled(25, 2));
      await task.start();

      expect(task.snapshot.status, TransferStatus.complete);
      final retried = _chunks(adapter).skip(1).toList();
      expect(retried.map((c) => c.$1.headers['X-File-Total-Size']).toSet(),
          {'25'});
      expect(retried.fold<int>(0, (n, c) => n + c.$2.length), 25);
    });
  });
}

/// A reader that throws [LocalTreeException] (not an [IOException]) from
/// [read], and from [length] while [lengthThrows] is set.
class _ThrowingReader implements ChunkReader {
  bool lengthThrows = false;

  @override
  Future<int> length() async =>
      lengthThrows ? throw const LocalTreeException('no length') : 15;

  @override
  Future<Uint8List> read(int offset, int length) async =>
      throw const LocalTreeException('no read');
}
