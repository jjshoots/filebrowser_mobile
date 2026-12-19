@Tags(['integration'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:filebrowser_mobile/src/api/opencloud_client.dart';
import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/auth/secure_store.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/transfers/chunked_upload_task.dart';
import 'package:filebrowser_mobile/src/transfers/opencloud_download_task.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/transfers/upload_journal.dart';
import 'package:filebrowser_mobile/src/transfers/upload_source.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

void main() {
  late OpenCloudClient client;
  late String folder;
  setUp(() async {
    final url = Platform.environment['OC_TEST_URL']!;
    if (Uri.parse(url).host != '127.0.0.1') {
      throw StateError('Use the disposable loopback server.');
    }
    client = OpenCloudClient(baseUrl: url);
    await client.login('admin', Platform.environment['OC_TEST_TOKEN']!);
    final spaces = await client.listSources();
    final id = spaces.entries.singleWhere((e) => e.value.name == 'Admin').key;
    client.setSource(id);
    folder = '/Ametsuyu-${const Uuid().v4()}';
    await client.makeDirectory(folder);
    addTearDown(() => client.delete(folder));
  });

  test('remembers the selected space and restores without a Quantum JWT',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final prefs = await PreferencesStore.create();
    final store = SecureStore();
    final auth = AuthController(prefs: prefs, store: store);
    await auth.beginSetup(
        baseUrl: client.baseUrl,
        username: 'admin',
        password: Platform.environment['OC_TEST_TOKEN']!,
        serverType: ServerType.openCloud,
        rememberMe: true);
    expect(auth.stage, AuthStage.needsSource);
    expect(auth.sourceLabel(client.source!), 'Admin');
    await auth.selectSource(client.source!);
    expect(auth.stage, AuthStage.authenticated);
    final original = auth.client!;
    await auth.selectSource(
        auth.availableSources.firstWhere((id) => id != client.source));
    expect(original.source, client.source);
    expect(auth.client!.source, isNot(original.source));
    await auth.selectSource(client.source!);
    auth.dispose();
    final restored = AuthController(prefs: prefs, store: store);
    await restored.bootstrap();
    expect(restored.stage, AuthStage.authenticated);
    expect(restored.client!.source, client.source);
    expect((await restored.client!.listDirectory(folder)).items, isEmpty);
    expect(await store.readJwt(), isNull);
    await restored.signOut(forget: true);
    expect(await store.hasCredentials, isFalse);
    expect(prefs.sourceName, isNull);
    restored.dispose();
  });

  test('discovers spaces, manages folders and preserves escaped names',
      () async {
    final path = '$folder/Hello + café %23 #';
    await client.ensureDirectories(['$path/inside', path]);
    await client.ensureDirectory(path);
    final listing = await client.listDirectory(folder);
    expect(listing.items.single.path, path);
    expect(listing.davPermissions, contains('C'));
    expect(await client.resourceExists('$path/inside'), isTrue);
    final zip = client.archiveUri(folder, listing.items);
    expect(client.acceptsTransferUrl(zip.toString(), upload: false), isTrue);
    final zipped = await Dio().getUri<List<int>>(zip,
        options: Options(
            headers: client.authHeaders,
            responseType: ResponseType.bytes,
            followRedirects: false));
    expect(zipped.data!.take(2), [80, 75]);
    await client.rename('$path/inside', '$path/renamed');
    await client.move('$path/renamed', '$folder/moved');
    expect(await client.resourceExists('$path/renamed'), isFalse);
    await client.delete('$folder/moved');
    expect((await client.listDirectory(path)).items, isEmpty);
  });

  test('transfers a file, checks conflicts, searches, and reads byte ranges',
      () async {
    final name = 'Sample${const Uuid().v4().replaceAll("-", "")}';
    final file = '$folder/$name #+.txt';
    final bytes = utf8.encode('First part. Second part.');
    await client.uploadChunk(file,
        offset: 0,
        totalSize: bytes.length,
        bytes: bytes.sublist(0, 12),
        session: 'parts');
    await client.pauseUpload(file, session: 'parts');
    await client.uploadChunk(file,
        offset: 12,
        totalSize: bytes.length,
        bytes: bytes.sublist(12),
        session: 'parts');
    expect(await client.downloadBytes(file, maxBytes: 100), bytes);
    expect((await client.listDirectory(file)).size, bytes.length);
    final response = await Dio().getUri(client.rawDownloadUri(file),
        options: Options(
            headers: {...client.authHeaders, 'Range': 'bytes=2-5'},
            responseType: ResponseType.bytes,
            followRedirects: false));
    expect(response.statusCode, 206);
    expect(response.data, bytes.sublist(2, 6));
    final copy = '$folder/copy.txt';
    await client.copy(file, copy);
    await expectLater(client.copy(file, copy), throwsA(isA<DioException>()));
    await client.copy(file, copy, keepBoth: true);
    expect(await client.downloadBytes('$folder/copy (2).txt'), bytes);
    await expectLater(
        client.uploadChunk(file, offset: 0, totalSize: 1, bytes: Uint8List(1)),
        throwsA(anything));
    expect(await client.downloadBytes(file), bytes);
    expect((await client.listDirectory(folder)).items, hasLength(3));
    // The server indexes files asynchronously and caches repeated queries.
    // Search with progressively longer prefixes until the new file appears.
    var found = false;
    for (var i = 12; !found && i <= name.length; i++) {
      final hits = await client.search(folder, name.substring(0, i));
      found = hits.any((hit) => hit.path == '$name #+.txt');
      if (!found) await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    expect(found, isTrue);
    await client.uploadChunk(file,
        offset: 0, totalSize: 1, bytes: Uint8List(1), override: true);
    expect(await client.downloadBytes(file), [0]);
    await client.uploadChunk('$folder/empty.txt',
        offset: 0, totalSize: 0, bytes: Uint8List(0));
    expect((await client.listDirectory('$folder/empty.txt')).size, 0);
  });

  test('creates, lists, and revokes a protected link after a Space switch',
      () async {
    final path = '$folder/Shared + café';
    await client.makeDirectory(path);
    final date = DateTime.now()
        .toUtc()
        .add(const Duration(days: 1))
        .toIso8601String()
        .split('T')
        .first;
    final link = await client.createShare(path,
        password: 'Aa9!${const Uuid().v4()}', expires: date, unit: 'date');
    expect(link.webUrl?.origin, client.baseUrl);
    expect(link.hasPassword, isTrue);
    expect(link.expiresAt!.toUtc(), DateTime.parse('${date}T23:59:59Z'));
    final other = client.forSource((await client.listSources())
        .keys
        .firstWhere((id) => id != client.source));
    final listed = await other.listShares();
    expect(listed.singleWhere((s) => s.hash == link.hash).webUrl, link.webUrl);
    await other.deleteShare(link.hash);
    expect(
        (await client.listShares()).any((s) => s.hash == link.hash), isFalse);
  });

  test('streams multiple chunks through the transfer engines', () async {
    final dir = await Directory.systemTemp.createTemp('ametsuyu-transfer-');
    addTearDown(() => dir.delete(recursive: true));
    final source = File('${dir.path}/source');
    final content = Uint8List(defaultUploadChunkSize + 1025);
    for (var i = 0; i < content.length; i++) {
      content[i] = i % 251;
    }
    await source.writeAsBytes(content);
    final path = '$folder/inside/large.bin';
    final upload = ChunkedUploadTask(
        client: client,
        remotePath: path,
        reader: FileChunkReader(source.path),
        id: 'multi',
        queue: ChunkedUploadQueue());
    addTearDown(upload.dispose);
    await upload.start();
    expect(upload.snapshot.isComplete, isTrue);
    final part = File('${dir.path}/.part');
    final download = OpenCloudDownloadTask(
        id: 'roundtrip',
        url: client.rawDownloadUri(path),
        target: File('${dir.path}/download'),
        partial: part);
    final result = await download.start(headers: client.authHeaders);
    expect(download.snapshot.isComplete, isTrue);
    expect(await part.exists(), isFalse);
    expect(await result!.length(), content.length);
    var offset = 0;
    await for (final bytes in result.openRead()) {
      for (final value in bytes) {
        if (value != content[offset++]) {
          fail('Download differs at byte $offset.');
        }
      }
    }
  });

  test('reopens a partial first chunk paused and verifies the remote offset',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final prefs = await PreferencesStore.create();
    await prefs.setTransferOwner('test');
    final dir = await Directory.systemTemp.createTemp('opencloud-resume-');
    addTearDown(() => dir.delete(recursive: true));
    final bytes = Uint8List.fromList([1, 2, 3, 4, 5, 6]);
    final source = await File('${dir.path}/data').writeAsBytes(bytes);
    final entry = PendingUpload(
        owner: 'test',
        account: (
          baseUrl: client.baseUrl,
          serverType: ServerType.openCloud,
          username: 'admin'
        ),
        userId: null,
        drive: client.source,
        source: PathUploadSource(source.path),
        path: '$folder/resume.bin',
        overwrite: false,
        total: bytes.length,
        modified: (await source.lastModified()).microsecondsSinceEpoch);
    await client.uploadChunk(entry.path,
        offset: 0,
        totalSize: bytes.length,
        bytes: bytes.sublist(0, 3),
        session: entry.session);
    entry.tus =
        client.uploadSessions.checkpoint(entry.path, session: entry.session);
    expect(entry.tus, isNotNull);
    await UploadJournal().save(entry);
    final fresh = OpenCloudClient(baseUrl: client.baseUrl);
    await fresh.login('admin', Platform.environment['OC_TEST_TOKEN']!);
    fresh.setSource(client.source!);
    final service = TransferService(prefs: prefs);
    addTearDown(service.dispose);
    await service.bindSession(entry.account, fresh, true);
    expect(service.current.single.canResume, isTrue);
    expect(await fresh.resourceExists(entry.path), isFalse);
    final done = service.records.firstWhere((rows) => !rows.single.isActive);
    await service.resume(service.current.single);
    expect((await done).single.isComplete, isTrue);
    expect(await fresh.downloadBytes(entry.path), bytes);
  });

  test('two simultaneous creates preserve the first successful file', () async {
    final path = '$folder/concurrent.txt';
    Future<int?> send(OpenCloudClient sender, int value) async {
      try {
        await sender.uploadChunk(path,
            offset: 0,
            totalSize: 1,
            bytes: Uint8List.fromList([value]),
            session: 'task-$value');
        return value;
      } on Exception {
        return null;
      }
    }

    final attempts = await Future.wait(
        [send(client, 1), send(client.forSource(client.source!), 2)]);
    final winner = attempts.whereType<int>().single;
    expect(await client.downloadBytes(path), [winner]);
    expect((await client.listDirectory(folder)).items, hasLength(1));
  });
}
