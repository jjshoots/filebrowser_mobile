import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../api/filebrowser_client.dart';
import '../auth/auth_controller.dart';
import 'ametsuyu_theme.dart';

/// First-run setup: enter server URL + credentials. After a successful login
/// they're stored securely and future opens use the biometric lock screen.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    await context.read<AuthController>().beginSetup(
          baseUrl: _url.text,
          username: _user.text,
          password: _pass.text,
        );
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final auth = context.watch<AuthController>();
    final busy = auth.stage == AuthStage.busy;

    return Scaffold(
      body: SafeArea(
          child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Form(
              key: _form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const AmetsuyuAvatar(size: 112),
                  const SizedBox(height: 20),
                  Text(loc.appTitle,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineLarge),
                  const SizedBox(height: 6),
                  Text(loc.loginTitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant)),
                  const SizedBox(height: 32),
                  TextFormField(
                    controller: _url,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.dns_outlined),
                      labelText: loc.loginServerUrlLabel,
                      hintText: loc.loginServerUrlHint,
                    ),
                    textInputAction: TextInputAction.next,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) {
                        return loc.loginValidationRequired;
                      }
                      if (!FileBrowserClient.isAllowedBaseUrl(v)) {
                        return loc.loginValidationHttpsOnly;
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _user,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.username],
                    decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.person_outline_rounded),
                        labelText: loc.loginUsernameLabel),
                    autocorrect: false,
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? loc.loginValidationRequired
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _pass,
                    obscureText: _obscure,
                    autofillHints: const [AutofillHints.password],
                    onFieldSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.lock_outline_rounded),
                      labelText: loc.loginPasswordLabel,
                      suffixIcon: IconButton(
                        icon: Icon(
                            _obscure ? Icons.visibility : Icons.visibility_off),
                        tooltip: _obscure
                            ? loc.loginShowPassword
                            : loc.loginHidePassword,
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                    validator: (v) => (v == null || v.isEmpty)
                        ? loc.loginValidationRequired
                        : null,
                  ),
                  const SizedBox(height: 24),
                  if (auth.error != null) ...[
                    Text(auth.error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                    const SizedBox(height: 12),
                  ],
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: busy ? null : _submit,
                      child: busy
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(loc.loginContinue),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      )),
    );
  }
}

/// Shown on subsequent launches: a single button to unlock with biometrics.
class LockScreen extends StatelessWidget {
  const LockScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final auth = context.watch<AuthController>();
    final busy = auth.stage == AuthStage.busy;
    return Scaffold(
      body: SafeArea(
          child: Center(
              child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AmetsuyuAvatar(size: 120),
            const SizedBox(height: 16),
            Text(loc.lockTitle,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 24),
            if (auth.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(auth.error!,
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: busy
                  ? null
                  : () => context.read<AuthController>().unlockWithBiometrics(),
              icon: const Icon(Icons.fingerprint),
              label: Text(loc.lockUnlock),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () => context.read<AuthController>().signOut(forget: true),
              child: Text(loc.lockUseDifferentServer),
            ),
          ],
        ),
      ))),
    );
  }
}

/// Shown after login when the server exposes several sources and none is
/// remembered: a simple list to pick the one to browse. The choice is persisted
/// (see [AuthController.selectSource]) and restored on later launches.
class SourceSelectScreen extends StatelessWidget {
  const SourceSelectScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final sources = auth.availableSources;
    return Scaffold(
      appBar:
          AppBar(title: Text(AppLocalizations.of(context).sourceSelectTitle)),
      body: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: sources.length,
        separatorBuilder: (_, __) => const SizedBox(height: 6),
        itemBuilder: (_, i) => Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              minTileHeight: 76,
              leading: const CircleAvatar(child: Icon(Icons.storage_rounded)),
              title: Text(sources[i]),
              trailing: const Icon(Icons.chevron_right),
              onTap: () =>
                  context.read<AuthController>().selectSource(sources[i]),
            )),
      ),
    );
  }
}
