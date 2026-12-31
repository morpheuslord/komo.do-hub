import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_exception.dart';
import '../../core/api/transport.dart';
import '../../features/auth/certificate_sheet.dart';
import '../../router.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../core/system_profile.dart';
import '../core/system_type.dart';
import '../registry.dart';
import '../state/systems.dart';
import 'browser_sign_in.dart';
import 'code_sheet.dart';
import 'connection_tile.dart' show confirmNewAddress;
import 'system_choices.dart';
import 'token_sheet.dart';

/// Adds a connection to a system, or changes any detail of a saved one: its
/// name, address, sign-in and certificate.
///
/// First the address is checked, which also tells how the system lets people
/// sign in. A change of the address or the sign-in is tried on the system
/// before it replaces what works.
class SystemEditorScreen extends ConsumerStatefulWidget {
  const SystemEditorScreen({super.key, this.typeId, this.systemId, this.address, this.name})
    : assert(typeId != null || systemId != null);

  /// The kind to add.
  final String? typeId;

  /// The saved connection to change.
  final String? systemId;

  /// Filled in already for a new one.
  final String? address;
  final String? name;

  @override
  ConsumerState<SystemEditorScreen> createState() => _SystemEditorScreenState();
}

class _SystemEditorScreenState extends ConsumerState<SystemEditorScreen> {
  final _form = GlobalKey<FormState>();
  final _address = TextEditingController();
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _tokenId = TextEditingController();
  final _tokenSecret = TextEditingController();

  late final SystemProfile? _saved = widget.systemId == null ? null : ref.read(systemsProvider).byId(widget.systemId!);
  late final SystemType _type = systemType(_saved?.type ?? widget.typeId!)!;
  late final String _id = _saved?.id ?? SystemsController.newId();

  SystemCredentials? _savedCredentials;
  SignInOptions? _options;
  SystemAuthMethod _method = SystemAuthMethod.password;
  SignInRealm? _realm;
  SignInRealm? _outside;

  /// The certificate decided on, null for none, and the server it was decided
  /// for. It says nothing about another address.
  ({String host, int port, String? sha256})? _pinned;

  String? get _pin {
    final p = _pinned;
    if (p == null) return null;
    try {
      final uri = _uri();
      return uri.host == p.host && uri.port == p.port ? p.sha256 : null;
    } on FormatException {
      return null;
    }
  }

  bool _allowHttp = false;
  bool _busy = false;
  bool _showSecret = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final s = _saved;
    if (s == null) {
      _address.text = widget.address ?? '';
      _name.text = widget.name ?? '';
      return;
    }
    _address.text = s.displayAddress;
    _name.text = s.name;
    _pinned = (host: s.address.host, port: s.address.port, sha256: s.pinnedCertSha256);
    _allowHttp = s.allowInsecureHttp;
    _method = s.method;
    unawaited(_loadSaved());
  }

  Future<void> _loadSaved() async {
    final c = await ref.read(systemsProvider.notifier).credentials(_id);
    if (!mounted) return;
    setState(() {
      _savedCredentials = c;
      _username.text = _bare(c?.username ?? _saved?.username ?? '');
      if (c != null && !c.tokenMadeHere) _tokenId.text = c.tokenId;
    });
    await _check(quiet: true);
  }

  @override
  void dispose() {
    for (final c in [_address, _name, _username, _password, _tokenId, _tokenSecret]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _isHttp => _address.text.trim().toLowerCase().startsWith('http://');

  Uri _uri() => systemAddress(_address.text, defaultPort: _type.defaultPort, example: _type.example);

  SystemProfile _profile() {
    final uri = _uri();
    final name = _name.text.trim();
    return SystemProfile(
      id: _id,
      type: _type.id,
      name: name.isEmpty ? uri.host : name,
      address: uri,
      method: _method,
      username: _saved?.username,
      allowInsecureHttp: uri.scheme == 'http' && _allowHttp,
      pinnedCertSha256: _pin,
      lastVersion: _saved?.lastVersion,
      paused: _saved?.paused ?? false,
    );
  }

  /// The user name without its realm, which has its own field.
  String _bare(String username) {
    final at = username.lastIndexOf('@');
    return at < 0 ? username : username.substring(0, at);
  }

  String _realmOf(String username) {
    final at = username.lastIndexOf('@');
    return at < 0 ? '' : username.substring(at + 1);
  }

  /// Runs [step], and when the certificate isn't trusted, lets the person
  /// compare it and runs [step] again.
  Future<void> _guard(Future<void> Function() step, {bool quiet = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await step();
    } on UntrustedCertificateException catch (e) {
      if (!quiet && await _askToTrust(e.host, e.port)) return _guard(step);
      if (mounted && quiet) setState(() => _error = e.message);
    } on PinMismatchException catch (e) {
      if (!quiet && await _askToTrust(e.host, e.port, pinned: e.pinned)) return _guard(step);
      if (mounted && quiet) setState(() => _error = e.message);
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on SystemException catch (e) {
      if (mounted) {
        setState(
          () => _error = e is AuthException
              ? '${_type.name} refused the sign-in: ${e.message}'
              : '${e.title}: ${e.message}',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _askToTrust(String host, int port, {String? pinned}) async {
    try {
      final cert = await probeCertificate(host, port);
      if (!mounted) return false;
      final decision = await showCertificateSheet(context, cert, host: host, pinned: pinned);
      if (!mounted) return false;
      if (decision == null) {
        setState(() => _error = "Not connected: the certificate wasn't trusted");
        return false;
      }
      setState(() => _pinned = (host: host, port: port, sha256: decision.pin));
      return true;
    } on SystemException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return false;
    }
  }

  /// Asks the system how it lets people sign in.
  Future<void> _check({bool quiet = false}) => _guard(quiet: quiet, () async {
    final client = _type.client(_profile(), const SystemCredentials());
    try {
      final options = await _type.options(client);
      if (!mounted) return;
      final known = _realmOf(_savedCredentials?.username ?? '');
      setState(() {
        _options = options;
        if (!options.methods.contains(_method)) _method = options.methods.first;
        _realm =
            options.passwordRealms.where((r) => r.id == known).firstOrNull ??
            options.passwordRealms.where((r) => r.isDefault).firstOrNull ??
            options.passwordRealms.firstOrNull;
        _outside =
            options.outsideRealms.where((r) => r.id == known).firstOrNull ??
            options.outsideRealms.where((r) => r.isDefault).firstOrNull ??
            options.outsideRealms.firstOrNull;
        if (_saved == null && options.outsideRealms.any((r) => r.isDefault)) _method = SystemAuthMethod.browser;
      });
    } finally {
      client.close();
    }
  });

  bool get _sameSystem {
    final s = _saved;
    return s != null && s.address == _uri() && s.method == _method;
  }

  /// Whether the fields still say what is saved, so it can be used again.
  bool get _keepsSignIn {
    final c = _savedCredentials;
    if (c == null || !_sameSystem) return false;
    return switch (_method) {
      SystemAuthMethod.token => _tokenSecret.text.isEmpty && _tokenId.text.trim() == c.tokenId,
      SystemAuthMethod.password => _password.text.isEmpty && _fullUsername() == c.username,
      SystemAuthMethod.browser => _outside == null || _outside!.id == _realmOf(c.username),
    };
  }

  String _fullUsername() {
    final typed = _username.text.trim();
    final realms = _options?.passwordRealms ?? const [];
    // Typed whole, like root@pam, or kept whole while the realms are unknown.
    if (realms.any((r) => r.id.isNotEmpty && typed.endsWith('@${r.id}'))) return typed;
    if (realms.isEmpty && _bare(_savedCredentials?.username ?? '') == typed) return _savedCredentials!.username;
    final realm = _realm?.id ?? '';
    return realm.isEmpty ? typed : '$typed@$realm';
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (!(_form.currentState?.validate() ?? false)) return;
    if (_isHttp && !_allowHttp) {
      setState(() => _error = 'Allow unencrypted HTTP to use an http:// address, or use https://');
      return;
    }
    if (_options == null) return _check();
    await _guard(() async {
      final controller = ref.read(systemsProvider.notifier);
      final profile = _profile();
      final asks = ref.read(systemsProvider).requests.containsKey(_id);
      if (_keepsSignIn && !asks && _pin == _saved!.pinnedCertSha256 && _allowHttp == _saved.allowInsecureHttp) {
        await controller.update(profile);
        if (mounted) _leave(profile, 'Saved');
        return;
      }
      final signIn = await _signIn(profile);
      if (signIn == null || !mounted) return;
      final (credentials, usedCode) = signIn;
      final old = _saved == null ? null : await controller.credentials(_id);
      final saved = await controller.save(profile, credentials);
      // A refused token is over already.
      if (old != null && old.tokenMadeHere && old.tokenId != credentials.tokenId && !asks) {
        // Another address can be another server, where the same id is another token.
        _saved!.address == saved.address ? await retireAppToken(saved, old, credentials) : tellTokenStays(_saved.name);
      }
      if (!mounted) return;
      _password.clear();
      _tokenSecret.clear();
      if (usedCode && !credentials.hasToken) await offerToken(context, saved);
      if (mounted) _leave(saved, 'Connected to ${_type.name} ${saved.lastVersion ?? ''}'.trim());
    });
  }

  void _leave(SystemProfile profile, String message) {
    showMessage(context, message);
    if (_saved == null) {
      context.go(Routes.control);
      unawaited(context.push(Routes.system(profile.id)));
    } else {
      context.pop();
    }
  }

  /// The credentials of the chosen method, and whether getting them took a
  /// code or an outside login that a token would spare next time.
  Future<(SystemCredentials, bool)?> _signIn(SystemProfile profile) async {
    final saved = _savedCredentials;
    final reuse = saved != null && _saved!.method == _method;
    Future<bool> goesThere() => confirmNewAddress(context, profile.name, _saved!.address, profile.address);
    switch (_method) {
      case SystemAuthMethod.token:
        if (_tokenSecret.text.isEmpty && reuse && _tokenId.text.trim() == saved.tokenId) {
          return await goesThere() ? (saved, false) : null;
        }
        return (_type.token(id: _tokenId.text.trim(), secret: _tokenSecret.text.trim()), false);
      case SystemAuthMethod.password:
        final username = _fullUsername();
        final kept = _password.text.isEmpty && reuse && username == saved.username;
        // The token made for this app still belongs to this account.
        if (kept && saved.hasToken && _saved.address == profile.address && !_asked) return (saved, false);
        final password = kept ? saved.password ?? '' : _password.text;
        if (password.isEmpty) throw const FormatException('Enter the password');
        if (kept && !await goesThere()) return null;
        final client = _type.client(profile, const SystemCredentials());
        try {
          switch (await _type.signIn(client, username: username, password: password)) {
            case SignInDone(:final credentials):
              return (credentials.copyWith(password: password), false);
            case final SignInNeedsCode code:
              if (!mounted) return null;
              final credentials = await askForCode(context, code, name: profile.name);
              return credentials == null ? null : (credentials.copyWith(password: password), true);
          }
        } finally {
          client.close();
        }
      case SystemAuthMethod.browser:
        final realm = _outside;
        if (realm == null) throw FormatException('${_type.name} has no outside login set up');
        final client = _type.client(profile, const SystemCredentials());
        try {
          final credentials = await signInWithBrowser(
            context,
            (back) => _type.browserLogin(client, realm, returnsTo: back),
            name: profile.name,
          );
          return credentials == null ? null : (credentials, true);
        } finally {
          client.close();
        }
    }
  }

  /// The system refused what is saved, so it has to be entered again.
  bool get _asked => ref.read(systemsProvider).requests.containsKey(_id);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final request = ref.watch(systemsProvider.select((s) => s.requests[_id]));
    final options = _options;
    return Scaffold(
      appBar: AppBar(title: Text(_saved == null ? 'Connect to ${_type.name}' : 'Edit ${_saved.name}')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(Space.x5, Space.x4, Space.x5, Space.x10),
                children: [
                  if (_saved == null) SystemHeader(mark: _type.mark, summary: _type.summary),
                  if (request != null) ...[
                    InlineNotice(request.message, tone: NoticeTone.info, margin: EdgeInsets.zero),
                    const SizedBox(height: Space.x4),
                  ],
                  FormText(
                    controller: _address,
                    label: 'Address',
                    hint: _type.example,
                    helper: 'Without https:// and a port, the app uses port ${_type.defaultPort}',
                    icon: Ic.globe,
                    keyboard: TextInputType.url,
                    onChanged: (_) => setState(() => _options = null),
                    validator: (_) {
                      try {
                        _uri();
                        return null;
                      } on FormatException catch (e) {
                        return e.message;
                      }
                    },
                  ),
                  if (_isHttp) ...[
                    const SizedBox(height: Space.x2),
                    InsecureHttpToggle(value: _allowHttp, onChanged: (v) => setState(() => _allowHttp = v)),
                  ],
                  const SizedBox(height: Space.x3),
                  FormText(controller: _name, label: 'Name', hint: 'Home ${_type.name}', icon: Ic.tag),
                  if (_pin != null) ...[
                    const SizedBox(height: Space.x3),
                    Row(
                      children: [
                        Icon(Ic.shieldCheck, size: 16, color: p.textMuted),
                        const SizedBox(width: Space.x2),
                        Expanded(
                          child: Text(
                            'You trust one certificate for it: ${shortFingerprint(_pin!)}',
                            style: context.text.bodySmall,
                          ),
                        ),
                        TextButton(
                          onPressed: _busy ? null : () => setState(() => _pinned = null),
                          child: const Text('Forget'),
                        ),
                      ],
                    ),
                  ],
                  if (options != null || _saved != null) ..._signInFields(context),
                  if (_error != null) ...[
                    const SizedBox(height: Space.x4),
                    Text(_error!, style: context.text.bodyMedium!.copyWith(color: p.tones.danger)),
                  ],
                  const SizedBox(height: Space.x5),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 1.5, color: p.onInk),
                          )
                        : Text(options == null ? 'Continue' : (_saved == null ? 'Connect' : 'Save')),
                  ),
                  const SizedBox(height: Space.x4),
                  if (_saved == null)
                    const SignInPromise()
                  else ...[
                    Text(
                      'A new address or sign-in is tried first. Until it works, what is saved stays as it is',
                      style: context.text.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _signInFields(BuildContext context) {
    final options = _options ?? SignInOptions(methods: [_method]);
    final keeps = _savedCredentials != null && _saved?.method == _method && !_asked;
    final eye = IconButton(
      tooltip: _showSecret ? 'Hide' : 'Show',
      icon: Icon(_showSecret ? Ic.eyeOff : Ic.eye, size: 18),
      onPressed: () => setState(() => _showSecret = !_showSecret),
    );
    Widget secret(TextEditingController controller, String label, {String? hint}) => TextFormField(
      controller: controller,
      obscureText: !_showSecret,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      validator: (v) => (v ?? '').isEmpty && !keeps ? 'Required' : null,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: keeps ? 'Leave empty to keep the saved one' : null,
        prefixIcon: const Icon(Ic.lock, size: 18),
        suffixIcon: eye,
      ),
    );
    Widget realms(List<SignInRealm> list, SignInRealm? value, ValueChanged<SignInRealm?> onChanged) =>
        DropdownButtonFormField<SignInRealm>(
          key: ValueKey(value?.id),
          initialValue: value,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Realm', prefixIcon: Icon(Ic.users, size: 18)),
          items: [
            for (final r in list)
              DropdownMenuItem(
                value: r,
                child: Text(r.label, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: _busy ? null : onChanged,
        );
    return [
      const SizedBox(height: Space.x5),
      if (options.methods.length > 1) ...[
        Text('Sign in with', style: context.text.labelMedium),
        const SizedBox(height: Space.x2),
        SegmentedButton<SystemAuthMethod>(
          showSelectedIcon: false,
          segments: [
            for (final m in options.methods)
              ButtonSegment(
                value: m,
                label: Text(switch (m) {
                  SystemAuthMethod.token =>
                    _type.tokenFields.secretLabel == 'Access token' ? 'Access token' : 'API token',
                  SystemAuthMethod.password => 'Password',
                  SystemAuthMethod.browser => 'Login page',
                }),
              ),
          ],
          selected: {_method},
          onSelectionChanged: _busy ? null : (s) => setState(() => _method = s.first),
        ),
        const SizedBox(height: Space.x4),
      ],
      ...switch (_method) {
        SystemAuthMethod.token => [
          if (_type.tokenFields.idLabel != null) ...[
            FormText(
              controller: _tokenId,
              label: _type.tokenFields.idLabel!,
              hint: _type.tokenFields.idHint,
              icon: Ic.key,
              mono: true,
              validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
            ),
            const SizedBox(height: Space.x3),
          ],
          secret(_tokenSecret, _type.tokenFields.secretLabel, hint: _type.tokenFields.secretHint),
          const SizedBox(height: Space.x2),
          Text(options.notes[SystemAuthMethod.token] ?? _type.tokenFields.where, style: context.text.bodySmall),
        ],
        SystemAuthMethod.password => [
          FormText(
            controller: _username,
            label: 'Username',
            icon: Ic.user,
            validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
          ),
          if (options.passwordRealms.length > 1) ...[
            const SizedBox(height: Space.x3),
            realms(options.passwordRealms, _realm, (r) => setState(() => _realm = r)),
          ],
          const SizedBox(height: Space.x3),
          secret(_password, 'Password'),
          const SizedBox(height: Space.x2),
          Text(
            options.notes[SystemAuthMethod.password] ??
                'If the account has a second factor, the app asks for it next. The password is saved encrypted on '
                    'this phone, so the app can sign you in again',
            style: context.text.bodySmall,
          ),
        ],
        SystemAuthMethod.browser => [
          if (options.outsideRealms.length > 1) ...[
            realms(options.outsideRealms, _outside, (r) => setState(() => _outside = r)),
            const SizedBox(height: Space.x3),
          ],
          Text(
            options.notes[SystemAuthMethod.browser] ??
                'The login page of ${_outside?.label ?? 'your provider'} opens in your browser. The app gets the '
                    'answer, never your password there',
            style: context.text.bodyMedium,
          ),
        ],
      },
    ];
  }
}

/// `ab12cd…` as `AB:12:CD:…`, enough to tell two certificates apart.
String shortFingerprint(String hex) {
  final clean = hex.toUpperCase();
  final pairs = [for (var i = 0; i + 1 < clean.length && i < 8; i += 2) clean.substring(i, i + 2)];
  return '${pairs.join(':')}…';
}
