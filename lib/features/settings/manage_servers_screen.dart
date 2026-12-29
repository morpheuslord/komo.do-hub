import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/credentials.dart';
import '../../core/api/signing.dart';
import '../../core/models/profile.dart';
import '../../core/security/app_lock.dart';
import '../../state/session.dart';
import '../../state/settings.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';

const _addServer = '/login?add=1';

/// The Komodo Cores saved on this device: switch between them, rename them,
/// change how the app trusts them, back up a signing key, or remove one.
class ManageServersScreen extends ConsumerStatefulWidget {
  const ManageServersScreen({super.key});

  @override
  ConsumerState<ManageServersScreen> createState() => _ManageServersScreenState();
}

class _ManageServersScreenState extends ConsumerState<ManageServersScreen> {
  String? _switching;

  SessionController get _session => ref.read(sessionProvider.notifier);

  Future<void> _switchTo(ServerProfile profile) async {
    if (_switching != null) return;
    setState(() => _switching = profile.id);
    try {
      final request = await _session.switchTo(profile);
      if (!mounted) return;
      if (request != null) {
        unawaited(context.push(_addServer, extra: request));
      } else {
        showMessage(context, 'Switched to ${profile.name}');
      }
    } catch (e) {
      if (!mounted) return;
      final (title, message) = describeError(e);
      showMessage(
        context,
        '$title. $message',
        action: SnackBarAction(
          label: 'Retry',
          onPressed: () {
            if (mounted) unawaited(_switchTo(profile));
          },
        ),
      );
    } finally {
      if (mounted) setState(() => _switching = null);
    }
  }

  Future<void> _rename(ServerProfile profile) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initial: profile.name),
    );
    if (name == null || name == profile.name) return;
    await _session.updateProfile(profile.copyWith(name: name));
  }

  Future<void> _setInsecureHttp(ServerProfile profile, bool allow) async {
    if (allow) {
      final ok = await confirmAction(
        context,
        title: 'Allow unencrypted HTTP?',
        message:
            'Your api key, password or session goes over the network as plain text. Anyone on the path '
            'between this phone and ${profile.displayAddress} can read it and act as you in Komodo. '
            'Only allow this on a network you control, like a home lab or a VPN',
        confirmLabel: 'Allow HTTP',
        destructive: true,
      );
      if (!ok) return;
    }
    await _session.updateProfile(profile.copyWith(allowInsecureHttp: allow));
  }

  Future<void> _forgetPin(ServerProfile profile) async {
    final ok = await confirmAction(
      context,
      title: 'Forget the trusted certificate?',
      message:
          'Komodo Hub stops trusting the certificate with SHA-256 fingerprint\n\n'
          '${_fingerprint(profile.pinnedCertSha256!)}\n\n'
          'If Android doesn’t trust the certificate ${profile.name} uses, you’ll be asked to check it again '
          'on the next connection',
      confirmLabel: 'Forget certificate',
    );
    if (!ok) return;
    await _session.updateProfile(profile.copyWith(clearPin: true));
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
        'The server and its saved credentials are removed from this device. Nothing changes on Komodo Core',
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
    final session = ref.watch(sessionProvider);
    final active = ref.watch(activeProfileProvider);
    final profiles = switch (session) {
      SignedIn(:final profiles) => profiles,
      SignedOut(:final profiles) => profiles,
      SessionLoading() => const <ServerProfile>[],
    };

    return Scaffold(
      appBar: AppBar(title: const Text('Servers')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push(_addServer),
        elevation: 0,
        highlightElevation: 0,
        backgroundColor: context.palette.ink,
        foregroundColor: context.palette.onInk,
        icon: const Icon(Ic.plus, size: 18),
        label: const Text('Add a server'),
      ),
      body: profiles.isEmpty
          ? EmptyState(
              icon: Ic.server,
              title: 'No saved servers',
              message: 'Add a Komodo Core to manage it from here',
              action: FilledButton(onPressed: () => context.push(_addServer), child: const Text('Add a server')),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x12 + Space.x10),
              itemCount: profiles.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: Space.x2),
              itemBuilder: (context, i) {
                if (i == profiles.length) {
                  return Padding(
                    padding: const EdgeInsets.only(top: Space.x2),
                    child: Text(
                      'Tap a server to switch to it. Credentials stay encrypted on this device',
                      style: context.text.bodySmall,
                    ),
                  );
                }
                final profile = profiles[i];
                final isActive = profile.id == active?.id;
                return _ProfileTile(
                  profile: profile,
                  active: isActive,
                  switching: _switching == profile.id,
                  onTap: isActive ? null : () => _switchTo(profile),
                  onRename: () => _rename(profile),
                  onInsecureHttp: (v) => _setInsecureHttp(profile, v),
                  onForgetPin: () => _forgetPin(profile),
                  onExportKey: () => _exportKey(profile),
                  onRemove: () => _remove(profile, active: isActive),
                );
              },
            ),
    );
  }
}

enum _Menu { rename, http, pin, export, remove }

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.profile,
    required this.active,
    required this.switching,
    required this.onTap,
    required this.onRename,
    required this.onInsecureHttp,
    required this.onForgetPin,
    required this.onExportKey,
    required this.onRemove,
  });

  final ServerProfile profile;
  final bool active;
  final bool switching;
  final VoidCallback? onTap;
  final VoidCallback onRename;
  final ValueChanged<bool> onInsecureHttp;
  final VoidCallback onForgetPin;
  final VoidCallback onExportKey;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final facts = [
      profile.method.label,
      if (profile.username != null && profile.username!.isNotEmpty) profile.username!,
      if (profile.lastVersion != null) 'v${profile.lastVersion}',
    ];
    return Semantics(
      selected: active,
      child: Panel(
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x1, Space.x3),
        child: Row(
          children: [
            SizedBox(
              width: 20,
              child: switching
                  ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.5))
                  : active
                  ? Icon(Ic.circleCheck, size: 18, color: p.textPrimary, semanticLabel: 'Active')
                  : Icon(Ic.server, size: 18, color: p.textMuted),
            ),
            const SizedBox(width: Space.x3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          profile.name,
                          style: context.text.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (active) ...[const SizedBox(width: Space.x2), const Tag('Active')],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    profile.displayAddress,
                    style: monoStyle(context, size: 11.5, color: p.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: Space.x1),
                  Text(facts.join(' · '), style: context.text.bodySmall),
                  if (profile.isHttp || profile.pinnedCertSha256 != null) ...[
                    const SizedBox(height: Space.x2),
                    Wrap(
                      spacing: Space.x1,
                      runSpacing: Space.x1,
                      children: [
                        if (profile.isHttp)
                          Tag(
                            profile.allowInsecureHttp ? 'Unencrypted HTTP allowed' : 'HTTP blocked',
                            tone: profile.allowInsecureHttp ? Tone.warning : null,
                          ),
                        if (profile.pinnedCertSha256 != null)
                          Tag('Pinned ${_shortFingerprint(profile.pinnedCertSha256!)}', mono: true),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            PopupMenuButton<_Menu>(
              tooltip: 'More for ${profile.name}',
              icon: Icon(Ic.ellipsisVertical, size: 18, color: p.textSecondary),
              onSelected: (m) => switch (m) {
                _Menu.rename => onRename(),
                _Menu.http => onInsecureHttp(!profile.allowInsecureHttp),
                _Menu.pin => onForgetPin(),
                _Menu.export => onExportKey(),
                _Menu.remove => onRemove(),
              },
              itemBuilder: (context) => [
                const PopupMenuItem(value: _Menu.rename, child: Text('Rename')),
                if (profile.isHttp)
                  CheckedPopupMenuItem(
                    value: _Menu.http,
                    checked: profile.allowInsecureHttp,
                    child: const Text('Allow unencrypted HTTP'),
                  ),
                if (profile.pinnedCertSha256 != null)
                  const PopupMenuItem(value: _Menu.pin, child: Text('Forget pinned certificate')),
                if (profile.method == AuthMethod.signingKey)
                  const PopupMenuItem(value: _Menu.export, child: Text('Export signing key')),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: _Menu.remove,
                  child: Text('Remove', style: TextStyle(color: p.tones.danger)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// `ab12cd…` as `AB:12:CD:…`, the way certificate viewers show it.
String _fingerprint(String hex) {
  final clean = hex.replaceAll(RegExp('[^0-9a-fA-F]'), '').toUpperCase();
  final pairs = <String>[];
  for (var i = 0; i + 1 < clean.length; i += 2) {
    pairs.add(clean.substring(i, i + 2));
  }
  return pairs.join(':');
}

String _shortFingerprint(String hex) {
  final f = _fingerprint(hex);
  return f.length <= 11 ? f : '${f.substring(0, 11)}…';
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initial});

  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _value => _controller.text.trim();

  void _save() {
    if (_value.isEmpty) return;
    Navigator.of(context).pop(_value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename server'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 60,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        decoration: const InputDecoration(labelText: 'Name'),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(onPressed: _value.isEmpty ? null : _save, child: const Text('Save')),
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
    await copyToClipboard(context, pem, what: 'Signing key');
    // Clear it again after a minute, unless something else was copied since.
    unawaited(
      Future<void>.delayed(const Duration(seconds: 60), () async {
        final now = await Clipboard.getData(Clipboard.kTextPlain);
        if (now?.text == pem) await Clipboard.setData(const ClipboardData(text: ''));
      }),
    );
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
