import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/api/opencloud_client.dart';
import 'package:filebrowser_mobile/src/auth/secure_store.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_record.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/transfers/upload_journal.dart';
import 'package:filebrowser_mobile/src/transfers/upload_source.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_local_tree.dart';
import 'support/mock_adapter.dart';

const _owner = (
  serverType: ServerType.quantum,
  baseUrl: 'https://example.org',
  username: 'test'
);

class _Drive extends FileBrowserClient {
  _Drive() : super(baseUrl: _owner.baseUrl) {
    adoptToken('in-memory-only');
    setSource('photos');
  }
  final sent = <String>[];
  final ready = Completer<void>();
  bool block = false;

  @override
  Future<void> ensureDirectory(String dir, {CancelToken? cancelToken}) async {}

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
    sent.add('$source $path $offset $bytes $override');
    if (!ready.isCompleted) ready.complete();
    if (block) throw await cancelToken!.whenCancel;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final uri = Uri.parse('content://folders/document/demo');
  final source = UriUploadSource(uri: uri, name: 'demo', size: 3);
  late PreferencesStore prefs;
  late _Drive client;
  late FakeLocalTree tree;
  late TransferService first;
  Future<TransferService> open(FileBrowserClient drive,
      {DriveAccount account = _owner, bool remember = true}) async {
    final service = TransferService(prefs: prefs, localTree: tree);
    await service.bindSession(account, drive, remember);
    return service;
  }

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    prefs = await PreferencesStore.create();
    await prefs.setTransferOwner('owner');
    client = _Drive()..block = true;
    tree = FakeLocalTree(files: {
      uri: [1, 2, 3]
    });
    first = await open(client);
  });

  Future<String> enqueue(String name, {UploadSource? from}) => first.upload(
      client: client,
      remotePath: '/$name',
      source: from ?? source,
      token: client.token!,
      override: true);

  test(
      'process death preserves queued and running uploads without automatic sends',
      () async {
    for (final name in ['one', 'two', 'three']) {
      await enqueue(name);
    }
    await client.ready.future;
    first.dispose();
    final next = _Drive();
    final service = await open(next);
    addTearDown(service.dispose);
    expect(service.current, hasLength(3));
    expect(service.current.every((row) => row.canResume), isTrue);
    expect(next.sent, isEmpty);
    final restored =
        service.current.singleWhere((row) => row.filename == 'three');
    await service.resume(restored);
    await service.records.firstWhere((rows) => rows.any((r) => r.isComplete));
    expect(next.sent, ['photos /three 0 [1, 2, 3] true']);
    expect((await const FlutterSecureStorage().readAll()).toString(),
        isNot(contains('in-memory-only')));
    for (final row in service.current.where((r) => r.canResume)) {
      await service.cancel(row);
    }
    await pumpEventQueue();
    expect(service.current.every((row) => !row.isActive), isTrue);
    expect(await UploadJournal().hasEntries, isFalse);
  });

  test('suspending while the journal saves parks a late enqueue', () async {
    addTearDown(first.dispose);
    final pending = enqueue('one');
    await first.suspend();
    await pending;
    await pumpEventQueue();
    expect(first.current.single.canResume, isTrue);
    expect(client.sent, isEmpty);
  });

  test('a same-size edit to a folder file stops resume before upload',
      () async {
    await enqueue('folder');
    await client.ready.future;
    first.dispose();
    tree.modifiedTime = 2;
    tree.files[uri] = Uint8List.fromList([4, 5, 6]);
    final sender = _Drive();
    final next = await open(sender);
    addTearDown(next.dispose);
    await next.resume(next.current.single);
    await next.records.firstWhere((rows) => rows.single.isFailed);
    expect(sender.sent, isEmpty);
  });

  test('task removal parks waiting and running uploads in the same process',
      () async {
    addTearDown(first.dispose);
    for (final name in ['one', 'two', 'three']) {
      await enqueue(name);
    }
    await client.ready.future;
    expect(first.current.map((r) => r.expectedFileSize), everyElement(3));
    await first.suspend();
    await pumpEventQueue();
    expect(
        first.current.every((r) => r.status == TransferStatus.paused), isTrue);
    expect(client.sent, hasLength(lessThanOrEqualTo(2)));
    expect(await first.prepareAccountSwitch(), isFalse);
  });

  test(
      'a different account, transfer owner, or temporary login cannot open a saved upload',
      () async {
    await enqueue('one');
    await client.ready.future;
    first.dispose();
    final other = await open(_Drive(), account: (
      serverType: ServerType.quantum,
      baseUrl: _owner.baseUrl,
      username: 'other'
    ));
    expect(other.current, isEmpty);
    other.dispose();
    final temporary = await open(_Drive(), remember: false);
    expect(temporary.current, isEmpty);
    temporary.dispose();
    await prefs.setTransferOwner('next');
    final next = await open(_Drive());
    expect(next.current, isEmpty);
    next.dispose();
  });

  test('restored upload checks the original source before sending', () async {
    final dir = await Directory.systemTemp.createTemp('partial-test');
    addTearDown(() => dir.delete(recursive: true));
    final file = await File('${dir.path}/demo').writeAsString('abc');
    await enqueue('one', from: PathUploadSource(file.path));
    await client.ready.future;
    first.dispose();
    await file.writeAsString('xyz');
    await file.setLastModified(DateTime(2020));
    final sender = _Drive();
    final next = await open(sender);
    addTearDown(next.dispose);
    await next.resume(next.current.single);
    await next.records.firstWhere((rows) => rows.single.isFailed);
    expect(sender.sent, isEmpty);
  });

  for (final folder in [false, true]) {
    test(
        folder
            ? 'OpenCloud restarts URI uploads after a same-size same-time edit'
            : 'OpenCloud recovers its original Space and verifies a partial first chunk',
        () async {
      first.dispose();
      const account = (
        serverType: ServerType.openCloud,
        baseUrl: 'https://cloud.example',
        username: 'casey'
      );
      final started = Completer<void>();
      final oldPatch = Completer<ResponseBody>();
      final methods = <String>[];
      final adapter = MockAdapter((req) {
        if (req.method == 'GET') {
          return MockAdapter.json({
            'value': [
              {'id': 'a', 'name': 'Photos'},
              {'id': 'b', 'name': 'Photos'}
            ]
          });
        }
        methods.add(req.method);
        switch (req.method) {
          case 'POST':
            expect(req.uri.path, '/dav/spaces/a/');
            return MockAdapter.text('', status: 201, headers: {
              'location': ['/data/tus/test/signature']
            });
          case 'HEAD':
            return MockAdapter.text('', headers: {
              'upload-length': ['3'],
              'upload-offset': ['1']
            });
          case 'PATCH':
            if (!started.isCompleted) {
              started.complete();
              return oldPatch.future;
            }
            expect(req.headers['Upload-Offset'], folder ? '0' : '1');
            return MockAdapter.text('', status: 204, headers: {
              'upload-offset': ['3']
            });
          case 'MOVE':
            expect(req.headers['Destination'],
                'https://cloud.example/dav/spaces/a/sample');
            expect(req.headers['Overwrite'], 'F');
            return MockAdapter.text('', status: 201);
          default:
            return MockAdapter.text('', status: 204);
        }
      });
      Future<OpenCloudClient> login(String id) async {
        final cloud =
            OpenCloudClient(baseUrl: account.baseUrl, adapter: adapter);
        await cloud.login(account.username, 'fixture');
        return cloud.forSource(id);
      }

      final dir = await Directory.systemTemp.createTemp('opencloud-resume');
      addTearDown(() => dir.delete(recursive: true));
      final file = await File('${dir.path}/source').writeAsBytes([1, 2, 3]);
      final drive = await login('a');
      first = await open(drive, account: account);
      await first.upload(
          client: drive,
          remotePath: '/sample',
          source: folder ? source : PathUploadSource(file.path),
          token: drive.token!);
      await started.future.timeout(const Duration(seconds: 3));
      first.dispose();
      oldPatch.complete(MockAdapter.text('', status: 204, headers: {
        'upload-offset': ['1']
      }));
      await pumpEventQueue();
      if (folder) tree.files[uri] = Uint8List.fromList([4, 5, 6]);
      final next = await open(await login('b'), account: account);
      addTearDown(next.dispose);
      expect(next.current.single.canResume, isTrue);
      expect(methods, ['POST', 'PATCH']);
      await next.resume(next.current.single);
      await next.records
          .firstWhere((rows) => !rows.single.isActive)
          .timeout(const Duration(seconds: 4));
      expect(next.current.single.isComplete, isTrue);
      expect(
          methods,
          folder
              ? ['POST', 'PATCH', 'DELETE', 'DELETE', 'POST', 'PATCH', 'MOVE']
              : ['POST', 'PATCH', 'HEAD', 'PATCH', 'MOVE']);
      expect(
          adapter.bodies[
              adapter.requests.lastIndexWhere((r) => r.method == 'PATCH')],
          folder ? [4, 5, 6] : [2, 3]);
    });
  }
}
