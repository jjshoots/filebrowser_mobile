import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../api/filebrowser_client.dart';
import '../auth/auth_controller.dart';
import '../auth/secure_store.dart';
import 'ametsuyu_theme.dart';
import 'drive_picker.dart';

/// Sign in for one session or remember the account on this device.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.adding = false});

  final bool adding;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  late ServerType _serverType = _initialType();

  ServerType _initialType() {
    final current = context.read<AuthController>().serverType;
    if (!widget.adding) return current;
    return current == ServerType.quantum
        ? ServerType.openCloud
        : ServerType.quantum;
  }

  bool _adding = false;
  bool _useToken = false;
  bool get _browser => _serverType == ServerType.openCloud && !_useToken;
  DriveChangeError? _driveError;
  bool _obscure = true;
  bool _rememberMe = true;

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final auth = context.read<AuthController>();
    if (_adding || auth.stage == AuthStage.busy) return;
    if (!_form.currentState!.validate()) return;
    if (widget.adding || _browser) {
      setState(() {
        _adding = true;
        _driveError = null;
      });
      final route = ModalRoute.of(context);
      try {
        bool isOpen() => mounted && route?.isActive == true;
        final added = _browser
            ? await auth.signInWithBrowser(
                baseUrl: _url.text,
                rememberMe: _rememberMe,
                isOpen: isOpen,
                chooseSource: (account, drives) =>
                    _chooseSource(drives, account),
              )
            : await auth.addDrive(
                baseUrl: _url.text,
                username: _user.text,
                password: _pass.text,
                serverType: _serverType,
                rememberMe: _rememberMe,
                isOpen: isOpen,
                chooseSource: _chooseSource,
              );
        if (widget.adding && added && mounted && route?.isCurrent == true) {
          Navigator.pop(context);
        }
      } on DriveChangeError catch (error) {
        if (mounted) setState(() => _driveError = error);
      } finally {
        if (mounted) setState(() => _adding = false);
      }
      return;
    }
    await auth.beginSetup(
      baseUrl: _url.text,
      username: _user.text,
      password: _pass.text,
      serverType: _serverType,
      rememberMe: _rememberMe,
    );
  }

  Future<String?> _chooseSource(Map<String, String> drives,
      [DriveAccount? verified]) {
    final loc = AppLocalizations.of(context);
    final account = verified ??
        (
          baseUrl: FileBrowserClient.normalizeBase(_url.text),
          username: _user.text,
          serverType: _serverType
        );
    return showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
              _serverType == ServerType.openCloud
                  ? loc.sourceSelectSpaceTitle
                  : loc.sourceSelectTitle,
              style: Theme.of(sheet).textTheme.titleLarge),
          Flexible(
              child: DriveList(
            account: account,
            drives: drives.keys.toList(),
            labelFor: (id) => driveLabel(drives, id),
            onSelected: (id) => Navigator.pop(sheet, id),
          )),
        ]),
      ),
    );
  }

  void _selectServerType(Set<ServerType> selection) {
    _pass.clear();
    setState(() {
      _driveError = null;
      _serverType = selection.single;
      _useToken = false;
      _obscure = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final auth = context.watch<AuthController>();
    final busy = _adding || auth.stage == AuthStage.busy;
    final error = _browser && _driveError == DriveChangeError.signIn
        ? loc.loginBrowserError
        : _driveError != null
            ? driveError(loc, _driveError!)
            : auth.error;
    final openCloud = _serverType == ServerType.openCloud;
    final stackOptions = MediaQuery.textScalerOf(context).scale(14) > 18;
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: widget.adding ? AppBar(title: Text(loc.addDrive)) : null,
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
                  if (!widget.adding) ...[
                    const AmetsuyuAvatar(size: 112),
                    const SizedBox(height: 20),
                    Text(loc.appTitle,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineLarge),
                    const SizedBox(height: 6),
                    Text(loc.loginTitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colors.onSurfaceVariant)),
                    const SizedBox(height: 24),
                  ],
                  Semantics(
                    container: true,
                    explicitChildNodes: true,
                    label: loc.loginServerTypeLabel,
                    child: SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ServerType>(
                        direction:
                            stackOptions ? Axis.vertical : Axis.horizontal,
                        expandedInsets: stackOptions ? null : EdgeInsets.zero,
                        segments: [
                          ButtonSegment(
                            value: ServerType.quantum,
                            label: Text(loc.loginServerTypeQuantum,
                                textAlign: TextAlign.center),
                          ),
                          ButtonSegment(
                            value: ServerType.openCloud,
                            label: Text(loc.loginServerTypeOpenCloud,
                                textAlign: TextAlign.center),
                          ),
                        ],
                        selected: {_serverType},
                        onSelectionChanged: busy ? null : _selectServerType,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _url,
                    enabled: !busy,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.dns_outlined),
                      labelText: loc.loginServerUrlLabel,
                      hintText: loc.loginServerUrlHint,
                    ),
                    textInputAction:
                        _browser ? TextInputAction.done : TextInputAction.next,
                    onFieldSubmitted: _browser ? (_) => _submit() : null,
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
                  if (_browser)
                    Text(loc.loginBrowserHint,
                        style: Theme.of(context)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(color: colors.onSurfaceVariant))
                  else ...[
                    TextFormField(
                      controller: _user,
                      enabled: !busy,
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
                      key: ValueKey(_serverType),
                      controller: _pass,
                      enabled: !busy,
                      obscureText: _obscure,
                      autofillHints:
                          openCloud ? null : const [AutofillHints.password],
                      autocorrect: false,
                      enableSuggestions: false,
                      onFieldSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        labelText: openCloud
                            ? loc.loginAppTokenLabel
                            : loc.loginPasswordLabel,
                        suffixIcon: IconButton(
                          icon: Icon(_obscure
                              ? Icons.visibility
                              : Icons.visibility_off),
                          tooltip: openCloud
                              ? (_obscure
                                  ? loc.loginShowAppToken
                                  : loc.loginHideAppToken)
                              : (_obscure
                                  ? loc.loginShowPassword
                                  : loc.loginHidePassword),
                          onPressed: busy
                              ? null
                              : () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                      validator: (v) => (v == null || v.isEmpty)
                          ? loc.loginValidationRequired
                          : null,
                    ),
                    if (openCloud)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                          child: Text(
                            loc.loginAppTokenHint,
                            style:
                                Theme.of(context).textTheme.bodySmall!.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                          ),
                        ),
                      ),
                  ],
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    title: Text(loc.loginRemember),
                    subtitle: Text(widget.adding
                        ? loc.driveRememberHint
                        : loc.loginRememberHint),
                    value: _rememberMe,
                    onChanged:
                        busy ? null : (v) => setState(() => _rememberMe = v!),
                  ),
                  const SizedBox(height: 12),
                  if (error != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: SelectableText(error,
                          style: TextStyle(color: colors.error)),
                    ),
                    const SizedBox(height: 12),
                  ],
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: busy ? null : _submit,
                      child: busy && ModalRoute.isCurrentOf(context) != false
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              _browser ? loc.loginBrowser : loc.loginContinue,
                              textAlign: TextAlign.center),
                    ),
                  ),
                  if (openCloud)
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                                _useToken = !_useToken;
                                _pass.clear();
                                _obscure = true;
                                _driveError = null;
                              }),
                      child: Text(
                          _browser ? loc.loginUseAppToken : loc.loginUseBrowser,
                          textAlign: TextAlign.center),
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

/// Saved accounts still require a successful unlock before opting in.
class LockScreen extends StatefulWidget {
  const LockScreen({super.key});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  bool _staySignedIn = true;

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
                    Text(auth.error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: CheckboxListTile(
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(loc.lockStaySignedIn),
                      subtitle: Text(loc.lockStaySignedInHint),
                      value: _staySignedIn,
                      onChanged: busy
                          ? null
                          : (v) => setState(() => _staySignedIn = v!),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: busy
                          ? null
                          : () => auth.unlockWithBiometrics(
                              staySignedIn: _staySignedIn),
                      icon: const Icon(Icons.fingerprint),
                      label: Text(loc.lockUnlock),
                    ),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => auth.signOut(forget: true),
                    child: Text(loc.lockUseDifferentServer),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Choose a drive before browsing.
class SourceSelectScreen extends StatelessWidget {
  const SourceSelectScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final loc = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(auth.serverType == ServerType.openCloud
            ? loc.sourceSelectSpaceTitle
            : loc.sourceSelectTitle),
      ),
      body: DriveList(
        account: auth.currentAccount,
        drives: auth.availableSources,
        onSelected: auth.selectSource,
        labelFor: auth.sourceLabel,
      ),
    );
  }
}

class DriveList extends StatelessWidget {
  const DriveList({
    super.key,
    required this.drives,
    required this.onSelected,
    required this.account,
    this.labelFor,
  });

  final List<String> drives;
  final ValueChanged<String> onSelected;
  final DriveAccount? account;
  final String Function(String)? labelFor;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      shrinkWrap: true,
      padding: const EdgeInsets.all(16),
      itemCount: drives.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        final drive = drives[i];
        return DriveTile(
          account: account,
          label: labelFor?.call(drive) ?? drive,
          onTap: () => onSelected(drive),
        );
      },
    );
  }
}
