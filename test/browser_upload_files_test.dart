import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/api/models.dart';
import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/data/local_tree.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/transfers/upload_source.dart';
import 'package:filebrowser_mobile/src/ui/browser_screen.dart';

import 'support/fake_local_tree.dart';
import 'support/l10n.dart';
import 'support/mock_adapter.dart';

class _FakeAuth extends AuthController {
  _FakeAuth(this._client, this._user, PreferencesStore prefs)
      : super(prefs: prefs);
  final FileBrowserClient _client;
  final FbUser _user;
  @override
  FileBrowserClient? get client => _client;
  @override
  FbUser? get user => _user;
}

/// Records uploads in [log] instead of enqueuing them (no plugin in tests).
class _RecordingTransfers extends TransferService {
  _RecordingTransfers(this.log, {this.endAfterFirst = false});
  final List<String> log;
  final bool endAfterFirst;

  @override
  int get generation => endAfterFirst && log.isNotEmpty ? 1 : 0;

  @override
  Future<String> upload({
    required FileBrowserClient client,
    required String remotePath,
    required UploadSource source,
    required String token,
    bool override = false,
  }) async {
    log.add('upload $remotePath');
    return 'id';
  }
}

/// Every folder lists one sub-folder `sub` and nothing else.
ResponseBody _listing(RequestOptions o) {
  final path = o.uri.queryParameters['path'] ?? '/';
  return MockAdapter.json({
    'path': path,
    'name': path,
    'size': 0,
    'isDir': true,
    'items': [
      {
        'path': path == '/' ? '/sub' : '$path/sub',
        'name': 'sub',
        'size': 0,
        'isDir': true,
      },
    ],
  });
}

const _pickerChannel = MethodChannel('miguelruivo.flutter.plugins.filepicker');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Pumps the browser, opens /sub, picks two files through "Upload files",
  /// and returns the log of folder requests and uploads. [listSub] answers
  /// the listing of /sub when "Upload files" runs (it may throw, like a dead
  /// connection); [mkdir] answers the folder request.
  Future<List<String>> uploadTwoFiles(
    WidgetTester tester, {
    ResponseBody Function(RequestOptions)? listSub,
    ResponseBody Function(RequestOptions)? mkdir,
    bool endAfterFirst = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await PreferencesStore.create();
    final log = <String>[];
    var picked = false;
    final adapter = MockAdapter((o) {
      if (o.uri.queryParameters['isDir'] == 'true') {
        log.add('mkdir ${o.uri.queryParameters['path']}');
        return (mkdir ?? (_) => MockAdapter.text(''))(o);
      }
      if (picked &&
          o.uri.queryParameters['path'] == '/sub' &&
          listSub != null) {
        return listSub(o);
      }
      return _listing(o);
    });
    final client =
        FileBrowserClient(baseUrl: 'https://demo.example.com', adapter: adapter)
          ..adoptToken('tok');
    final auth = _FakeAuth(
        client, FbUser(username: 'u', canCreate: true, canModify: true), prefs);
    // The file picker answers with two picked files.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pickerChannel, (_) async {
      picked = true;
      return [
        {'name': 'a.jpg', 'path': '/cache/a.jpg', 'size': 1},
        {'name': 'b.jpg', 'path': '/cache/b.jpg', 'size': 1},
      ];
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pickerChannel, null));

    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<PreferencesStore>.value(value: prefs),
        Provider<TransferService>(
            create: (_) =>
                _RecordingTransfers(log, endAfterFirst: endAfterFirst)),
        ChangeNotifierProvider<AuthController>.value(value: auth),
      ],
      child: l10nWrap(const BrowserScreen()),
    ));
    await tester.pumpAndSettle();

    // Into /sub, then Create -> Upload files.
    await tester.tap(find.text('sub'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10nEn.browserUploadFiles));
    await tester.pumpAndSettle();
    return log;
  }

  const enqueued = ['upload /sub/a.jpg', 'upload /sub/b.jpg'];

  testWidgets('signing out stops a batch before the next file', (tester) async {
    expect(await uploadTwoFiles(tester, endAfterFirst: true),
        ['upload /sub/a.jpg']);
  });

  testWidgets('shared content waits for a destination before upload',
      (tester) async {
    const channel = MethodChannel('filebrowser_mobile/incoming');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        channel,
        (_) async => [
              {'uri': 'content://example/1', 'name': 'Photo.jpg', 'size': 43},
            ]);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.setMockInitialValues({});
    final prefs = await PreferencesStore.create();
    final client = FileBrowserClient(
        baseUrl: 'https://demo.example.com', adapter: MockAdapter(_listing))
      ..adoptToken('tok');
    final log = <String>[];
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: prefs),
        Provider<TransferService>(create: (_) => _RecordingTransfers(log)),
        ChangeNotifierProvider<AuthController>(
          create: (_) => _FakeAuth(client,
              FbUser(username: 'u', canCreate: true, canModify: true), prefs),
        ),
      ],
      child: l10nWrap(const BrowserScreen()),
    ));
    await tester.pumpAndSettle();
    expect(log, isEmpty);
    await tester.tap(find.text(l10nEn.browserUploadHere));
    await tester.pumpAndSettle();
    expect(log, ['upload /Photo.jpg']);
  });
  ResponseBody notFound(RequestOptions _) =>
      MockAdapter.json({'message': 'not found'}, status: 404);

  testWidgets('listing OK: no folder request', (tester) async {
    expect(await uploadTwoFiles(tester), enqueued);
  });

  testWidgets('listing 404: the folder is requested once, before the enqueue',
      (tester) async {
    expect(await uploadTwoFiles(tester, listSub: notFound),
        ['mkdir /sub', ...enqueued]);
  });

  testWidgets('listing fails without a 404 (no connection): no folder request',
      (tester) async {
    expect(
        await uploadTwoFiles(tester,
            listSub: (o) => throw DioException.connectionError(
                requestOptions: o, reason: 'offline')),
        enqueued);
  });

  testWidgets(
      'listing 404 and the folder request fails: swallowed, files '
      'still enqueued', (tester) async {
    expect(
        await uploadTwoFiles(tester,
            listSub: notFound,
            mkdir: (o) => throw DioException.connectionError(
                requestOptions: o, reason: 'offline')),
        ['mkdir /sub', ...enqueued]);
  });

  testWidgets(
      '"Upload folder": navigating during the walk does not move the '
      'uploads', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await PreferencesStore.create();
    final log = <String>[];
    final adapter = MockAdapter((o) {
      if (o.uri.queryParameters['isDir'] == 'true') {
        log.add('mkdir ${o.uri.queryParameters['path']}');
        return MockAdapter.text('');
      }
      return _listing(o);
    });
    final client =
        FileBrowserClient(baseUrl: 'https://demo.example.com', adapter: adapter)
          ..adoptToken('tok');
    final auth = _FakeAuth(
        client, FbUser(username: 'u', canCreate: true, canModify: true), prefs);
    final treeUri = Uri.parse('content://tree/Camera');
    final tree = FakeLocalTree()
      ..pickResult = LocalTreeRoot(uri: treeUri, name: 'Camera')
      ..listing = [
        LocalTreeFile(
            uri: Uri.parse('content://tree/Camera/doc/a'),
            relativePath: 'a.jpg',
            size: 1),
      ]
      ..listGate = Completer<void>();

    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<PreferencesStore>.value(value: prefs),
        Provider<LocalTree>.value(value: tree),
        Provider<TransferService>(create: (_) => _RecordingTransfers(log)),
        ChangeNotifierProvider<AuthController>.value(value: auth),
      ],
      child: l10nWrap(const BrowserScreen()),
    ));
    await tester.pumpAndSettle();

    // At the root: Create -> Upload folder; the walk is held.
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10nEn.browserUploadFolder));
    await tester.pumpAndSettle();
    // The user moves into /sub while the folder is still being walked.
    await tester.tap(find.text('sub'));
    await tester.pumpAndSettle();
    tree.listGate!.complete();
    await tester.pumpAndSettle();

    expect(log, ['mkdir /Camera', 'upload /Camera/a.jpg']);
  });
}
