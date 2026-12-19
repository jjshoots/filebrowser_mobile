import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import 'auth/auth_controller.dart';
import 'data/local_tree.dart';
import 'data/preferences_store.dart';
import 'transfers/transfer_service.dart';
import 'ui/ametsuyu_theme.dart';
import 'ui/browser_screen.dart';
import 'ui/login_screen.dart';

class FileBrowserApp extends StatelessWidget {
  const FileBrowserApp({super.key, required this.prefs});

  /// Pre-resolved preferences store (see [main]); injected via Provider.value
  /// since its async creation is awaited during bootstrap, before runApp.
  final PreferencesStore prefs;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<PreferencesStore>.value(value: prefs),
        // One instance: the browser walks picked folders with it and the
        // transfer service reads their files and releases their grants.
        Provider<LocalTree>(create: (_) => ChannelLocalTree()),
        Provider<TransferService>(
          create: (ctx) =>
              TransferService(localTree: ctx.read<LocalTree>(), prefs: prefs)
                ..init(),
          dispose: (_, service) => service.dispose(),
        ),
        ChangeNotifierProvider<AuthController>(
          create: (ctx) => AuthController(
            prefs: prefs,
            onSessionReady: ctx.read<TransferService>().bindSession,
            onSwitch: ctx.read<TransferService>().prepareAccountSwitch,
            onForget: ctx.read<TransferService>().purgeAll,
          )..bootstrap(),
        ),
      ],
      child: const SessionApp(),
    );
  }
}

/// Clear pushed file viewers and dialogs when the session ends.
class SessionApp extends StatelessWidget {
  const SessionApp({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.select((AuthController auth) =>
        (auth.stage == AuthStage.authenticated, auth.currentAccount));
    return MaterialApp(
      key: ValueKey(session),
      onGenerateTitle: (ctx) => AppLocalizations.of(ctx).appTitle,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      debugShowCheckedModeBanner: false,
      theme: ametsuyuTheme(Brightness.light),
      darkTheme: ametsuyuTheme(Brightness.dark),
      builder: (context, child) {
        final dark = Theme.of(context).brightness == Brightness.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
              .copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarContrastEnforced: false,
          ),
          child: child!,
        );
      },
      home: const _AuthGate(),
    );
  }
}

/// Routes between setup, lock, and the browser based on [AuthStage].
class _AuthGate extends StatelessWidget {
  const _AuthGate();

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    switch (auth.stage) {
      case AuthStage.needsSetup:
        return const LoginScreen();
      case AuthStage.locked:
        return const LockScreen();
      case AuthStage.needsSource:
        return const SourceSelectScreen();
      case AuthStage.authenticated:
        return const BrowserScreen();
      case AuthStage.busy:
        return const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        );
    }
  }
}
