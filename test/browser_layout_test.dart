import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/api/models.dart';
import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/ui/browser_screen.dart';
import 'package:filebrowser_mobile/src/ui/login_screen.dart';
import 'package:filebrowser_mobile/src/ui/resource_view.dart';
import 'package:filebrowser_mobile/src/ui/video_player_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';
import 'support/l10n.dart';
import 'support/mock_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> openApp(WidgetTester tester,
      {FbUser? account, Widget home = const BrowserScreen()}) async {
    final prefs = await PreferencesStore.create();
    final adapter = MockAdapter((request) {
      if (request.uri.path.endsWith('/tools/search')) {
        return MockAdapter.text('Invalid search scope', status: 400);
      }
      if (request.uri.path.endsWith('/share/list')) return MockAdapter.json([]);
      final path = request.uri.queryParameters['path'] ?? '/';
      return MockAdapter.json({
        'path': path,
        'name': path,
        'isDir': true,
        'items': path == '/'
            ? [
                {'name': 'Books', 'path': '/Books', 'isDir': true},
                {'name': 'Notes.pdf', 'path': '/Notes.pdf', 'size': 1536},
              ]
            : [
                {'name': 'Rain.txt', 'path': '/Books/Rain.txt', 'size': 24},
                {
                  'name': 'Sample + song.mp4',
                  'path': '/Books/Sample + song.mp4'
                },
              ],
      });
    });
    final client =
        FileBrowserClient(baseUrl: 'https://demo.example.com', adapter: adapter)
          ..setSource('files')
          ..adoptToken('tok');
    final user =
        account ?? FbUser(username: 'Sam', canCreate: true, canModify: true);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: prefs),
        Provider(
            create: (_) => TransferService(), dispose: (_, s) => s.dispose()),
        ChangeNotifierProvider<AuthController>(
            create: (_) => switch (home) {
                  LoginScreen() => _SetupAuth(prefs, AuthStage.needsSetup),
                  LockScreen() => _SetupAuth(prefs, AuthStage.locked),
                  _ => FakeAuth(client, user, prefs),
                }),
      ],
      child: l10nWrap(home),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('switch drives from a subfolder and return through the menu',
      (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await PreferencesStore.create();
    final adapter = MockAdapter((request) {
      final uri = request.uri;
      if (uri.path.endsWith('/auth/login')) return MockAdapter.text('tok');
      if (uri.path.endsWith('/settings/sources')) {
        return MockAdapter.json({'personal': {}, 'team-shared': {}});
      }
      final path = uri.queryParameters['path'];
      final drive = uri.queryParameters['source'];
      if (drive == 'team-shared' && path == '/') {
        return MockAdapter.json({
          'path': '/',
          'type': 'directory',
          'folders': [
            {'name': r'Team\Europe', 'type': 'directory'},
            {'name': 'Projects', 'type': 'directory'},
          ],
          'files': [
            {'name': '..'},
            {'name': 'Team.txt'},
          ],
        });
      }
      return MockAdapter.json({
        'path': path,
        'isDir': true,
        'items': [
          if (drive == 'personal' && path == '/')
            {'name': 'Notes', 'path': '/Notes', 'isDir': true}
          else if (drive == 'personal' && path == '/Notes')
            {'name': 'Draft.txt', 'path': '/Notes/Draft.txt'}
          else if (drive == 'team-shared' && path == '/Projects/')
            {'name': 'Plans.txt', 'path': '/Projects/Plans.txt'},
        ],
      });
    });
    final auth = AuthController(
      prefs: prefs,
      clientFactory: (url) => FileBrowserClient(baseUrl: url, adapter: adapter),
    );
    await tester.runAsync(() => auth.beginSetup(
        baseUrl: 'https://demo.example.com',
        username: 'Sam',
        password: 'test'));
    expect(auth.stage, AuthStage.needsSource);
    await auth.selectSource('personal');
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: prefs),
        Provider(
            create: (_) => TransferService(), dispose: (_, s) => s.dispose()),
        ChangeNotifierProvider.value(value: auth),
      ],
      child: l10nWrap(const BrowserScreen()),
    ));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    expect(find.text('My files'), findsNothing);
    expect(find.text('personal'), findsOneWidget);
    await tap('Notes');
    expect(find.text('Draft.txt'), findsOneWidget);
    await tap('personal');
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Draft.txt'), findsOneWidget);
    await tap('personal');
    await tap('team-shared');
    expect(find.text('Team.txt'), findsOneWidget);
    expect(find.text('Some items have invalid paths and can’t be shown.'),
        findsOneWidget);
    expect(find.text('Draft.txt'), findsNothing);
    expect(find.text('team-shared'), findsOneWidget);
    expect(find.text('My files'), findsNothing);
    expect(find.text(r'Team\Europe'), findsNothing);
    await tap('Projects');
    expect(find.text('Plans.txt'), findsOneWidget);
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tap('Switch drive');
    await tap('personal');
    expect(find.text('Notes'), findsOneWidget);
    expect(find.text('Team.txt'), findsNothing);
    expect(prefs.sourceName, isNull);
  });

  testWidgets('refresh preserves the select-all toggle', (tester) async {
    await openApp(tester);
    await tester.longPress(find.text('Books'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.select_all));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.deselect), findsOneWidget);
    final refresh = tester
        .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
        .show();
    await tester.pumpAndSettle();
    await refresh;
    expect(find.byIcon(Icons.deselect), findsOneWidget);
  });

  testWidgets('toggling a second item leaves the first preview intact',
      (tester) async {
    await openApp(tester);
    await tester.longPress(find.text('Books'));
    await tester.pumpAndSettle();
    FilePreview folder() =>
        tester.widgetList<FilePreview>(find.byType(FilePreview)).first;
    final preview = folder();
    await tester.tap(find.text('Notes.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(2));
    expect(folder(), same(preview));
  });

  testWidgets('selection and layout reuse the sorted rows until navigation',
      (tester) async {
    await openApp(tester);
    List<FbResource> rows() =>
        tester.widget<ResourceView>(find.byType(ResourceView)).items;
    final root = rows();
    await tester.longPress(find.text('Books'));
    await tester.pumpAndSettle();
    expect(rows(), same(root));
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Grid view'));
    await tester.pumpAndSettle();
    expect(rows(), same(root));
    await tester.tap(find.text('Books'));
    await tester.pumpAndSettle();
    expect(rows().map((row) => row.name), ['Rain.txt', 'Sample + song.mp4']);
    await tester.tap(find.byTooltip('Sort'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name').last);
    await tester.pumpAndSettle();
    expect(rows().first.name, 'Sample + song.mp4');
  });

  testWidgets(
      'list shows sizes and remembers switching to a grid after restart',
      (tester) async {
    await openApp(tester);
    expect(find.text('1.5 KB'), findsOneWidget);
    await tester.tap(find.byTooltip('Grid view'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await openApp(tester);
    expect(tester.getTopLeft(find.text('Books')).dx,
        lessThan(tester.getTopLeft(find.text('Notes.pdf')).dx));
    await tester.tap(find.byTooltip('List view'));
    await tester.pumpAndSettle();
    expect(find.text('1.5 KB'), findsOneWidget);
  });

  testWidgets('video requests preserve source and auth without inline mode',
      (tester) async {
    await openApp(tester);
    await tester.tap(find.text('Books'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sample + song.mp4'));
    await tester.pumpAndSettle();
    final video =
        tester.widget<VideoPlayerScreen>(find.byType(VideoPlayerScreen));
    expect(video.url.path, '/api/resources/download');
    expect(video.url.queryParameters, {
      'source': 'files',
      'file': '/Books/Sample + song.mp4',
    });
    expect(video.headers['Authorization'], 'Bearer tok');
  });

  testWidgets('Health works without setup and Back preserves the folder',
      (tester) async {
    tester.view.physicalSize = const Size(320, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await openApp(tester);
    await tester.tap(find.text('Books'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Health'));
    await tester.pumpAndSettle();
    expect(find.text('Connect monitor'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Rain.txt'), findsOneWidget);
  });

  testWidgets('back from links returns to the same folder after changing tabs',
      (tester) async {
    await openApp(tester);
    await tester.tap(find.text('Books'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transfers'));
    await tester.pumpAndSettle();
    expect(find.text('No transfers yet'), findsOneWidget);
    await tester.tap(find.text('Links'));
    await tester.pumpAndSettle();
    expect(find.text('No shared links yet'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Rain.txt'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Notes.pdf'), findsOneWidget);
  });

  testWidgets('long press keeps the selected row under your finger',
      (tester) async {
    await openApp(tester);
    final books = find.text('Books');
    final start = tester.getCenter(books);
    await tester.longPress(books);
    await tester.pumpAndSettle();
    expect(tester.getCenter(books), start);
    expect(find.text('1 selected'), findsOneWidget);
  });

  testWidgets('folder menu allows download without offering write actions',
      (tester) async {
    await openApp(tester,
        account: FbUser.fromClaims({
          'Permissions': {'create': false, 'modify': false}
        }));
    expect(find.byTooltip('Create'), findsNothing);
    await tester.tap(find.byTooltip('Actions for Books'));
    await tester.pumpAndSettle();
    expect(find.text('Download as zip'), findsOneWidget);
    expect(find.text('Delete'), findsNothing);
    expect(find.text('Rename'), findsNothing);
  });

  testWidgets('upload stays reachable when Quantum omits global permissions',
      (tester) async {
    final user = FbUser.fromClaims(const {});
    expect(user.canCreate, isFalse);
    expect(user.canModify, isFalse);
    await openApp(tester, account: user);
    await tester.tap(find.byTooltip('Create'));
    await tester.pumpAndSettle();
    expect(find.text('Upload files'), findsOneWidget);
  });

  testWidgets('failed server search filters this folder and opens a match',
      (tester) async {
    await openApp(tester);
    await tester.tap(find.text('Search files'));
    await tester.pumpAndSettle();
    final input = find.byType(TextField);
    await tester.enterText(input, 'rain');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.textContaining('this folder only'), findsOneWidget);
    expect(find.textContaining('No results'), findsOneWidget);
    await tester.enterText(input, 'bOo');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Books'), findsOneWidget);
    expect(find.text('Notes.pdf'), findsNothing);
    await tester.tap(find.text('Books'));
    await tester.pumpAndSettle();
    expect(find.text('Rain.txt'), findsOneWidget);
  });

  testWidgets('narrow screens keep search and selection usable at large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 650);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.7;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openApp(tester);
    await tester.tap(find.text('Search files'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Books'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.byTooltip('Download'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('automatic sign-in needs consent on setup and on existing locks',
      (tester) async {
    for (final home in [const LoginScreen(), const LockScreen()]) {
      await tester.pumpWidget(const SizedBox());
      await openApp(tester, home: home);
      final checkbox = find.byType(Checkbox);
      expect(checkbox, findsOneWidget);
      expect(tester.widget<Checkbox>(checkbox).value, isFalse);
      final label = home is LoginScreen ? 'Remember me' : 'Stay signed in';
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(checkbox).value, isTrue);
    }
  });

  testWidgets('branded sign-in still validates empty credentials',
      (tester) async {
    await openApp(tester, home: const LoginScreen());
    expect(find.text('Ametsuyu Files'), findsOneWidget);
    await tester.ensureVisible(find.text('Continue'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Required'), findsNWidgets(3));
  });
}

class _SetupAuth extends AuthController {
  _SetupAuth(PreferencesStore prefs, this.stage) : super(prefs: prefs);

  @override
  final AuthStage stage;
}
