import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/credentials.dart';
import '../../core/api/signing.dart';
import '../../core/models/profile.dart';
import '../../core/security/app_lock.dart';
import '../../router.dart';
import '../../state/session.dart';
import '../../state/settings.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../state/komodo_health.dart';
import 'connection_tile.dart';

/// Opens a saved Komodo server with its saved sign-in, and asks the person
/// only for what is missing.
Future<void> openKomodo(BuildContext context, ServerProfile profile) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(activeProfileProvider)?.id == profile.id) return context.go(Routes.overview);
  try {
    final request = await container.read(sessionProvider.notifier).switchTo(profile);
    if (!context.mounted) return;
    if (request != null) {
      unawaited(context.push(Routes.signInAgain, extra: request));
    } else {
      context.go(Routes.overview);
    }
  } catch (e) {
    if (!context.mounted) return;
    final (title, message) = describeError(e);
    showMessage(
      context,
      '$title. $message',
      action: SnackBarAction(
        label: 'Retry',
        onPressed: () {
          if (context.mounted) unawaited(openKomodo(context, profile));
        },
      ),
    );
  }
}

/// One saved Komodo Core in the control center: opens it, and edits, backs
/// up or removes it.
class KomodoConnection extends ConsumerStatefulWidget {
  const KomodoConnection({super.key, required this.profile, required this.picked});

  final ServerProfile profile;

  /// Whether it is pulled out of the rack above.
  final bool picked;

  @override
  ConsumerState<KomodoConnection> createState() => _KomodoConnectionState();
}

class _KomodoConnectionState extends ConsumerState<KomodoConnection> {
  bool _switching = false;

  SessionController get _session => ref.read(sessionProvider.notifier);

  Future<void> _open() async {
    if (_switching) return;
    setState(() => _switching = true);
    try {
      await openKomodo(context, widget.profile);
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _exportKey(ServerProfile profile) async {
    final ok = await confirmAction(
      context,
      title: 'Export the signing key?',
      message:
          'Anyone with this key can act as ${profile.username ?? 'this user'} on ${profile.name}. '
          'Keep it in a password manager and nowhere else',
      confirmLabel: 'Show the key',
    );
    if (!ok || !mounted) return;
    final auth = AppLockAuth();
    if (await auth.available()) {
      final unlocked = await auth.unlock(reason: 'Confirm to show the signing key');
      if (!mounted) return;
      if (!unlocked) {
        showMessage(context, 'The key stays hidden');
        return;
      }
    }
    final creds = await ref.read(vaultProvider).credentials(profile.id);
    if (!mounted) return;
    if (creds is! SigningKeyCredentials) {
      showMessage(context, 'No signing key is saved for ${profile.name}');
      return;
    }
    final privacy = ref.read(settingsProvider).screenPrivacy;
    await showDialog<void>(
      context: context,
      builder: (_) => _KeyDialog(pem: privateKeyPem(creds.seed), screenPrivacy: privacy),
    );
  }

  Future<void> _remove(ServerProfile profile, {required bool active}) async {
    final signing = profile.method == AuthMethod.signingKey;
    final ok = await confirmAction(
      context,
      title: 'Remove ${profile.name}?',
      message: [
        'It and its saved credentials are removed from this device. Nothing changes on Komodo Core',
        if (active) 'You’ll be signed out',
        if (signing) 'Its signing key is gone for good unless you exported it',
      ].join('. '),
      confirmLabel: 'Remove',
      destructive: true,
      typeToConfirm: signing ? profile.name : null,
    );
    if (!ok) return;
    await _session.removeProfile(profile.id);
    if (mounted && !active) showMessage(context, '${profile.name} removed');
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final active = ref.watch(activeProfileProvider.select((p) => p?.id == profile.id));
    final health = ref.watch(komodoHealthProvider(profile.id));
    final p = context.palette;
    return ConnectionTile(
      name: profile.name,
      kind: 'Komodo',
      icon: Ic.layers,
      address: profile.displayAddress,
      facts: [
        profile.method.label,
        if ((profile.username ?? '').isNotEmpty) profile.username!,
        if (profile.lastVersion != null) 'v${profile.lastVersion}',
      ],
      state: ConnectionStatus.of(health, summary: (h) => h.summary, problems: (h) => h.problems, note: (h) => h.note),
      tags: [
        if (active) const Tag('Open'),
        if (profile.isHttp)
          Tag(
            profile.allowInsecureHttp ? 'Unencrypted HTTP' : 'HTTP blocked',
            tone: profile.allowInsecureHttp ? Tone.warning : null,
          ),
        if (profile.pinnedCertSha256 != null) const Tag('Own certificate'),
      ],
      busy: _switching,
      picked: widget.picked,
      onTap: _open,
      menu: [
        ConnectionMenu('Edit', () => context.push(Routes.editKomodo(profile.id))),
        if (profile.method == AuthMethod.signingKey) ConnectionMenu('Export signing key', () => _exportKey(profile)),
        if (profile.pinnedCertSha256 case final pin?)
          ConnectionMenu('Forget pinned certificate', () async {
            if (await confirmForgetPin(context, profile.name, pin)) {
              await _session.updateProfile(profile.copyWith(clearPin: true));
            }
          }),
        ConnectionMenu('Remove', () => _remove(profile, active: active), color: p.tones.danger),
      ],
    );
  }
}

/// Shows a signing key as PEM once, with a way to copy it.
class _KeyDialog extends StatelessWidget {
  const _KeyDialog({required this.pem, required this.screenPrivacy});

  final String pem;
  final bool screenPrivacy;

  Future<void> _copy(BuildContext context) async {
    await copyToClipboard(context, pem, what: 'Signing key', secret: true, clearAfter: const Duration(minutes: 1));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AlertDialog(
      title: const Text('Signing key'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Anyone with this key can act as this user. Don’t paste it into chats, tickets or notes',
              style: context.text.bodyMedium!.copyWith(color: p.textSecondary),
            ),
            if (!screenPrivacy) ...[
              const SizedBox(height: Space.x3),
              const InlineNotice('Screen privacy is off, so screenshots can capture this key'),
            ],
            const SizedBox(height: Space.x3),
            Container(
              padding: const EdgeInsets.all(Space.x3),
              decoration: BoxDecoration(
                color: p.surfaceSunken,
                borderRadius: Radii.controlAll,
                border: Border.all(color: p.hairline),
              ),
              child: SelectableText(pem, style: mono(context, size: 11.5)),
            ),
            const SizedBox(height: Space.x2),
            Text('Copied keys are cleared from the clipboard after a minute', style: context.text.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
        FilledButton.icon(
          onPressed: () => _copy(context),
          icon: const Icon(Ic.copy, size: 16),
          label: const Text('Copy'),
        ),
      ],
    );
  }
}
