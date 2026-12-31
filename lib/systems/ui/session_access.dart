import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../state/actions.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../core/system_client.dart';
import '../core/system_profile.dart';
import '../core/system_type.dart';
import '../registry.dart';
import '../state/systems.dart';
import 'browser_sign_in.dart';
import 'code_sheet.dart';

/// Runs [run] with a login session instead of the saved token, for the few
/// steps a system refuses tokens for. Asks for what is missing, a password
/// or a second factor, and says [why].
///
/// Returns null when the person closed it. The session is used for this step
/// only and isn't saved.
Future<T?> withSession<T>(
  BuildContext context,
  String systemId, {
  required String why,
  required Future<T> Function(SystemClient client) run,
}) async {
  final c = ProviderScope.containerOf(context, listen: false);
  final profile = c.read(systemsProvider).byId(systemId);
  if (profile == null) return null;
  final type = systemType(profile.type)!;
  final saved = await c.read(systemsProvider.notifier).credentials(systemId) ?? const SystemCredentials();
  if (!context.mounted) return null;
  var credentials = saved.withoutToken();
  final session = credentials.session;
  if (session == null || session.isOver) {
    final fresh = await _signIn(context, type, profile, credentials, why);
    if (fresh == null) return null;
    credentials = fresh;
  }
  final client = type.client(profile, credentials);
  try {
    return await run(client);
  } finally {
    client.close();
  }
}

Future<SystemCredentials?> _signIn(
  BuildContext context,
  SystemType type,
  SystemProfile profile,
  SystemCredentials saved,
  String why,
) async {
  final anonymous = type.client(profile, const SystemCredentials());
  try {
    if (!saved.hasPassword && profile.method == SystemAuthMethod.browser) {
      final options = await type.options(anonymous);
      final at = saved.username.lastIndexOf('@');
      final realm = options.outsideRealms
          .where((r) => r.id.isEmpty || (at >= 0 && r.id == saved.username.substring(at + 1)))
          .firstOrNull;
      if (realm == null) throw const ClientException('Its login page isn’t offered any more');
      if (!context.mounted) return null;
      return await signInWithBrowser(
        context,
        (back) => type.browserLogin(anonymous, realm, returnsTo: back),
        name: profile.name,
      );
    }
    var username = saved.username, password = saved.password ?? '';
    if (!saved.hasPassword) {
      // A token names its owner before the "!".
      final typed = await _askPassword(context, profile.name, username.split('!').first, why);
      if (typed == null) return null;
      (username, password) = typed;
    }
    final step = await type.signIn(anonymous, username: username, password: password);
    switch (step) {
      case SignInDone(:final credentials):
        return credentials;
      case SignInNeedsCode():
        if (!context.mounted) return null;
        return await askForCode(context, step, name: profile.name, why: why);
    }
  } on SystemException catch (e) {
    showAppMessage('${e.title}: ${e.message}');
    return null;
  } finally {
    anonymous.close();
  }
}

Future<(String, String)?> _askPassword(BuildContext context, String name, String username, String why) =>
    showDialog<(String, String)>(
      context: context,
      builder: (_) => _PasswordDialog(name: name, username: username, why: why),
    );

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.name, required this.username, required this.why});
  final String name;
  final String username;
  final String why;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  late final _user = TextEditingController(text: widget.username);
  final _password = TextEditingController();

  @override
  void dispose() {
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  void _done() {
    if (_user.text.trim().isEmpty || _password.text.isEmpty) return;
    Navigator.of(context).pop((_user.text.trim(), _password.text));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Password for ${widget.name}'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${widget.why}. It is used once and not saved', style: context.text.bodyMedium),
          const SizedBox(height: Space.x4),
          TextField(
            controller: _user,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Username'),
          ),
          const SizedBox(height: Space.x3),
          TextField(
            controller: _password,
            autofocus: true,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Password'),
            onSubmitted: (_) => _done(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      TextButton(onPressed: _done, child: const Text('Continue')),
    ],
  );
}
