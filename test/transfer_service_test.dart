import 'dart:io';
import 'dart:typed_data';

import 'package:background_downloader/background_downloader.dart';
import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/data/local_tree.dart';
import 'package:filebrowser_mobile/src/transfers/chunked_upload_task.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_record.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/transfers/upload_source.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_local_tree.dart';
import 'support/mock_adapter.dart';

void main() {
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
    test('no stated size is measured and goes to the chunked engine; no '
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

  group('upload size routing', () {
    test('a stated size of 0 with a non-empty file is measured and goes to '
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

    test('the decision: large, or measured non-empty, goes chunked', () {
      const big = defaultUploadChunkSize + 1;
      expect(needsChunkedUpload((bytes: big, pluginKnowsSize: true)), isTrue);
      expect(needsChunkedUpload((bytes: 5, pluginKnowsSize: true)), isFalse);
      expect(needsChunkedUpload((bytes: 5, pluginKnowsSize: false)), isTrue);
    });

    test('a file that measures 0 bytes takes the single-POST route', () {
      expect(needsChunkedUpload((bytes: 0, pluginKnowsSize: false)), isFalse);
      expect(needsChunkedUpload((bytes: 0, pluginKnowsSize: true)), isFalse);
    });
  });

  group('single-POST in chunk mode', () {
    test('singlePostHeaders: auth + one chunk of the whole file', () {
      expect(singlePostHeaders(token: 't', bytes: 42, sessionId: 's1'), {
        'Authorization': 'Bearer t',
        ...FileBrowserClient.chunkModeHeaders(
            offset: 0, totalSize: 42, sessionId: 's1'),
      });
    });

    test('singlePostHeaders: the URI arm adds Content-Disposition', () {
      final h = singlePostHeaders(
          token: 't',
          bytes: 0,
          sessionId: 's1',
          contentDispositionName: 'a b.jpg');
      expect(h['Content-Disposition'], 'attachment; filename="a%20b.jpg"');
      expect(h['X-File-Total-Size'], '0');
      expect(h['X-File-Chunk-Offset'], '0');
      expect(h['X-File-Upload-Session'], 's1');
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
        headers: singlePostHeaders(token: 'old', bytes: 3, sessionId: 'keep-sess'),
      );
      await file.writeAsBytes(List.filled(9, 1)); // changed since enqueue

      await TransferService().refreshUploadHeaders(task, token: 'new');

      expect(task.headers['X-File-Total-Size'], '9');
      expect(task.headers['X-File-Chunk-Offset'], '0');
      expect(task.headers['X-File-Upload-Session'], 'keep-sess');
      expect(task.headers['Authorization'], 'Bearer new');
    });

    test('a content-URI task is measured through LocalTree; its '
        'Content-Disposition stays', () async {
      final uri = Uri.parse('content://tree/doc/a.jpg');
      final tree = FakeLocalTree(files: {uri: List.filled(4, 1)});
      final task = UriUploadTask(
        fileUri: uri,
        filename: 'a.jpg',
        url: 'https://s.example/api/resources',
        headers: singlePostHeaders(
            token: 'old',
            bytes: 4,
            sessionId: 's4',
            contentDispositionName: 'a.jpg'),
      );
      tree.files[uri] = Uint8List.fromList(List.filled(11, 2));

      await TransferService(localTree: tree)
          .refreshUploadHeaders(task, token: 'new');

      expect(task.headers['X-File-Total-Size'], '11');
      expect(task.headers['Authorization'], 'Bearer new');
      expect(task.headers['Content-Disposition'],
          'attachment; filename="a.jpg"');
    });

    test('a source that cannot be measured: retry throws, nothing changes '
        'and nothing is enqueued', () async {
      final uri = Uri.parse('content://tree/doc/gone.jpg');
      final tree = FakeLocalTree(); // the file is gone: size() throws
      final task = UriUploadTask(
        fileUri: uri,
        filename: 'gone.jpg',
        url: 'https://s.example/api/resources',
        headers: singlePostHeaders(token: 'old', bytes: 4, sessionId: 's4'),
      );
      final before = Map.of(task.headers);
      final record = TaskTransferRecord(
          task: task, taskStatus: TaskStatus.failed, progress: 0);

      // Reaching the plugin's enqueue would fail differently (no plugin in
      // tests); a LocalTreeException means retry stopped before it.
      await expectLater(TransferService(localTree: tree)
          .retry(record, token: 'new'), throwsA(isA<LocalTreeException>()));
      expect(task.headers, before);
    });
  });
}
