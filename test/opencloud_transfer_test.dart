import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:dio/dio.dart';
import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/transfers/chunked_upload_task.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_record.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/transfers/upload_source.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_local_tree.dart';

class _EmptyTransferStorage extends Fake implements PersistentStorage {
  @override
  Future<void> initialize() async {}

  @override
  Future<List<Task>> retrieveAllPausedTasks() async => [];

  @override
  Future<void> removeTaskRecord(String? taskId) async {}
}

class _Drive extends FileBrowserClient {
  _Drive(String baseUrl) : super(baseUrl: baseUrl);

  @override
  bool get isOpenCloud => true;

  @override
  String get token => 'signed-in';

  @override
  Map<String, String> get authHeaders => const {'Authorization': 'Basic dTpw'};

  @override
  Uri uploadUri(String path, {bool override = true}) =>
      throw StateError('OpenCloud uploads use uploadChunk.');

  @override
  Uri rawDownloadUri(String path, {String? algo}) =>
      Uri.parse(baseUrl).replace(path: '/dav/$source$path');

  @override
  bool acceptsTransferUrl(String url, {required bool upload}) {
    final target = Uri.parse(url);
    return !upload &&
        target.origin == Uri.parse(baseUrl).origin &&
        target.path.startsWith('/dav/');
  }

  final uploads = <(String?, String, String?, int, int, Uint8List, bool)>[];
  Future<void> Function(int)? onUpload;

  @override
  Future<void> ensureDirectory(String dir, {CancelToken? cancelToken}) async {}

  @override
  Future<void> pauseUpload(String path, {String? session}) async {}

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
  }) async {
    uploads.add((source, path, session, offset, totalSize, bytes, override));
    await onUpload?.call(offset);
  }
}

Future<String> _serve(Future<void> Function(HttpRequest) handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen(handler);
  addTearDown(() => server.close(force: true));
  return 'http://127.0.0.1:${server.port}';
}

Future<void> _reply(HttpResponse response, List<int> bytes) async {
  response.contentLength = bytes.length;
  response.add(bytes);
  await response.close();
}

Future<void> _beginPartialResponse(HttpResponse response) async {
  response
    ..bufferOutput = false
    ..contentLength = 4
    ..add([1, 2]);
  await response.flush();
}

Future<TransferRecord> _row(
    TransferService service, bool Function(TransferRecord) matches) async {
  if (service.current.any(matches)) return service.current.singleWhere(matches);
  return (await service.records
          .firstWhere((rows) => rows.any(matches))
          .timeout(const Duration(seconds: 5)))
      .singleWhere(matches);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, bytes, fromUri) in [
    ('a small file', 3, true),
    ('an empty file', 0, false),
    ('a multi-chunk file', defaultUploadChunkSize + 1, false),
  ]) {
    test('OpenCloud uploads $name through uploadChunk', () async {
      final uri = Uri.parse('content://tree/doc/sample.bin');
      final tree = FakeLocalTree(files: {
        uri: [1, 2, 3]
      });
      final client = _Drive('https://drive.example')..setSource('photos');
      final service = TransferService(localTree: tree);
      addTearDown(service.dispose);
      final tmp = await Directory.systemTemp.createTemp('dav_upload_test');
      addTearDown(() => tmp.delete(recursive: true));
      final file = File('${tmp.path}/sample.bin');
      final handle = await file.open(mode: FileMode.write);
      await handle.truncate(bytes);
      await handle.close();

      final id = await service.upload(
        client: client,
        remotePath: '/dest/sample.bin',
        source: fromUri
            ? UriUploadSource(uri: uri, name: 'sample.bin', size: bytes)
            : PathUploadSource(file.path),
        token: client.token,
        override: true,
      );
      expect(id, startsWith('chunked-'));
      final record = service.current.single.isActive
          ? (await service.records.firstWhere((rows) => !rows.single.isActive))
              .single
          : service.current.single;
      expect(record.isComplete, isTrue);
      expect(record.progress, 1);
      final chunks = client.uploads;
      expect(chunks.map((c) => c.$4),
          bytes > defaultUploadChunkSize ? [0, defaultUploadChunkSize] : [0]);
      expect(chunks.fold(0, (sum, c) => sum + c.$6.length), bytes);
      if (fromUri) expect(chunks.single.$6, [1, 2, 3]);
      expect(chunks.map((c) => c.$1).toSet(), {'photos'});
      expect(chunks.map((c) => c.$2).toSet(), {'/dest/sample.bin'});
      expect(chunks.map((c) => c.$3).toSet().single, isNotEmpty);
      expect(chunks.map((c) => c.$5).toSet(), {bytes});
      expect(chunks.every((c) => c.$7), isTrue);
    });
  }

  test('OpenCloud starts a new upload after losing the server session',
      () async {
    final uri = Uri.parse('content://tree/doc/sample.bin');
    final tree = FakeLocalTree(files: {
      uri: [1, 2, 3, 4]
    });
    final client = _Drive('https://drive.example')..setSource('photos');
    client.onUpload = (offset) async {
      if (offset == 2 && client.uploads.length == 2) {
        throw DioException(
          requestOptions: RequestOptions(),
          type: DioExceptionType.connectionError,
        );
      }
    };
    final task = ChunkedUploadTask(
      client: client,
      remotePath: '/sample.bin',
      reader: UriChunkReader(tree, uri),
      id: '1',
      chunkSize: 2,
      retryBaseDelay: Duration.zero,
    );
    addTearDown(task.dispose);

    await task.start();
    expect(task.snapshot.isComplete, isTrue);
    expect(client.uploads.map((c) => c.$4), [0, 2, 0, 2]);
    expect(client.uploads.map((c) => c.$3).toSet(), hasLength(1));
  });

  test('an acknowledged empty upload completes if pause is pending', () async {
    final uri = Uri.parse('content://tree/doc/empty');
    final tree = FakeLocalTree(files: {uri: []});
    final sending = Completer<void>();
    final acknowledge = Completer<void>();
    final client = _Drive('https://drive.example')
      ..onUpload = (_) {
        sending.complete();
        return acknowledge.future;
      };
    final task = ChunkedUploadTask(
      client: client,
      remotePath: '/empty',
      reader: UriChunkReader(tree, uri),
      id: '1',
    );
    addTearDown(task.dispose);

    final run = task.start();
    await sending.future;
    await task.pause();
    acknowledge.complete();
    await run;
    expect(task.snapshot.isComplete, isTrue);
    expect(client.uploads, hasLength(1));
  });

  group('OpenCloud downloads', () {
    late Directory storage;
    late TransferService service;
    const channel = MethodChannel('plugins.flutter.io/path_provider');

    setUp(() async {
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = overrides);
      storage = await Directory.systemTemp.createTemp('dav_download_test');
      addTearDown(() => storage.delete(recursive: true));
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => storage.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      service = TransferService();
      addTearDown(service.dispose);
    });

    test('waits for OpenCloud to finish a copy before downloading', () async {
      var attempts = 0;
      final server = await _serve((request) async {
        if (++attempts == 1) {
          request.response.statusCode = 425;
          await _reply(request.response, [9]);
        } else {
          await _reply(request.response, [1, 2, 3]);
        }
      });
      final client = _Drive(server)..setSource('photos');
      await service.download(
          client: client,
          downloadUrl: client.rawDownloadUri('/copy'),
          filename: 'copy');
      expect((await _row(service, (r) => !r.isActive)).isComplete, isTrue);
      expect(attempts, 2);
      expect(await File('${storage.path}/copy').readAsBytes(), [1, 2, 3]);
    });

    for (final (name, data) in [
      ('empty.bin', <int>[]),
      ('sample.bin', [1, 2, 3, 4]),
      ('.opencloud_downloads', [5]),
    ]) {
      test('downloads $name with Basic auth', () async {
        final requests = <(String, String?)>[];
        final server = await _serve((request) async {
          requests.add((
            request.uri.path,
            request.headers.value(HttpHeaders.authorizationHeader)
          ));
          await _reply(request.response, data);
        });
        final client = _Drive(server)..setSource('photos');
        final id = await service.download(
          client: client,
          downloadUrl: client.rawDownloadUri('/$name'),
          filename: name,
        );

        final record = await _row(service, (r) => !r.isActive);
        expect(record.id, id);
        expect(record.isComplete, isTrue);
        expect(record.progress, 1);
        expect(record.expectedFileSize, data.length);
        expect(requests, [('/dav/photos/$name', 'Basic dTpw')]);
        expect(await File('${storage.path}/$name').readAsBytes(), data);
      });
    }

    test('same-name downloads from different Spaces preserve every file',
        () async {
      final server = await _serve((request) async {
        await _reply(
            request.response, [request.uri.path.contains('/one/') ? 1 : 2]);
      });
      final original = File('${storage.path}/notes.txt');
      await original.writeAsBytes([0]);
      Future<void> save(String drive) async {
        final client = _Drive(server)..setSource(drive);
        final id = await service.download(
            client: client,
            downloadUrl: client.rawDownloadUri('/notes.txt'),
            filename: 'notes.txt');
        final row = await _row(service, (r) => r.id == id && !r.isActive);
        expect(row.isComplete, isTrue);
        expect(await File('${storage.path}/${row.filename}').readAsBytes(),
            [drive == 'one' ? 1 : 2]);
      }

      await Future.wait([save('one'), save('two')]);
      expect(await original.readAsBytes(), [0]);
      expect(service.current.map((row) => row.filename).toSet(),
          {'notes (2).txt', 'notes (3).txt'});
    });

    test('caches a local copy with Basic auth', () async {
      final auth = <String?>[];
      final server = await _serve((request) async {
        auth.add(request.headers.value(HttpHeaders.authorizationHeader));
        await _reply(request.response, [10, 11, 12]);
      });
      final client = _Drive(server)..setSource('photos');
      final path = await service.downloadToCache(
        client: client,
        downloadUrl: client.rawDownloadUri('/sample.bin'),
        filename: 'sample.bin',
      );
      expect(auth, ['Basic dTpw']);
      expect(path, startsWith('${storage.path}/open_with/'));
      expect(await File(path).readAsBytes(), [10, 11, 12]);
      expect(service.current, isEmpty);
    });

    test('rejects redirects and retries on the original drive', () async {
      var redirected = 0;
      final other = await _serve((request) async {
        redirected++;
        await _reply(request.response, [9]);
      });
      final paths = <String>[];
      final server = await _serve((request) async {
        paths.add(request.uri.path);
        if (paths.length == 1) {
          request.response
            ..statusCode = HttpStatus.found
            ..headers.set(HttpHeaders.locationHeader, '$other/file');
          await request.response.close();
        } else {
          await _reply(request.response, [1, 2, 3]);
        }
      });
      final client = _Drive(server)..setSource('photos');
      final id = await service.download(
        client: client,
        downloadUrl: client.rawDownloadUri('/retry.bin'),
        filename: 'retry.bin',
      );
      final failed = await _row(service, (r) => !r.isActive);
      expect(failed.isFailed, isTrue);
      expect(redirected, 0);
      expect(await File('${storage.path}/retry.bin').exists(), isFalse);
      final otherOwner = TransferService();
      addTearDown(otherOwner.dispose);
      final newDrive = _Drive(server)..setSource('books');
      await expectLater(
          otherOwner.retry(failed, client: newDrive), throwsStateError);
      expect(await service.retry(failed, client: newDrive), id);
      service.clearFinished();
      expect(service.current.single.id, id);
      expect(service.current.single.isActive, isTrue);
      expect((await _row(service, (r) => r.isComplete)).id, id);
      expect(paths, ['/dav/photos/retry.bin', '/dav/photos/retry.bin']);
      expect(await File('${storage.path}/retry.bin').readAsBytes(), [1, 2, 3]);
    });

    test('pauses a partial download and resumes with a validated range',
        () async {
      final ranges = <(String, String?, String?)>[];
      final server = await _serve((request) async {
        ranges.add((
          request.uri.path,
          request.headers.value(HttpHeaders.rangeHeader),
          request.headers.value(HttpHeaders.ifRangeHeader),
        ));
        final response = request.response
          ..headers.set(HttpHeaders.etagHeader, '"version-1"');
        if (ranges.length == 1) {
          await _beginPartialResponse(response);
        } else {
          response
            ..statusCode = HttpStatus.partialContent
            ..headers.set(HttpHeaders.contentRangeHeader, 'bytes 2-3/4');
          await _reply(response, [3, 4]);
        }
      });
      final client = _Drive(server)..setSource('photos');
      await service.download(
        client: client,
        downloadUrl: client.rawDownloadUri('/part.bin'),
        filename: 'part.bin',
      );

      final running = await _row(service, (r) => r.progress == 0.5);
      expect(await service.pause(running), isTrue);
      final paused = await _row(service, (r) => r.canResume);
      expect(paused.progress, 0.5);
      expect(await File('${storage.path}/part.bin').exists(), isFalse);
      client.setSource('books');
      expect(await service.resume(paused), isTrue);
      await _row(service, (r) => r.isComplete);
      expect(ranges, [
        ('/dav/photos/part.bin', null, null),
        ('/dav/photos/part.bin', 'bytes=2-', '"version-1"'),
      ]);
      expect(
          await File('${storage.path}/part.bin').readAsBytes(), [1, 2, 3, 4]);
    });

    test('cancels an incomplete download and removes its staging file',
        () async {
      final server =
          await _serve((request) => _beginPartialResponse(request.response));
      final client = _Drive(server)..setSource('photos');
      await service.download(
        client: client,
        downloadUrl: client.rawDownloadUri('/partial.bin'),
        filename: 'partial.bin',
      );
      expect(await service.cancel(await _row(service, (r) => r.progress > 0)),
          isTrue);
      expect((await _row(service, (r) => !r.isActive)).status,
          TransferStatus.canceled);
      expect(
          await storage.list(recursive: true).where((e) => e is File).toList(),
          isEmpty);
    });

    test('purge cancels old downloads and rejects retries from that session',
        () async {
      FileDownloader(persistentStorage: _EmptyTransferStorage());
      const downloader = MethodChannel('com.bbflight.background_downloader');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(downloader, (call) async {
        return switch (call.method) {
          'allTasks' => [],
          'reset' => 0,
          _ => throw StateError('Unexpected native call ${call.method}'),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(downloader, null));

      final cacheStarted = Completer<void>();
      final server = await _serve((request) async {
        await _beginPartialResponse(request.response);
        if (request.uri.path.endsWith('/cached.bin')) cacheStarted.complete();
      });
      final client = _Drive(server)..setSource('photos');
      await service.download(
        client: client,
        downloadUrl: client.rawDownloadUri('/tracked.bin'),
        filename: 'tracked.bin',
      );
      final tracked = await _row(service, (r) => r.progress == 0.5);
      final cache = expectLater(
        service.downloadToCache(
          client: client,
          downloadUrl: client.rawDownloadUri('/cached.bin'),
          filename: 'cached.bin',
        ),
        throwsStateError,
      );
      await cacheStarted.future.timeout(const Duration(seconds: 5));
      expect(await service.prepareAccountSwitch(), isFalse);
      expect(service.current.single.isActive, isTrue);
      await service.purgeAll().timeout(const Duration(seconds: 5));
      await cache;

      expect(service.current, isEmpty);
      expect(service.activeCount.value, 0);
      expect(await File('${storage.path}/tracked.bin').exists(), isFalse);
      expect(await Directory('${storage.path}/open_with').exists(), isFalse);
      await expectLater(
          service.retry(tracked, client: client), throwsStateError);
    });
  });
}
