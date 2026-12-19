import 'package:filebrowser_mobile/src/auth/auth_controller.dart';
import 'package:filebrowser_mobile/src/data/preferences_store.dart';
import 'package:filebrowser_mobile/src/ui/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n.dart';

void main() {
  testWidgets('server selection fits at 320 dp with 200% text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final auth = AuthController(prefs: await PreferencesStore.create());
    addTearDown(auth.dispose);
    await auth.bootstrap();
    await tester.pumpWidget(l10nWrap(ChangeNotifierProvider.value(
      value: auth,
      child: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: const LoginScreen(),
        ),
      ),
    )));
    await tester.pumpAndSettle();

    final quantum = find.text('Quantum');
    expect(tester.getSemantics(quantum),
        isSemantics(label: 'Quantum', isSelected: true, hasTapAction: true));
    expect(find.text('Password'), findsOneWidget);
    final openCloud = find.text('OpenCloud');
    await tester.ensureVisible(openCloud);
    await tester.tap(openCloud);
    await tester.pumpAndSettle();
    expect(tester.getSemantics(openCloud),
        isSemantics(label: 'OpenCloud', isSelected: true, hasTapAction: true));

    expect(tester.getTopLeft(openCloud).dy,
        greaterThan(tester.getTopLeft(quantum).dy));
    expect(find.text('Sign in with OpenCloud'), findsOneWidget);
    expect(find.byType(TextFormField), findsOneWidget);
    final useToken = find.text('Use an app token');
    await tester.ensureVisible(useToken);
    await tester.pumpAndSettle();
    await tester.tap(useToken);
    await tester.pumpAndSettle();
    final tokenField = find.widgetWithText(TextField, 'App token');
    final showToken = find.byTooltip('Show app token');
    expect(tokenField, findsOneWidget);
    expect(find.textContaining('App Tokens'), findsOneWidget);
    await tester.ensureVisible(tokenField);
    await tester.enterText(tokenField, 'sample-app-token');
    await tester.pumpAndSettle();
    await tester.ensureVisible(showToken);
    await tester.pumpAndSettle();
    await tester.tap(showToken);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(tokenField).obscureText, isFalse);

    await tester.ensureVisible(quantum);
    await tester.pumpAndSettle();
    await tester.tap(quantum);
    await tester.pumpAndSettle();
    final password = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Password'),
    );
    expect(password.controller!.text, isEmpty);
    expect(password.obscureText, isTrue);
    expect(tester.takeException(), isNull);
  });
}
