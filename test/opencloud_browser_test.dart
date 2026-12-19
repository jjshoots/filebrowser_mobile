import 'package:filebrowser_mobile/src/api/models.dart';
import 'package:filebrowser_mobile/src/api/opencloud_client.dart';
import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/transfers/transfer_service.dart';
import 'package:filebrowser_mobile/src/ui/browser_screen.dart';
import 'package:filebrowser_mobile/src/ui/destination_picker.dart';
import 'package:filebrowser_mobile/src/ui/share_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';
import 'support/l10n.dart';

class _ReadOnly extends OpenCloudClient {
  _ReadOnly([this.permissions = 'R'])
      : super(baseUrl: 'https://cloud.example.org');

  final String permissions;

  @override
  Future<FbUsage?> diskUsage({bool refresh = true}) async => null;
  @override
  Future<FbResource> listDirectory(String path) async => FbResource(
          path: path,
          name: 'Shared',
          size: 0,
          isDir: true,
          davPermissions: permissions,
          items: [
            FbResource(
                path: '/Book.pdf',
                name: 'Book.pdf',
                size: 64,
                isDir: false,
                davPermissions: 'R'),
          ]);
}

void main() {
  test('OpenCloud share and secure viewer permissions are independent', () {
    FbResource file(String flags) => FbResource(
        path: '/notes.txt',
        name: 'notes.txt',
        size: 24,
        isDir: false,
        davPermissions: flags);
    final reader = shareOptionsFor([file('S')]);
    expect(reader.canShareLink, isFalse);
    expect(reader.canSendFiles, isTrue);
    expect(shareOptionsFor([file('R')]).canShareLink, isTrue);
    final protected = file('SX');
    expect(shareOptionsFor([file('R'), protected]).canSendFiles, isFalse);
    expect(protected.activation, ResourceActivation.openExternally);
  });

  testWidgets('read-only folders never offer file changes', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await PreferencesStore.create();
    final client = _ReadOnly();
    final auth = FakeAuth(client,
        FbUser(username: 'Sam', canCreate: true, canModify: true), prefs);
    await tester.pumpWidget(MultiProvider(providers: [
      Provider.value(value: prefs),
      Provider(
          create: (_) => TransferService(), dispose: (_, s) => s.dispose()),
      ChangeNotifierProvider<AuthController>.value(value: auth),
    ], child: l10nWrap(const BrowserScreen())));
    await tester.pumpAndSettle();
    expect(find.byType(FloatingActionButton), findsNothing);
    await tester.tap(find.text('Book.pdf'));
    await tester.pumpAndSettle();
    expect(find.text(l10nEn.actionDelete), findsNothing);
    expect(find.text(l10nEn.actionRename), findsNothing);
    expect(find.text(l10nEn.actionDownload), findsOneWidget);
  });
  testWidgets('destination checks file and folder creation independently',
      (tester) async {
    tester.view.physicalSize = const Size(640, 1300);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    for (final flags in ['C', 'K', 'CK']) {
      for (final mixed in [false, true]) {
        final client = _ReadOnly(flags);
        await tester.pumpWidget(l10nWrap(DestinationPicker(
            key: UniqueKey(),
            client: client,
            needsFiles: mixed,
            needsFolders: true)));
        await tester.pumpAndSettle();
        final confirm = tester.widget<FilledButton>(
            find.byWidgetPredicate((w) => w is FilledButton).first);
        expect(confirm.onPressed != null,
            flags.contains('K') && (!mixed || flags.contains('C')));
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('destination picker rejects a read-only folder', (tester) async {
    await tester.pumpWidget(l10nWrap(DestinationPicker(client: _ReadOnly())));
    await tester.pumpAndSettle();
    expect(find.text(l10nEn.browserNewFolder), findsNothing);
    expect(
        tester
            .widget<FilledButton>(
                find.byWidgetPredicate((w) => w is FilledButton).first)
            .onPressed,
        isNull);
  });
}
