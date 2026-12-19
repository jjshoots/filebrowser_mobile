import 'dart:convert';

import 'package:filebrowser_mobile/src/api/filebrowser_client.dart';
import 'package:filebrowser_mobile/src/api/opencloud_client.dart';
import 'package:filebrowser_mobile/src/app.dart';
import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/auth/secure_store.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/ui/drive_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n.dart';
import 'support/mock_adapter.dart';

void main() {
  late PreferencesStore prefs;
  late MockAdapter adapter;
  late List<String> spaces;
  late bool reject;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    prefs = await PreferencesStore.create();
    reject = false;
    spaces = ['Photos'];
    adapter = MockAdapter((request) {
      final path = request.uri.path;
      if (path.endsWith('/auth/login')) return MockAdapter.text('test-jwt');
      if (path.endsWith('/settings/sources')) {
        return MockAdapter.json({'Photos': {}});
      }
      if (path.endsWith('/me/drives')) {
        if (reject) return MockAdapter.text('Denied', status: 401);
        return MockAdapter.json({
          'value': [
            for (final id in spaces)
              {'name': id == 'Music' ? 'Music' : 'Photos', 'id': id}
          ]
        });
      }
      if (request.method == 'PROPFIND') {
        final header = request.headers['Authorization'] as String;
        final user =
            utf8.decode(base64Decode(header.substring(6))).split(':').first;
        return MockAdapter.text('''
<d:multistatus xmlns:d="DAV:">
<d:response><d:href>$path</d:href><d:propstat><d:prop>
<d:resourcetype><d:collection/></d:resourcetype>
</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
<d:response><d:href>$path$user.txt</d:href><d:propstat><d:prop>
<d:resourcetype/><d:getcontentlength>3</d:getcontentlength>
</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''', status: 207);
      }
      final name = '${request.uri.host}.txt';
      return MockAdapter.json({
        'path': '/',
        'isDir': true,
        'items': [
          {'name': name, 'path': '/$name'}
        ]
      });
    });
  });

  AuthController launch() => AuthController(
        prefs: prefs,
        clientFactory: (url) =>
            FileBrowserClient(baseUrl: url, adapter: adapter),
        openCloudClientFactory: (url) =>
            OpenCloudClient(baseUrl: url, adapter: adapter),
      );

  Future<void> home(AuthController auth) => auth.beginSetup(
      baseUrl: 'https://home.example',
      username: 'sam',
      password: 'sample',
      rememberMe: true);

  Future<void> showFiles(WidgetTester t, AuthController auth) async {
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = const Size(824, 1736);
    addTearDown(t.view.reset);
    await t.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: prefs),
        Provider(
            create: (_) => TransferService(),
            dispose: (_, service) => service.dispose()),
        ChangeNotifierProvider.value(value: auth),
      ],
      child: const SessionApp(),
    ));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Finder row(String text) =>
      find.descendant(of: find.byType(DrivePicker), matching: find.text(text));

  testWidgets(
      'four Photos drives restore and open the selected server and user',
      (t) async {
    final auth = launch();
    await t.runAsync(() async {
      await home(auth);
      for (final (server, user, type) in [
        ('work.example', 'sam', ServerType.quantum),
        ('cloud.example', 'sam', ServerType.openCloud),
        ('cloud.example', 'team', ServerType.openCloud),
      ]) {
        expect(
            await auth.addDrive(
                baseUrl: 'https://$server/',
                username: user,
                password: 'sample-$user',
                serverType: type,
                rememberMe: true,
                chooseSource: (_) async => null),
            isTrue);
      }
    });
    auth.dispose();
    final next = launch();
    await t.runAsync(next.bootstrap);
    await showFiles(t, next);
    expect(find.text('team.txt'), findsOneWidget);
    const choices = {
      'Quantum 1': ('sam@home.example', 'home.example.txt'),
      'Quantum 2': ('sam@work.example', 'work.example.txt'),
      'OpenCloud 1': ('sam@cloud.example', 'sam.txt'),
      'OpenCloud 2': ('team@cloud.example', 'team.txt'),
    };
    for (final entry in choices.entries) {
      await tap(t, find.text('Photos'));
      expect(row('Photos'), findsNWidgets(4));
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      for (final group in choices.entries) {
        expect(row(group.key), findsOneWidget);
        expect(row(group.value.$1), findsOneWidget);
      }
      final group = find.widgetWithText(DriveGroup, entry.key);
      await tap(t, find.descendant(of: group, matching: find.text('Photos')));
      expect(find.text('${entry.key} · ${entry.value.$1}'), findsOneWidget);
      expect(find.text(entry.value.$2), findsOneWidget);
      expect(next.client!.source, 'Photos');
      expect(t.takeException(), isNull);
    }
  });

  testWidgets(
      'rename a connection locally, keep its drives and skip duplicate names',
      (t) async {
    spaces = ['Photos', 'Music'];
    final auth = launch();
    await t.runAsync(() async {
      await home(auth);
      await auth.addDrive(
          baseUrl: 'https://cloud.example',
          username: 'sam',
          password: 'sample',
          serverType: ServerType.openCloud,
          rememberMe: true,
          chooseSource: (_) async => 'Photos');
    });
    await showFiles(t, auth);
    await tap(t, find.text('Photos'));
    final group = find.widgetWithText(DriveGroup, 'OpenCloud 1');
    await tap(
        t,
        find.descendant(
            of: group, matching: find.byTooltip('Rename connection')));
    final field = find.byType(TextField);
    await t.enterText(field, ' Quantum 1 ');
    await tap(t, find.text('Rename'));
    expect(find.text('Choose a different connection name.'), findsOneWidget);
    await t.enterText(field, ' Family cloud ');
    await tap(t, find.text('Rename'));
    expect(row('Family cloud'), findsOneWidget);
    expect(row('OpenCloud · sam@cloud.example'), findsOneWidget);
    expect(row('Photos'), findsNWidgets(2));
    expect(
        find.descendant(
            of: find.widgetWithText(DriveGroup, 'Family cloud'),
            matching: find.text('Music')),
        findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.textContaining('Family cloud · '), findsOneWidget);
    final next = launch();
    await t.runAsync(next.bootstrap);
    expect(next.connectionName(next.currentAccount!), 'Family cloud');
    expect(next.client!.source, 'Photos');
    expect(next.drivesFor(next.currentAccount!),
        {'Photos': 'Photos', 'Music': 'Music'});
    await next.selectSource('Music');
    expect(next.client!.source, 'Music');
    expect(next.connectionName(next.currentAccount!), 'Family cloud');
    await t.runAsync(() async {
      await next.addDrive(
          baseUrl: 'https://cloud.example',
          username: 'team',
          password: 'sample',
          serverType: ServerType.openCloud,
          rememberMe: true,
          chooseSource: (_) async => 'Photos');
    });
    expect(next.connections.map(next.connectionName),
        ['Quantum 1', 'Family cloud', 'OpenCloud 2']);
    expect(t.takeException(), isNull);
  });

  testWidgets('email addresses, ports, and paths fit at 320 dp and 200% text',
      (t) async {
    final auth = launch();
    await t.runAsync(() async {
      await home(auth);
      await auth.addDrive(
          baseUrl: 'https://cloud.example:8443/work',
          username: 'sam@example.org',
          password: 'sample',
          serverType: ServerType.openCloud,
          rememberMe: true,
          chooseSource: (_) async => null);
    });
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 568);
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(
        value: auth,
        child: l10nWrap(Builder(
            builder: (context) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(2)),
                  child: const Scaffold(body: DrivePicker()),
                )))));
    await t.pumpAndSettle();
    expect(row('sam@example.org · cloud.example:8443/work'), findsOneWidget);
    await t.scrollUntilVisible(row('Add drive'), 100);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'one Quantum drive offers Add drive from both menus and accepts OpenCloud',
      (t) async {
    final auth = launch();
    await t.runAsync(() => home(auth));
    await showFiles(t, auth);
    await tap(t, find.byTooltip('More options'));
    await tap(t, find.text('Add drive'));
    expect(find.text('Sign in with OpenCloud'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('home.example.txt'), findsOneWidget);
    await tap(t, find.text('Photos'));
    await tap(t, row('Add drive'));
    await tap(t, find.text('Use an app token'));
    final fields = find.byType(TextField);
    await t.enterText(fields.at(0), 'https://cloud.example');
    await t.enterText(fields.at(1), 'team');
    await t.enterText(fields.at(2), 'sample-app-token');
    expect(t.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    reject = true;
    await tap(t, find.text('Continue'));
    expect(auth.currentAccount!.baseUrl, 'https://home.example');
    expect(find.textContaining('Can’t open this account'), findsOneWidget);
    reject = false;
    spaces = ['a-123456', 'b-123456'];
    await tap(t, find.text('Continue'));
    expect(find.text('Photos · a-123456'), findsOneWidget);
    await tap(t, find.text('Photos · b-123456'));
    expect(find.text('team.txt'), findsOneWidget);
    expect(find.text('Photos · b-123456'), findsOneWidget);
    expect(auth.client!.source, 'b-123456');
    expect(auth.otherAccounts.single.baseUrl, 'https://home.example');
    expect(t.takeException(), isNull);
  });
}
