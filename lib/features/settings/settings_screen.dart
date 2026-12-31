import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/api/credentials.dart';
import '../../core/models/profile.dart';
import '../../core/security/app_lock.dart';
import '../../router.dart';
import '../../state/session.dart';
import '../../state/settings.dart';
import '../../systems/state/systems.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/privacy_link.dart';
import '../../ui/widgets/surfaces.dart';

/// How the app looks, refreshes and protects itself, and the way out.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _auth = AppLockAuth();

  /// Whether the device has a screen lock. Null until known.
  bool? _lockAvailable;
  bool _busy = false;
  PackageInfo? _package;

  @override
  void initState() {
    super.initState();
    unawaited(
      _auth.available().then((v) {
        if (mounted) setState(() => _lockAvailable = v);
      }),
    );
    unawaited(
      PackageInfo.fromPlatform()
          .then((info) {
            if (mounted) setState(() => _package = info);
          })
          .catchError((Object _) {}),
    );
  }

  SettingsController get _settings => ref.read(settingsProvider.notifier);

  Future<void> _setAppLock(bool on) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final available = await _auth.available();
      if (!mounted) return;
      setState(() => _lockAvailable = available);
      if (!available) {
        showMessage(context, 'Set a screen lock in Android settings first');
        return;
      }
      final ok = await _auth.unlock(reason: on ? 'Confirm to turn on app lock' : 'Confirm to turn off app lock');
      if (!mounted) return;
      if (!ok) {
        showMessage(context, on ? 'App lock is still off' : 'App lock is still on');
        return;
      }
      await _settings.update((s) => s.copyWith(appLock: on));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setScreenPrivacy(bool on) async {
    if (!on) {
      final ok = await confirmAction(
        context,
        title: 'Turn off screen privacy?',
        message:
            'Rack Hub will show its last screen in recent apps, and screenshots and screen recordings '
            'can capture server names, logs, terminal output and keys you export',
        confirmLabel: 'Turn off',
      );
      if (!ok) return;
    }
    await _settings.update((s) => s.copyWith(screenPrivacy: on));
  }

  Future<void> _signOut(ServerProfile? profile) async {
    final name = profile?.name ?? 'this server';
    final ok = await confirmAction(
      context,
      title: 'Sign out of $name?',
      message:
          'The app disconnects. Your sign-in stays saved on this device, encrypted, so you can pick $name again '
          'without entering it. To delete it, remove the server under Servers',
      confirmLabel: 'Sign out',
    );
    if (!ok) return;
    await ref.read(sessionProvider.notifier).signOut();
  }

  Future<void> _eraseAll() async {
    final ok = await confirmAction(
      context,
      title: 'Erase everything?',
      message:
          'Every saved server, password, api key, signing key, session and setting is removed from this device. '
          'Signing keys you haven’t exported are gone for good. Nothing changes on your servers',
      confirmLabel: 'Erase everything',
      destructive: true,
      typeToConfirm: 'erase',
    );
    if (!ok) return;
    final session = ref.read(sessionProvider.notifier);
    final settings = _settings;
    final systems = ref.read(systemsProvider.notifier);
    final madeTokens = await systems.hasMadeTokens();
    if (!mounted) return;
    if (madeTokens &&
        !await confirmAction(
          context,
          title: 'Leave the app’s tokens on your servers?',
          message:
              'API tokens that the app made on Proxmox or Portainer keep working there until someone deletes them. '
              'To delete them too, remove those servers one by one in the control center first',
          confirmLabel: 'Erase and leave them',
          destructive: true,
        )) {
      return;
    }
    await ref.read(vaultProvider).wipe();
    systems.clear();
    await session.signOut();
    await settings.update((_) => const AppSettings());
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final session = ref.watch(sessionProvider);
    final profile = ref.watch(activeProfileProvider);
    final p = context.palette;
    final saved = switch (session) {
      SignedIn(:final profiles) => profiles.length,
      SignedOut(:final profiles) => profiles.length,
      SessionLoading() => 0,
    };
    final signingKey = profile?.method == AuthMethod.signingKey;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: Space.x10),
        children: [
          const SectionHeader('Appearance'),
          _Field(
            label: 'Theme',
            child: _Segments<ThemeMode>(
              value: s.themeMode,
              options: const {ThemeMode.system: 'System', ThemeMode.light: 'Light', ThemeMode.dark: 'Dark'},
              onChanged: (m) => _settings.update((x) => x.copyWith(themeMode: m)),
            ),
          ),
          const SectionHeader('Refresh'),
          _Field(
            label: 'Automatic refresh',
            help: 'How often open screens load fresh data',
            child: _Segments<int>(
              value: _nearest(s.refreshSeconds, const [0, 5, 10, 30, 60]),
              options: const {0: 'Off', 5: '5 s', 10: '10 s', 30: '30 s', 60: '60 s'},
              onChanged: (v) => _settings.update((x) => x.copyWith(refreshSeconds: v)),
            ),
          ),
          SwitchListTile(
            value: s.liveUpdates,
            onChanged: (v) => _settings.update((x) => x.copyWith(liveUpdates: v)),
            title: const Text('Live updates'),
            subtitle: Text(
              signingKey
                  ? 'This server uses a signing key, which can’t keep a live connection, so it follows the timer above'
                  : 'Keep a connection open so builds and deploys show as they happen. Signing keys use the timer',
            ),
          ),
          const SectionHeader('Security'),
          SwitchListTile(
            value: s.appLock,
            onChanged: _busy || _lockAvailable == false ? null : _setAppLock,
            title: const Text('App lock'),
            subtitle: Text(
              _lockAvailable == false
                  ? 'This device has no screen lock. Set a PIN, pattern or fingerprint in Android settings to use app lock'
                  : 'Ask for your fingerprint, face or device PIN to open Rack Hub',
            ),
          ),
          if (s.appLock)
            _Field(
              label: 'Lock after',
              help: 'How long the app can be in the background before it asks again',
              child: _Segments<int>(
                value: _nearest(s.lockAfterSeconds, const [0, 30, 60, 300]),
                options: const {0: '0 s', 30: '30 s', 60: '1 min', 300: '5 min'},
                onChanged: (v) => _settings.update((x) => x.copyWith(lockAfterSeconds: v)),
              ),
            ),
          SwitchListTile(
            value: s.screenPrivacy,
            onChanged: _setScreenPrivacy,
            title: const Text('Screen privacy'),
            subtitle: const Text('Hide the app in recent apps and block screenshots'),
          ),
          const SectionHeader('Control center'),
          ListTile(
            leading: Icon(Ic.layoutGrid, size: 20, color: p.textSecondary),
            title: Text(profile?.name ?? 'No server connected'),
            subtitle: Text(saved == 1 ? '1 connection' : '$saved connections'),
            trailing: Icon(Ic.chevronRight, size: 18, color: p.textMuted),
            onTap: () => context.push(Routes.control),
          ),
          const SectionHeader('Danger zone'),
          ListTile(
            leading: Icon(Ic.logOut, size: 20, color: p.textSecondary),
            title: const Text('Sign out'),
            subtitle: profile == null ? null : Text('Disconnect from ${profile.name}'),
            enabled: profile != null,
            onTap: () => _signOut(profile),
          ),
          ListTile(
            leading: Icon(Ic.eraser, size: 20, color: p.tones.danger),
            title: Text('Erase everything on this device', style: TextStyle(color: p.tones.danger)),
            subtitle: const Text('Servers, keys, sessions and settings'),
            onTap: _eraseAll,
          ),
          const SectionHeader('About'),
          KeyValueRow('App', _package == null ? '' : '${_package!.version} (${_package!.buildNumber})', mono: true),
          KeyValueRow('Komodo Core', profile?.lastVersion == null ? '' : 'v${profile!.lastVersion}', mono: true),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('App by Morpheuslord', style: context.text.bodyMedium),
                const SizedBox(height: Space.x1),
                Text(
                  'APIs by the Komodo team, Proxmox Server Solutions and Portainer.io. '
                  'Rack Hub is not affiliated with any of them.',
                  style: context.text.bodySmall,
                ),
                const SizedBox(height: Space.x2),
                SelectableText(
                  'github.com/moghtech/komodo\ngithub.com/morpheuslord/komo.do-hub',
                  style: monoStyle(context, size: 12, color: p.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.x2),
          ListTile(
            leading: Icon(Ic.shieldCheck, size: 20, color: p.textSecondary),
            title: const Text('Privacy policy'),
            subtitle: const Text('Opens in your browser'),
            onTap: () => openPrivacyPolicy(context),
          ),
          ListTile(
            leading: Icon(Ic.scrollText, size: 20, color: p.textSecondary),
            title: const Text('Open source licences'),
            trailing: Icon(Ic.chevronRight, size: 18, color: p.textMuted),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'Rack Hub',
              applicationVersion: _package?.version,
              applicationIcon: const Padding(padding: EdgeInsets.all(Space.x4), child: AppMark(size: 40)),
            ),
          ),
        ],
      ),
    );
  }
}

/// The option closest to [value], so a stored value that isn't offered
/// still shows a selection.
int _nearest(int value, List<int> options) {
  var best = options.first;
  for (final o in options) {
    if ((o - value).abs() < (best - value).abs()) best = o;
  }
  return best;
}

/// A label, an optional line of help and a control below them.
class _Field extends StatelessWidget {
  const _Field({required this.label, required this.child, this.help});

  final String label;
  final String? help;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: context.text.titleSmall),
          if (help != null) ...[const SizedBox(height: 2), Text(help!, style: context.text.bodySmall)],
          const SizedBox(height: Space.x2),
          child,
        ],
      ),
    );
  }
}

class _Segments<T> extends StatelessWidget {
  const _Segments({required this.value, required this.options, required this.onChanged});

  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<T>(
      showSelectedIcon: false,
      segments: [for (final e in options.entries) ButtonSegment<T>(value: e.key, label: Text(e.value, maxLines: 1))],
      selected: {value},
      onSelectionChanged: (s) {
        if (s.isNotEmpty) onChanged(s.first);
      },
    );
  }
}
