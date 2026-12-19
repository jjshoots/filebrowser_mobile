import 'dart:io';
import 'dart:typed_data';

import 'package:background_downloader/background_downloader.dart';
import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/data/local_tree.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_record.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/transfers/upload_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';

import 'support/fake_local_tree.dart';
import 'support/mock_adapter.dart';

class _CountingService extends TransferService {
  _CountingService({required super.localTree});

  int snapshots = 0;

  @override
  List<TransferRecord> get current {
    snapshots++;
    return super.current;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final active = FileBrowserClient(baseUrl: 'https://s.example')
    ..adoptToken('new');
  test('retry rejects a task from another account before replacing headers',
      () async {
    final service = TransferService();
    addTearDown(service.dispose);
    final task = DownloadTask(
      url: 'https://other.example/api/resources/download?file=/a',
      group: 'filebrowser',
      metaData: 'previous-account',
      headers: {'Authorization': 'Bearer old'},
    );
    final record = TaskTransferRecord(
        task: task, taskStatus: TaskStatus.failed, progress: 0);
    await expectLater(service.retry(record, client: active), throwsStateError);
    expect(task.headers['Authorization'], 'Bearer old');
  });
  group('sharedDownloadsSubdir', () {
    test('a path under a Downloads root yields the trailing sub-path', () {
      expect(sharedDownloadsSubdir('/storage/emulated/0/Download/Trips/2024'),
          'Trips/2024');
      expect(sharedDownloadsSubdir('/storage/emulated/0/Downloads/Trips'),
          'Trips');
    });

    test('the Downloads root itself maps to the collection root', () {
      expect(sharedDownloadsSubdir('/storage/emulated/0/Download'), '');
      expect(sharedDownloadsSubdir('/storage/emulated/0/Downloads'), '');
    });

    test('matching is case-insensitive and uses the last Download segment', () {
      expect(sharedDownloadsSubdir('/storage/emulated/0/download/a'), 'a');
      expect(sharedDownloadsSubdir('/Download/old/Download/new'), 'new');
    });

    test('a non-Downloads location nests under the chosen folder name', () {
      expect(sharedDownloadsSubdir('/storage/emulated/0/Documents/Stuff'),
          'Stuff');
    });

    test('an empty path maps to the collection root', () {
      expect(sharedDownloadsSubdir(''), '');
    });
  });

  group('upload from a content URI', () {
    test(
        'no stated size is measured and goes to the chunked engine; no '
        'grant is released while the app runs', () async {
      final uri = Uri.parse('content://tree/doc/a.jpg');
      final tree = FakeLocalTree(files: {uri: List.filled(5, 1)});
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final client =
          FileBrowserClient(baseUrl: 'https://s.example', adapter: adapter)
            ..adoptToken('eyJhbGciOiJIUzI1NiJ9.'
                'eyJleHAiOjk5OTk5OTk5OTksInVzZXJuYW1lIjoidCJ9.sig')
            ..setSource('files');
      final service = TransferService(localTree: tree);
      addTearDown(service.dispose);

      final id = await service.upload(
        client: client,
        remotePath: '/dest/Pics/a.jpg',
        source: UriUploadSource(uri: uri, name: 'a.jpg', size: null),
        token: 't',
      );
      for (var i = 0; i < 1000 && service.current.any((r) => r.isActive); i++) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(id, startsWith('chunked-'));
      expect(service.current.single.status, TransferStatus.complete);
      // The parent folders are made sure of first, then one chunk is sent.
      expect(
          adapter.requests.map((r) => r.uri.queryParameters['isDir']).toList(),
          ['true', 'true', null]);
      expect(adapter.bodies.last, hasLength(5));
      expect(tree.releases, isEmpty);
    });
  });

  test('only create transfer snapshots for listeners', () async {
    final uri = Uri.parse('content://tree/doc/clip');
    final tree = FakeLocalTree(files: {
      uri: [1]
    })
      ..holdReads = true;
    final service = _CountingService(localTree: tree);
    addTearDown(service.dispose);
    final client = FileBrowserClient(
      baseUrl: 'https://demo.example',
      adapter: MockAdapter((_) => MockAdapter.text('')),
    );
    await service.upload(
        client: client,
        remotePath: '/clip.mp4',
        source: UriUploadSource(uri: uri, name: 'clip.mp4', size: null),
        token: 't');
    await Future<void>.delayed(Duration.zero);
    expect(service.snapshots, 0);
    expect(service.activeCount.value, 1);
    final finished = service.records.firstWhere((rs) => rs.single.isComplete);
    tree.heldReads.single.complete();
    expect((await finished).single.filename, 'clip.mp4');
    expect(service.snapshots, greaterThan(0));
    expect(service.activeCount.value, 0);
  });

  test('a paused upload releases its slot and resumes behind queued work',
      () async {
    final uri = Uri.parse('content://tree/doc/video');
    final tree = FakeLocalTree(files: {
      uri: [1]
    })
      ..holdReads = true;
    final adapter = MockAdapter((_) => MockAdapter.text(''));
    final client =
        FileBrowserClient(baseUrl: 'https://test.example', adapter: adapter);
    final service = TransferService(localTree: tree);
    addTearDown(service.dispose);
    for (var i = 0; i < 3; i++) {
      await service.upload(
          client: client,
          remotePath: '/$i',
          source: UriUploadSource(uri: uri, name: '$i', size: null),
          token: 't');
    }
    await Future<void>.delayed(Duration.zero);
    TransferRecord first() =>
        service.current.singleWhere((r) => r.filename == '0');
    await service.pause(first());
    tree.heldReads.first.complete();
    await Future<void>.delayed(Duration.zero);
    expect(first().canResume, isTrue);
    expect(tree.heldReads, hasLength(3));
    await service.resume(first());
    await Future<void>.delayed(Duration.zero);
    expect(first().status, TransferStatus.enqueued);
    expect(tree.heldReads, hasLength(3));
    final done =
        service.records.firstWhere((rs) => rs.every((r) => r.isComplete));
    tree.holdReads = false;
    for (final gate in tree.heldReads.skip(1)) {
      gate.complete();
    }
    await done;
    expect(adapter.bodies.where((bytes) => bytes.isNotEmpty), hasLength(3));
  });

  test('bound pending reads and keep queued uploads cancelable', () async {
    final uri = Uri.parse('content://tree/doc/video');
    final tree = FakeLocalTree(files: {
      uri: [1, 2]
    })
      ..holdReads = true;
    final adapter = MockAdapter((_) => MockAdapter.text(''));
    final client =
        FileBrowserClient(baseUrl: 'https://test.example', adapter: adapter);
    final service = TransferService(localTree: tree);
    addTearDown(service.dispose);
    for (var i = 0; i < 6; i++) {
      await service.upload(
        client: client,
        remotePath: '/$i.mp4',
        source: UriUploadSource(uri: uri, name: '$i.mp4', size: null),
        token: 't',
      );
    }
    await Future<void>.delayed(Duration.zero);
    expect(tree.heldReads, hasLength(2));
    TransferRecord row(int i) =>
        service.current.singleWhere((r) => r.filename == '$i.mp4');
    expect(row(2).status, TransferStatus.enqueued);
    await service.cancel(row(2));
    await service.cancel(row(3));
    await Future<void>.delayed(Duration.zero);
    expect(row(2).status, TransferStatus.canceled);
    expect(service.activeCount.value, 4);
    expect(service.current.map((r) => r.filename),
        ['0.mp4', '1.mp4', '4.mp4', '5.mp4', '2.mp4', '3.mp4']);
    await service.retry(row(3), client: client);
    await Future<void>.delayed(Duration.zero);
    expect(row(3).status, TransferStatus.enqueued);
    service.clearFinished();
    expect(service.current, hasLength(5));
    expect(service.activeCount.value, 5);
    expect(tree.heldReads, hasLength(2));

    final finished =
        service.records.firstWhere((rs) => rs.every((r) => !r.isActive));
    tree.holdReads = false;
    for (final read in tree.heldReads) {
      read.complete();
    }
    expect((await finished).every((r) => r.isComplete), isTrue);
    final paths = adapter.requests.map((r) => r.uri.queryParameters['path']);
    expect(paths,
        unorderedEquals(['/0.mp4', '/1.mp4', '/3.mp4', '/4.mp4', '/5.mp4']));
  });

  test('dispose during a size check prevents a late upload', () async {
    final uri = Uri.parse('content://tree/doc/clip');
    final tree = FakeLocalTree(files: {
      uri: [1]
    })
      ..holdSizes = true;
    final service = TransferService(localTree: tree);
    final adapter = MockAdapter((_) => MockAdapter.text(''));
    final pending = service.upload(
      client:
          FileBrowserClient(baseUrl: 'https://test.example', adapter: adapter),
      remotePath: '/clip',
      source: UriUploadSource(uri: uri, name: 'clip', size: null),
      token: 't',
    );
    service.dispose();
    tree.heldSizes.single.complete();
    await expectLater(pending, throwsStateError);
    expect(service.current, isEmpty);
    expect(adapter.requests, isEmpty);
  });

  test('dispose cancels reads and prevents queued uploads from starting',
      () async {
    final uri = Uri.parse('content://tree/doc/video');
    final tree = FakeLocalTree(files: {
      uri: [1]
    })
      ..holdReads = true;
    final adapter = MockAdapter((_) => MockAdapter.text(''));
    final client =
        FileBrowserClient(baseUrl: 'https://test.example', adapter: adapter);
    final service = TransferService(localTree: tree);
    for (var i = 0; i < 3; i++) {
      await service.upload(
          client: client,
          remotePath: '/$i',
          source: UriUploadSource(uri: uri, name: '$i', size: null),
          token: 't');
    }
    await Future<void>.delayed(Duration.zero);
    service.dispose();
    for (final read in tree.heldReads) {
      read.complete();
    }
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(adapter.requests, isEmpty);
    expect(tree.heldReads, hasLength(2));
  });

  group('upload size routing', () {
    test(
        'a stated size of 0 with a non-empty file is measured and goes to '
        'the chunked engine', () async {
      final uri = Uri.parse('content://tree/doc/b.jpg');
      final tree = FakeLocalTree(files: {uri: List.filled(7, 1)});
      final adapter = MockAdapter((_) => MockAdapter.json({}));
      final client =
          FileBrowserClient(baseUrl: 'https://s.example', adapter: adapter)
            ..adoptToken('eyJhbGciOiJIUzI1NiJ9.'
                'eyJleHAiOjk5OTk5OTk5OTksInVzZXJuYW1lIjoidCJ9.sig')
            ..setSource('files');
      final service = TransferService(localTree: tree);
      addTearDown(service.dispose);

      final id = await service.upload(
        client: client,
        remotePath: '/dest/b.jpg',
        source: UriUploadSource(uri: uri, name: 'b.jpg', size: 0),
        token: 't',
      );
      for (var i = 0; i < 1000 && service.current.any((r) => r.isActive); i++) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(id, startsWith('chunked-'));
      expect(adapter.requests.first.uri.queryParameters['isDir'], 'true');
      expect(adapter.bodies.last, hasLength(7));
      expect(adapter.requests, hasLength(2));
    });

    for (final size in [0, 5]) {
      test('Quantum sends $size bytes through the pausable queue', () async {
        final uri = Uri.parse('content://tree/doc/file');
        final tree = FakeLocalTree(files: {uri: List.filled(size, 1)});
        final adapter = MockAdapter((_) => MockAdapter.json({}));
        final client =
            FileBrowserClient(baseUrl: 'https://s.example', adapter: adapter)
              ..setSource('files');
        final service = TransferService(localTree: tree);
        addTearDown(service.dispose);
        final completed =
            service.records.firstWhere((rs) => rs.single.isComplete);
        await service.upload(
            client: client,
            remotePath: '/file',
            source: UriUploadSource(uri: uri, name: 'file', size: size),
            token: 't');
        expect((await completed).single, isA<ChunkedUploadRecord>());
        expect(adapter.bodies.single, hasLength(size));
      });
    }
  });

  group('single-POST in chunk mode', () {
    test('singlePostHeaders: auth + one chunk of the whole file', () {
      final first = singlePostHeaders(token: 't', bytes: 42);
      final second = singlePostHeaders(token: 't', bytes: 42);
      expect(first['Authorization'], 'Bearer t');
      expect(first['X-File-Chunk-Offset'], '0');
      expect(first['X-File-Total-Size'], '42');
      expect(first['X-File-Upload-Session'], isNotEmpty);
      expect(first['X-File-Upload-Session'],
          isNot(second['X-File-Upload-Session']));
    });

    test('singlePostHeaders: the URI arm adds Content-Disposition', () {
      final h = singlePostHeaders(
          token: 't', bytes: 0, contentDispositionName: 'a b.jpg');
      expect(h['Content-Disposition'], 'attachment; filename="a%20b.jpg"');
      expect(h['X-File-Total-Size'], '0');
      expect(h['X-File-Chunk-Offset'], '0');
    });
  });

  group('retry of a single-POST upload', () {
    test('a path task declares the length the file has now', () async {
      final dir = await Directory.systemTemp.createTemp('retry_test');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/a.bin');
      await file.writeAsBytes(List.filled(3, 1));
      final task = UploadTask(
        url: 'https://s.example/api/resources',
        baseDirectory: BaseDirectory.root,
        directory: dir.path,
        filename: 'a.bin',
        headers: singlePostHeaders(token: 'old', bytes: 3),
      );
      await file.writeAsBytes(List.filled(9, 1)); // changed since enqueue

      final session = task.headers['X-File-Upload-Session'];
      await TransferService().refreshUploadHeaders(task, token: 'new');
      expect(session, isNotEmpty);
      expect(task.headers['X-File-Upload-Session'], session);

      expect(task.headers['X-File-Total-Size'], '9');
      expect(task.headers['X-File-Chunk-Offset'], '0');
      expect(task.headers['Authorization'], 'Bearer new');
    });

    test(
        'a content-URI task is measured through LocalTree; its '
        'Content-Disposition stays', () async {
      final uri = Uri.parse('content://tree/doc/a.jpg');
      final tree = FakeLocalTree(files: {uri: List.filled(4, 1)});
      final task = UriUploadTask(
        fileUri: uri,
        filename: 'a.jpg',
        url: 'https://s.example/api/resources',
        headers: singlePostHeaders(
            token: 'old', bytes: 4, contentDispositionName: 'a.jpg'),
      );
      tree.files[uri] = Uint8List.fromList(List.filled(11, 2));

      await TransferService(localTree: tree)
          .refreshUploadHeaders(task, token: 'new');

      expect(task.headers['X-File-Total-Size'], '11');
      expect(task.headers['Authorization'], 'Bearer new');
      expect(
          task.headers['Content-Disposition'], 'attachment; filename="a.jpg"');
    });

    test(
        'a source that cannot be measured: retry throws, nothing changes '
        'and nothing is enqueued', () async {
      final uri = Uri.parse('content://tree/doc/gone.jpg');
      final tree = FakeLocalTree(); // the file is gone: size() throws
      final task = UriUploadTask(
        fileUri: uri,
        filename: 'gone.jpg',
        group: 'filebrowser',
        metaData: 'active',
        url: 'https://s.example/api/resources',
        headers: singlePostHeaders(token: 'old', bytes: 4),
      );
      final before = Map.of(task.headers);
      final record = TaskTransferRecord(
          task: task, taskStatus: TaskStatus.failed, progress: 0);

      // Reaching the plugin's enqueue would fail differently (no plugin in
      // tests); a LocalTreeException means retry stopped before it.
      SharedPreferences.setMockInitialValues({});
      final prefs = await PreferencesStore.create();
      await prefs.setTransferOwner('active');
      await expectLater(
          TransferService(localTree: tree, prefs: prefs)
              .retry(record, client: active),
          throwsA(isA<LocalTreeException>()));
      expect(task.headers, before);
    });
  });
}
