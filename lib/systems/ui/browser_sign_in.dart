import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_name.dart';
import '../../core/links.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import '../core/loopback.dart';
import '../core/system_profile.dart';
import '../core/system_type.dart';

/// Signs in on the login page of an outside provider, in the phone's own
/// browser. The app never sees the page, only the answer.
Future<SystemCredentials?> signInWithBrowser(
  BuildContext context,
  Future<BrowserLogin> Function(Uri returnsTo) start, {
  required String name,
}) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute<SystemCredentials>(
    fullscreenDialog: true,
    builder: (_) => BrowserSignInScreen(start: start, name: name),
  ),
);

class BrowserSignInScreen extends StatefulWidget {
  const BrowserSignInScreen({super.key, required this.start, required this.name});

  /// Asks the system for the login page that sends people back to the address
  /// it is given.
  final Future<BrowserLogin> Function(Uri returnsTo) start;
  final String name;

  @override
  State<BrowserSignInScreen> createState() => _BrowserSignInScreenState();
}

class _BrowserSignInScreenState extends State<BrowserSignInScreen> {
  BrowserLogin? _login;
  LoopbackAnswer? _back;
  bool _waiting = false, _finishing = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  @override
  void dispose() {
    unawaited(_back?.close());
    super.dispose();
  }

  /// A login page can be used once, so every try gets its own.
  Future<void> _prepare() async {
    await _back?.close();
    if (!mounted) return;
    setState(() {
      _back = null;
      _login = null;
      _error = null;
      _waiting = _finishing = false;
    });
    try {
      final login = await widget.start(LoopbackAnswer.address);
      final back = await LoopbackAnswer.listen(login.state);
      if (!mounted) return await back.close();
      setState(() {
        _login = login;
        _back = back;
      });
      await _finish(login, await back.answer);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _finish(BrowserLogin login, Uri answer) async {
    if (!mounted) return;
    setState(() => _finishing = true);
    final refusal = answer.queryParameters['error'];
    if (refusal != null) {
      final why = answer.queryParameters['error_description'] ?? refusal;
      throw FormatException('The login page answered: ${why.length > 300 ? why.substring(0, 300) : why}');
    }
    final credentials = await login.finish(answer);
    if (mounted) Navigator.of(context).pop(credentials);
  }

  Future<void> _open() async {
    final ok = await Links.open('${_login!.page}');
    if (!mounted) return;
    if (!ok) return showMessage(context, 'This phone has no browser that opens it');
    setState(() => _waiting = true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, login = _login;
    final small = context.text.bodySmall!.copyWith(color: p.textSecondary);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Ic.x, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text('Sign in to ${widget.name}'),
      ),
      body: _error != null
          ? ErrorView(
              _error!,
              extra: OutlinedButton(onPressed: _prepare, child: const Text('Start again')),
            )
          : login == null || _finishing
          ? const Center(child: CircularProgressIndicator(strokeWidth: 1.5))
          : ListView(
              padding: const EdgeInsets.all(Space.x5),
              children: [
                Text('The login page opens in your browser', style: context.text.titleMedium),
                const SizedBox(height: Space.x2),
                Text(login.page.host, style: monoStyle(context, size: 14)),
                const SizedBox(height: Space.x4),
                FilledButton.icon(
                  onPressed: _open,
                  icon: const Icon(Ic.externalLink, size: 18),
                  label: Text(_waiting ? 'Open it again' : 'Open the login page'),
                ),
                const SizedBox(height: Space.x3),
                Text(
                  _waiting
                      ? 'Sign in there, then come back here. $appName goes on by itself'
                      : '$appName gets the answer, never your password there',
                  style: small,
                ),
                const SizedBox(height: Space.x6),
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Does it say the address to return to isn’t allowed?', style: context.text.labelLarge),
                      const SizedBox(height: Space.x2),
                      Text(
                        'Your login provider has to know this one. Add it there beside the address of the server, or '
                        'make an API token on the server’s own page and use that here instead.',
                        style: small,
                      ),
                      const SizedBox(height: Space.x2),
                      Row(
                        children: [
                          Expanded(child: Text('${LoopbackAnswer.address}', style: monoStyle(context, size: 13))),
                          IconButton(
                            tooltip: 'Copy the address',
                            icon: const Icon(Ic.copy, size: 18),
                            onPressed: () => copyToClipboard(context, '${LoopbackAnswer.address}', what: 'Address'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
