import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/api/models.dart';
import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/transfers/chunked_upload_task.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/transfers/upload_source.dart';
import 'package:filebrowser_mobile/src/ui/browser_screen.dart';
import 'package:filebrowser_mobile/src/ui/destination_picker.dart';
import 'package:filebrowser_mobile/src/ui/text_viewer_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_local_tree.dart';
import '../support/fakes.dart';
import '../support/l10n.dart';
import '../support/mock_adapter.dart';

int _ticks() {
  if (!Platform.isLinux) return 0;
  final stat = File('/proc/self/stat').readAsStringSync();
  final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
  return int.parse(fields[11]) + int.parse(fields[12]);
}

Future<void> _measure(String name, FutureOr<void> Function() run) async {
  final cpu = _ticks();
  final timer = Stopwatch()..start();
  await run();
  timer.stop();
  stdout.writeln('$name: ${timer.elapsedMicroseconds} us, '
      '${_ticks() - cpu} CPU ticks, ${ProcessInfo.maxRss} peak RSS bytes');
}

Map<String, dynamic> _listing() {
  final path = Platform.environment['FB_BENCH_LISTING'];
  if (path != null) {
    return jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  }
  return {
    'path': '/Camera/',
    'type': 'directory',
    'files': List.generate(10000, (i) {
      final day = (1 + i ~/ 400).toString().padLeft(2, '0');
      return {
        'name': 'IMG_202612${day}_Burst_${i + 1}.txt',
        'type': 'text/plain',
        'size': 0,
        'modified': '2026-12-01T10:30:00Z',
      };
    })
      ..sort((a, b) => (a['name'] as String).compareTo(b['name'] as String)),
  };
}

void main() {
  testWidgets('browse a camera folder and change selection', (tester) async {
    ReceiveSharingIntent.setMockValues(
        initialMedia: const [], mediaStream: const Stream.empty());
    SharedPreferences.setMockInitialValues({});
    final prefs = await PreferencesStore.create();
    final data = _listing();
    final listing = FbResource.fromJson(data);
    final first = listing.sortedItems.first.name;
    expect(listing.items, hasLength(10000));
    for (var pass = 0; pass < 5; pass++) {
      await _measure('parse and sort', () {
        final rows = FbResource.fromJson(data).sortedItems;
        expect(rows.first.name, 'IMG_20261201_Burst_1.txt');
        expect(rows.last.name, 'IMG_20261225_Burst_10000.txt');
      });
    }
    final client = _FolderClient(listing);
    final user = FbUser(username: 'test', canCreate: true, canModify: true);
    final transfers = TransferService();
    addTearDown(transfers.dispose);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: prefs),
        Provider.value(value: transfers),
        ChangeNotifierProvider<AuthController>(
            create: (_) => FakeAuth(client, user, prefs)),
      ],
      child: l10nWrap(const BrowserScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.longPress(find.text(first));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.select_all));
    await tester.pumpAndSettle();
    await _measure('ten deselections and reselections', () async {
      for (var i = 0; i < 20; i++) {
        await tester.tap(find.text(first));
        await tester.pump();
      }
    });
    expect(find.text('10000 selected'), findsOneWidget);
    await tester.pumpAndSettle();
    await _measure('open destination picker', () async {
      await tester.pumpWidget(l10nWrap(DestinationPicker(client: client)));
      await tester.pumpAndSettle();
    });
    expect(find.byType(DestinationPicker), findsOneWidget);
  });

  testWidgets('track a thousand uploads on the Files tab', (tester) async {
    SharedPreferences.setMockInitialValues({});
    ReceiveSharingIntent.setMockValues(
        initialMedia: const [], mediaStream: const Stream.empty());
    final prefs = await PreferencesStore.create();
    final uri = Uri.parse('content://camera/sample');
    final tree = FakeLocalTree(files: {
      uri: [1]
    });
    final transfers = TransferService(localTree: tree);
    addTearDown(transfers.dispose);
    final client = _SlowClient()..release.complete();
    final user = FbUser(username: 'test', canCreate: true, canModify: true);
    final folder =
        _FolderClient(FbResource.fromJson({'path': '/', 'isDir': true}));
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: prefs),
        Provider.value(value: transfers),
        ChangeNotifierProvider<AuthController>(
            create: (_) => FakeAuth(folder, user, prefs)),
      ],
      child: l10nWrap(const BrowserScreen()),
    ));
    await tester.pumpAndSettle();
    await _measure('track 1000 one-byte uploads', () async {
      for (var i = 0; i < 1000; i++) {
        await transfers.upload(
            client: client,
            remotePath: '/$i',
            source: UriUploadSource(uri: uri, name: '$i', size: null),
            token: 'test');
      }
      await tester.pump(const Duration(milliseconds: 16));
    });
    expect(client.sent, 1000);
    expect(transfers.current.where((r) => r.isComplete), hasLength(1000));

    // Simulate 16 KiB writes with a long transfer history on the Files tab.
    const fileSize = 1024 * 1024;
    tree.files[uri] = Uint8List(fileSize);
    await _measure('track 6400 progress updates', () async {
      for (var i = 0; i < 100; i++) {
        await transfers.upload(
            client: client,
            remotePath: '/image$i.jpg',
            source: UriUploadSource(uri: uri, name: 'image$i.jpg', size: null),
            token: 'test');
      }
      await tester.pump(const Duration(milliseconds: 16));
    });
    expect(client.sent, 1000 + fileSize * 100);
    expect(transfers.current.where((r) => r.isComplete), hasLength(1100));
  });

  testWidgets('preview a log that grew after listing', (tester) async {
    var delivered = 0;
    Stream<Uint8List> log() async* {
      for (var i = 0; i < 1024; i++) {
        final block = Uint8List(65536);
        delivered += block.length;
        yield block;
      }
    }

    final client = FileBrowserClient(
      baseUrl: 'https://test.example',
      adapter: MockAdapter((_) => ResponseBody(log(), 200)),
    );
    await _measure('stale log preview', () async {
      await tester.pumpWidget(l10nWrap(TextViewerScreen(
          client: client,
          resource: FbResource(
              path: '/a.log', name: 'a.log', size: 0, isDir: false))));
      await tester.pumpAndSettle();
    });
    expect(find.textContaining('Too large to preview'), findsOneWidget);
    stdout.writeln('Log body delivered: $delivered bytes');
  });

  test('prepare a camera folder for a batch upload', () async {
    final paths =
        List.generate(10000, (i) => '/Backup/Phone/DCIM/Camera/$i.jpg');
    final adapter = MockAdapter((_) => MockAdapter.text(''));
    final client =
        FileBrowserClient(baseUrl: 'https://test.example', adapter: adapter);
    Future<void> prepare() async {
      adapter.requests.clear();
      await client.ensureDirectories(paths.map(p.posix.dirname));
      expect(adapter.requests.map((r) => r.uri.queryParameters['path']), [
        '/Backup',
        '/Backup/Phone',
        '/Backup/Phone/DCIM',
        '/Backup/Phone/DCIM/Camera',
      ]);
    }

    await prepare();
    for (var pass = 0; pass < 5; pass++) {
      await _measure('prepare 10000 upload destinations', prepare);
    }
  });

  test('upload 16 videos over a stalled connection', () async {
    final tree = _VideoTree();
    final service = TransferService(localTree: tree);
    final client = _SlowClient();
    addTearDown(service.dispose);
    await _measure('queue videos', () async {
      for (var i = 0; i < 16; i++) {
        await service.upload(
          client: client,
          remotePath: '/$i.mp4',
          source: UriUploadSource(
            uri: Uri.parse('content://camera/$i'),
            name: '$i.mp4',
            size: defaultUploadChunkSize + 1,
          ),
          token: 'test',
        );
      }
      await Future<void>.delayed(Duration.zero);
    });
    stdout.writeln('Outstanding video bytes: ${client.pendingBytes}');
    expect(service.current, hasLength(16));
    final done =
        service.records.firstWhere((rows) => rows.every((r) => r.isComplete));
    client.release.complete();
    await done;
    expect(client.sent, 16 * (defaultUploadChunkSize + 1));
  });
}

class _VideoTree extends FakeLocalTree {
  @override
  Future<int> size(Uri file) async => defaultUploadChunkSize + 1;

  @override
  Future<Uint8List> read(Uri file,
          {required int offset, required int length}) async =>
      Uint8List(length)..fillRange(0, length, 1);
}

class _SlowClient extends FileBrowserClient {
  _SlowClient() : super(baseUrl: 'https://test.example');

  final release = Completer<void>();
  int pendingBytes = 0;
  int sent = 0;

  @override
  Future<void> uploadChunk(
    String path, {
    required int offset,
    required int totalSize,
    required Uint8List bytes,
    String? session,
    bool override = false,
    void Function(int, int)? onSendProgress,
    CancelToken? cancelToken,
  }) async {
    pendingBytes += bytes.length;
    await release.future;
    const block = 16384;
    for (var i = block; i <= bytes.length; i += block) {
      onSendProgress?.call(i, bytes.length);
    }
    sent += bytes.length;
    pendingBytes -= bytes.length;
  }
}

class _FolderClient extends FileBrowserClient {
  _FolderClient(this.folder) : super(baseUrl: 'https://test.example');

  final FbResource folder;

  @override
  Future<FbResource> listDirectory(String path) async => folder;
}
