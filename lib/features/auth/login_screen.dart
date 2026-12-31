import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_exception.dart';
import '../../core/api/auth_api.dart';
import '../../core/api/credentials.dart';
import '../../core/api/signing.dart';
import '../../core/api/transport.dart';
import '../../core/models/profile.dart';
import '../../router.dart';
import '../../state/session.dart';
import '../../state/settings.dart';
import '../../systems/ui/connection_tile.dart' show confirmNewAddress;
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/privacy_link.dart';
import '../../ui/widgets/surfaces.dart';
import 'certificate_sheet.dart';

/// Connects to a Komodo Core: the address, then an api key, a password
/// login or a signing key.
///
/// For a saved server that needs the person again, only what is missing is
/// asked: the rest is filled in from the [SignInRequest].
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.addMode = false, this.request, this.edit});

  /// Adding another server while signed in to one.
  final bool addMode;

  /// The saved server to sign in to. Without it, the one the last session
  /// ended on, if it needs the person.
  final SignInRequest? request;

  /// The saved server to change. Its new details are tried on Komodo Core
  /// before they replace what is saved.
  final ServerProfile? edit;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _address = TextEditingController();
  final _name = TextEditingController();
  final _apiKey = TextEditingController();
  final _apiSecret = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _totp = TextEditingController();
  final _privateKey = TextEditingController();

  AuthMethod _method = AuthMethod.apiKey;
  bool _allowHttp = false;
  bool _busy = false;
  bool _showSecret = false;
  String? _error;

  /// The certificate decided on in this form, null for none, and the server
  /// it was decided for. It says nothing about another address.
  ({String host, int port, String? sha256})? _pin;

  /// A key pair made on this phone, waiting to be added in Komodo.
  Uint8List? _generatedSeed;
  String? _generatedPublic;
  bool _pasteKey = false;

  /// A password login waiting for its TOTP code.
  LocalLogin? _pendingLogin;

  /// The saved server being signed in to again, while only its missing part
  /// is on screen.
  SignInRequest? _request;

  /// What is saved for the server being edited, to keep what isn't changed.
  Credentials? _kept;

  @override
  void initState() {
    super.initState();
    final edit = widget.edit;
    if (edit != null) {
      unawaited(_fillSaved(edit));
      return;
    }
    final session = ref.read(sessionProvider);
    final request = widget.request ?? (session is SignedOut ? session.request : null);
    if (request != null) _fill(request);
  }

  /// Fills the form in with everything saved but the secrets.
  Future<void> _fillSaved(ServerProfile profile) async {
    _address.text = profile.displayAddress;
    _name.text = profile.name;
    _method = profile.method;
    _allowHttp = profile.allowInsecureHttp;
    _pin = (host: profile.address.host, port: profile.address.port, sha256: profile.pinnedCertSha256);
    _username.text = profile.username ?? '';
    final saved = await ref.read(vaultProvider).credentials(profile.id);
    if (!mounted) return;
    setState(() {
      _kept = saved;
      if (saved is ApiKeyCredentials) _apiKey.text = saved.key;
      if (saved is JwtCredentials) _username.text = saved.username;
    });
    if (saved is SigningKeyCredentials) await _useSeed(saved.seed);
  }

  /// Whether an empty secret means the saved one.
  bool get _keepsSecret => switch (_kept) {
    ApiKeyCredentials() => _method == AuthMethod.apiKey,
    JwtCredentials(:final canSignIn) => _method == AuthMethod.password && canSignIn,
    _ => false,
  };

  /// Fills the form in from [r] and leaves only the missing part to enter.
  void _fill(SignInRequest r) {
    final profile = r.profile;
    final saved = r.saved;
    _request = r;
    _error = null;
    _busy = false;
    _address.text = profile.displayAddress;
    _name.text = profile.name;
    _method = profile.method;
    _allowHttp = profile.allowInsecureHttp;
    _pin = (host: profile.address.host, port: profile.address.port, sha256: profile.pinnedCertSha256);
    _pendingLogin?.dispose();
    _pendingLogin = r.login;
    _totp.clear();
    _username.text = profile.username ?? (saved is JwtCredentials ? saved.username : '');
    // The password is needed only to finish the login it was accepted for.
    _password.text = r.login != null && saved is JwtCredentials ? saved.password ?? '' : '';
    _apiKey.text = saved is ApiKeyCredentials ? saved.key : '';
    _apiSecret.clear();
    if (saved is SigningKeyCredentials) {
      _pasteKey = false;
      unawaited(_useSeed(saved.seed));
    }
  }

  @override
  void dispose() {
    for (final c in [_address, _name, _apiKey, _apiSecret, _username, _password, _totp, _privateKey]) {
      c.dispose();
    }
    _pendingLogin?.dispose();
    super.dispose();
  }

  bool get _isHttp => _address.text.trim().toLowerCase().startsWith('http://');

  ServerProfile _profile() {
    final address = normaliseAddress(_address.text);
    var name = _name.text.trim().isEmpty ? address.host : _name.text.trim();
    // Reconnecting a saved server keeps its profile instead of adding another.
    final session = ref.read(sessionProvider);
    final saved = switch (session) {
      SignedOut(:final profiles) => profiles,
      SignedIn(:final profiles) => profiles,
      SessionLoading() => const <ServerProfile>[],
    };
    final existing = widget.edit ?? saved.where((p) => p.address == address).firstOrNull;
    if (_name.text.trim().isEmpty && existing != null) name = existing.name;
    final r = Random.secure();
    final id = existing?.id ?? List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    return ServerProfile(
      id: id,
      name: name,
      address: address,
      method: _method,
      allowInsecureHttp: address.scheme == 'http' && _allowHttp,
      pinnedCertSha256: _pinFor(address.host, address.port, existing),
      username: _method == AuthMethod.password ? _username.text.trim() : null,
    );
  }

  String? _pinFor(String host, int port, ServerProfile? saved) {
    final pin = _pin;
    return pin != null && pin.host == host && pin.port == port ? pin.sha256 : saved?.pinnedCertSha256;
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    setState(() => _error = null);
    if (!(_form.currentState?.validate() ?? false)) return;
    if (_isHttp && !_allowHttp) {
      setState(() {
        _request = null;
        _error = 'Allow unencrypted HTTP to connect to an http:// address, or use https://';
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final profile = _profile();
      final reused = switch (_method) {
        AuthMethod.apiKey => _kept is ApiKeyCredentials && _apiSecret.text.isEmpty,
        AuthMethod.password => _kept is JwtCredentials && _password.text.isEmpty,
        // Only a signature leaves the phone, and it names its server.
        AuthMethod.signingKey => false,
      };
      if (widget.edit != null && reused) {
        if (!await confirmNewAddress(context, profile.name, widget.edit!.address, profile.address) || !mounted) return;
      }
      final creds = await _credentials(profile);
      if (creds == null) return; // Waiting for the TOTP code.
      if (widget.edit != null) {
        await ref.read(sessionProvider.notifier).saveEdited(profile, creds);
        if (!mounted) return;
        showMessage(context, 'Saved');
        context.pop();
        return;
      }
      final version = await ref.read(sessionProvider.notifier).connect(profile, creds);
      if (!mounted) return;
      _password.clear();
      unawaited(HapticFeedback.lightImpact());
      showMessage(context, 'Connected to Komodo $version');
      if (widget.addMode) context.go('/overview');
    } on UntrustedCertificateException catch (e) {
      await _offerPin(e.host, e.port, null);
    } on PinMismatchException catch (e) {
      await _offerPin(e.host, e.port, e.pinned);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    } on KomodoException catch (e) {
      setState(
        () => _error = e is AuthException
            ? 'Komodo Core refused these credentials: ${e.message}'
            : '${e.title}: ${e.message}',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The credentials of the chosen method, or null when a second factor is
  /// still needed.
  Future<Credentials?> _credentials(ServerProfile profile) async {
    switch (_method) {
      case AuthMethod.apiKey:
        final kept = _kept;
        final secret = _apiSecret.text.trim();
        return ApiKeyCredentials(
          key: _apiKey.text.trim(),
          secret: secret.isEmpty && kept is ApiKeyCredentials ? kept.secret : secret,
        );
      case AuthMethod.signingKey:
        final seed = _pasteKey ? parsePrivateKey(_privateKey.text) : _generatedSeed;
        if (seed == null) throw const FormatException('Create a key first, or paste one');
        return SigningKeyCredentials(seed: seed);
      case AuthMethod.password:
        final username = _username.text.trim();
        final kept = _kept;
        final password = _password.text.isEmpty && kept is JwtCredentials ? kept.password ?? '' : _password.text;
        // A login belongs to the server that accepted the password: its token
        // must not go to an address typed in since.
        if (_pendingLogin != null && _pendingLogin!.profile.address != profile.address) _setPending(null);
        final pending = _pendingLogin;
        if (pending != null) {
          try {
            final result = await pending.completeTotp(_totp.text);
            if (result is LoginSuccess) {
              _setPending(null);
              return JwtCredentials(jwt: result.jwt, username: username, password: password);
            }
          } on AuthException catch (e) {
            // A wrong code can be corrected. Once the login itself ran out,
            // a new one is needed first.
            if (!e.message.contains('Log in again')) rethrow;
            _setPending(null);
          }
        }
        final login = LocalLogin(profile);
        final LoginResult result;
        try {
          result = await login.login(username, password);
        } catch (_) {
          login.dispose();
          rethrow;
        }
        switch (result) {
          case LoginSuccess(:final jwt):
            login.dispose();
            return JwtCredentials(jwt: jwt, username: username, password: password);
          case LoginNeedsTotp():
            _totp.clear();
            _setPending(login);
            if (pending != null) throw const FormatException('That sign-in ran out. Enter a new code');
            return null;
          case LoginNeedsPasskey():
            login.dispose();
            throw const FormatException(
              'This account confirms sign-ins with a passkey, which the app can’t do. '
              'Use an api key or a signing key instead',
            );
        }
    }
  }

  void _setPending(LocalLogin? login) {
    _pendingLogin?.dispose();
    if (!mounted) {
      login?.dispose();
      return;
    }
    setState(() => _pendingLogin = login);
  }

  Future<void> _offerPin(String host, int port, String? pinned) async {
    try {
      final cert = await probeCertificate(host, port);
      if (!mounted) return;
      final decision = await showCertificateSheet(context, cert, host: host, pinned: pinned);
      if (decision == null) {
        setState(() => _error = "Not connected: the certificate wasn't trusted");
        return;
      }
      _pin = (host: host, port: port, sha256: decision.pin);
      setState(() => _busy = false);
      await _submit();
    } on KomodoException catch (e) {
      setState(() => _error = e.message);
    }
  }

  void _generateKey() => unawaited(_useSeed(RequestSigner.generateSeed()));

  Future<void> _useSeed(Uint8List seed) async {
    final signer = await RequestSigner.fromSeed(seed);
    if (!mounted) return;
    setState(() {
      _generatedSeed = seed;
      _generatedPublic = signer.publicKeySpki;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final session = ref.watch(sessionProvider);
    final saved = session is SignedOut ? session.profiles : const <ServerProfile>[];
    final request = _request;
    ref.listen(sessionProvider, (previous, next) {
      if (widget.addMode || next is! SignedOut) return;
      final ended = next.request;
      final known = previous is SignedOut ? previous.request : null;
      if (ended != null && !identical(ended, known)) setState(() => _fill(ended));
    });

    return Scaffold(
      appBar: widget.addMode
          ? AppBar(
              title: Text(
                widget.edit != null
                    ? 'Edit ${widget.edit!.name}'
                    : (request == null ? 'Add a Komodo server' : 'Sign in again'),
              ),
            )
          : null,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(Space.x5, Space.x6, Space.x5, Space.x10),
                children: [
                  if (!widget.addMode) ...[
                    const Align(alignment: Alignment.centerLeft, child: AppMark(size: 44)),
                    const SizedBox(height: Space.x5),
                  ],
                  if (request != null)
                    ..._requestHeader(context, request)
                  else if (!widget.addMode) ...[
                    Text('Connect to Komodo', style: context.text.headlineMedium),
                    const SizedBox(height: Space.x2),
                    Text(
                      'Manage the servers, stacks and containers of your Komodo Core from your phone',
                      style: context.text.bodyMedium!.copyWith(color: p.textSecondary),
                    ),
                    const SizedBox(height: Space.x6),
                  ],
                  if (request == null && saved.isNotEmpty && !widget.addMode) ...[
                    Text('Saved servers', style: context.text.titleSmall!.copyWith(color: p.textSecondary)),
                    const SizedBox(height: Space.x2),
                    for (final s in saved) ...[
                      _SavedServer(
                        profile: s,
                        onNeedsPerson: (r) {
                          if (mounted) setState(() => _fill(r));
                        },
                      ),
                      const SizedBox(height: Space.x2),
                    ],
                    const SizedBox(height: Space.x4),
                    Text('Or connect another', style: context.text.titleSmall!.copyWith(color: p.textSecondary)),
                    const SizedBox(height: Space.x3),
                  ],
                  if (request == null) ...[
                    _field(
                      controller: _address,
                      label: 'Komodo Core address',
                      hint: 'https://komodo.example.com',
                      icon: Ic.globe,
                      keyboard: TextInputType.url,
                      onChanged: (_) => setState(() {}),
                      validator: (v) {
                        try {
                          normaliseAddress(v ?? '');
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
                    _field(controller: _name, label: 'Name (optional)', hint: 'Home lab', icon: Ic.tag),
                    const SizedBox(height: Space.x5),
                    Text('Sign in with', style: context.text.labelMedium),
                    const SizedBox(height: Space.x2),
                    SegmentedButton<AuthMethod>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: AuthMethod.apiKey, label: Text('API key')),
                        ButtonSegment(value: AuthMethod.password, label: Text('Password')),
                        ButtonSegment(value: AuthMethod.signingKey, label: Text('Signing key')),
                      ],
                      selected: {_method},
                      onSelectionChanged: _busy
                          ? null
                          : (s) => setState(() {
                              _method = s.first;
                              _error = null;
                              _pendingLogin?.dispose();
                              _pendingLogin = null;
                            }),
                    ),
                    const SizedBox(height: Space.x4),
                  ],
                  ..._methodFields(context),
                  if (_error != null) ...[
                    const SizedBox(height: Space.x4),
                    Text(_error!, style: context.text.bodyMedium!.copyWith(color: p.tones.danger)),
                  ],
                  const SizedBox(height: Space.x5),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 1.5, color: p.onInk),
                          )
                        : Text(
                            _pendingLogin != null
                                ? 'Verify code'
                                : (request != null ? 'Sign in' : (widget.edit != null ? 'Save' : 'Connect')),
                          ),
                  ),
                  if (request != null) ...[
                    const SizedBox(height: Space.x2),
                    TextButton(
                      onPressed: _busy ? null : () => setState(() => _request = null),
                      child: Text(widget.addMode ? 'Change server details' : 'Change details or pick another server'),
                    ),
                  ],
                  const SizedBox(height: Space.x4),
                  Row(
                    children: [
                      Icon(Ic.lock, size: 14, color: p.textMuted),
                      const SizedBox(width: Space.x2),
                      Expanded(
                        child: Text(
                          'Your sign-in is saved encrypted on this phone and sent only to the server you add',
                          style: context.text.bodySmall!.copyWith(color: p.textMuted),
                        ),
                      ),
                    ],
                  ),
                  if (!widget.addMode) ...[
                    const SizedBox(height: Space.x5),
                    OutlinedButton.icon(
                      onPressed: () => context.push(Routes.control),
                      icon: const Icon(Ic.layoutGrid, size: 18),
                      label: const Text('Portainer, Proxmox and other systems'),
                    ),
                  ],
                  const SizedBox(height: Space.x8),
                  Text(
                    'App by Morpheuslord',
                    textAlign: TextAlign.center,
                    style: monoStyle(context, size: 11, color: p.textMuted),
                  ),
                  TextButton(onPressed: () => openPrivacyPolicy(context), child: const Text('Privacy policy')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _requestHeader(BuildContext context, SignInRequest r) => [
    Text('Sign in to ${r.profile.name}', style: context.text.headlineMedium),
    const SizedBox(height: Space.x2),
    Text(
      '${r.profile.displayAddress} · ${r.profile.method.label}',
      style: context.text.bodyMedium!.copyWith(color: context.palette.textSecondary),
    ),
    const SizedBox(height: Space.x4),
    InlineNotice(r.message, tone: NoticeTone.info, margin: EdgeInsets.zero),
    const SizedBox(height: Space.x5),
  ];

  List<Widget> _methodFields(BuildContext context) {
    final p = context.palette;
    final eye = IconButton(
      tooltip: _showSecret ? 'Hide' : 'Show',
      icon: Icon(_showSecret ? Ic.eyeOff : Ic.eye, size: 18),
      onPressed: () => setState(() => _showSecret = !_showSecret),
    );
    String? required(String? v) => (v == null || v.trim().isEmpty) ? 'Required' : null;
    final keeps = _keepsSecret;
    String? secret(String? v) => keeps ? null : required(v);
    final kept = keeps
        ? [
            const SizedBox(height: Space.x2),
            Text('Leave it empty to keep the saved one', style: context.text.bodySmall),
          ]
        : const <Widget>[];
    switch (_method) {
      case AuthMethod.apiKey:
        return [
          _field(controller: _apiKey, label: 'API key', icon: Ic.key, validator: required, mono: true),
          const SizedBox(height: Space.x3),
          _field(
            controller: _apiSecret,
            label: 'API secret',
            icon: Ic.lock,
            obscure: !_showSecret,
            suffix: eye,
            validator: secret,
            autofocus: _request?.saved is ApiKeyCredentials,
            mono: true,
          ),
          ...kept,
          const SizedBox(height: Space.x2),
          Text('Create one in Komodo under your profile, then Api keys', style: context.text.bodySmall),
        ];
      case AuthMethod.password:
        if (_pendingLogin != null) {
          return [
            Text('Enter the code from your authenticator app', style: context.text.bodyMedium),
            const SizedBox(height: Space.x3),
            _field(
              controller: _totp,
              label: 'Six digit code',
              icon: Ic.shieldCheck,
              keyboard: TextInputType.number,
              autofocus: true,
              mono: true,
              validator: (v) => (v ?? '').replaceAll(' ', '').length < 6 ? 'Enter the code' : null,
            ),
          ];
        }
        return [
          _field(controller: _username, label: 'Username', icon: Ic.user, validator: required),
          const SizedBox(height: Space.x3),
          _field(
            controller: _password,
            label: 'Password',
            icon: Ic.lock,
            obscure: !_showSecret,
            suffix: eye,
            validator: secret,
            autofocus: _request != null && _username.text.isNotEmpty,
          ),
          ...kept,
          const SizedBox(height: Space.x2),
          Text(
            'Saved encrypted on this phone, so the app can sign you in again when the session ends',
            style: context.text.bodySmall,
          ),
        ];
      case AuthMethod.signingKey:
        return [
          Text(
            'A signing key signs every request on this phone. Komodo keeps only the public key, '
            'and the private key never leaves the device',
            style: context.text.bodySmall,
          ),
          const SizedBox(height: Space.x3),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('Create on this phone')),
              ButtonSegment(value: true, label: Text('Paste a key')),
            ],
            selected: {_pasteKey},
            onSelectionChanged: (s) => setState(() => _pasteKey = s.first),
          ),
          const SizedBox(height: Space.x3),
          if (_pasteKey)
            _field(
              controller: _privateKey,
              label: 'Private key',
              hint: 'Base64 or PEM',
              icon: Ic.keyRound,
              obscure: !_showSecret,
              suffix: eye,
              mono: true,
              maxLines: _showSecret ? 4 : 1,
              validator: (v) {
                try {
                  parsePrivateKey(v ?? '');
                  return null;
                } on FormatException catch (e) {
                  return e.message;
                }
              },
            )
          else if (_generatedPublic == null)
            OutlinedButton.icon(
              onPressed: _generateKey,
              icon: const Icon(Ic.keyRound, size: 18),
              label: const Text('Create a key pair'),
            )
          else ...[
            Text('Add this public key in Komodo', style: context.text.labelMedium),
            const SizedBox(height: Space.x2),
            Panel(
              color: p.surfaceSunken,
              padding: const EdgeInsets.all(Space.x3),
              onTap: () => copyToClipboard(context, _generatedPublic!, what: 'Public key'),
              child: Row(
                children: [
                  Expanded(child: Text(_generatedPublic!, style: monoStyle(context, size: 12))),
                  const SizedBox(width: Space.x2),
                  Icon(Ic.copy, size: 16, color: p.textMuted),
                ],
              ),
            ),
            const SizedBox(height: Space.x2),
            Text(
              'In Komodo, open your profile, add a signing key, turn off Post-quantum enrolled and paste '
              'this key. Then tap Connect',
              style: context.text.bodySmall,
            ),
          ],
        ];
    }
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    String? hint,
    IconData? icon,
    bool obscure = false,
    Widget? suffix,
    TextInputType? keyboard,
    String? Function(String?)? validator,
    ValueChanged<String>? onChanged,
    bool mono = false,
    bool autofocus = false,
    int maxLines = 1,
  }) {
    return TextFormField(
      controller: controller,
      obscureText: obscure,
      autofocus: autofocus,
      keyboardType: keyboard,
      autocorrect: false,
      enableSuggestions: !obscure && !mono,
      enableIMEPersonalizedLearning: false,
      maxLines: obscure ? 1 : maxLines,
      onChanged: onChanged,
      validator: validator,
      style: mono ? monoStyle(context, size: 14) : null,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        prefixIcon: icon == null ? null : Icon(icon, size: 18),
        suffixIcon: suffix,
      ),
    );
  }
}

class _SavedServer extends ConsumerStatefulWidget {
  const _SavedServer({required this.profile, required this.onNeedsPerson});
  final ServerProfile profile;

  /// Called when the saved credentials alone don't open the server.
  final ValueChanged<SignInRequest> onNeedsPerson;

  @override
  ConsumerState<_SavedServer> createState() => _SavedServerState();
}

class _SavedServerState extends ConsumerState<_SavedServer> {
  bool _busy = false;

  Future<void> _open() async {
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    try {
      final request = await ref.read(sessionProvider.notifier).switchTo(widget.profile);
      if (request != null) widget.onNeedsPerson(request);
    } on KomodoException catch (e) {
      if (mounted) {
        showMessage(
          context,
          '${e.title}. ${e.message}',
          action: SnackBarAction(label: 'Retry', onPressed: _open),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = widget.profile;
    return Panel(
      onTap: _busy ? null : _open,
      padding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x3),
      child: Row(
        children: [
          Icon(Ic.server, size: 18, color: p.textSecondary),
          const SizedBox(width: Space.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.name, style: context.text.titleSmall),
                Text(
                  '${s.displayAddress} · ${s.method.label}',
                  style: context.text.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (_busy)
            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 1.5))
          else
            Icon(Ic.chevronRight, size: 18, color: p.textMuted),
        ],
      ),
    );
  }
}
