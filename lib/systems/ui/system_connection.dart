import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/links.dart';
import '../../router.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../core/system_profile.dart';
import '../registry.dart';
import '../state/system_data.dart';
import '../state/systems.dart';
import 'connection_tile.dart';
import 'token_sheet.dart';

/// The state of one connection for tiles and drawings.
ConnectionStatus watchSystemStatus(WidgetRef ref, SystemProfile profile) {
  if (profile.paused) return ConnectionStatus.off;
  return ConnectionStatus.of(
    ref.watch(systemHealthProvider(profile.id)),
    summary: (h) => h.summary,
    problems: (h) => h.problems,
  );
}

/// One saved connection to a system other than Komodo in the control center.
class SystemConnection extends ConsumerWidget {
  const SystemConnection({super.key, required this.profile, required this.picked});

  final SystemProfile profile;
  final bool picked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final type = systemType(profile.type)!;
    final status = watchSystemStatus(ref, profile);
    final version = ref.watch(systemHealthProvider(profile.id)).value?.version ?? profile.lastVersion;
    final credentials = ref.watch(systemCredentialsProvider(profile.id)).value;
    final controller = ref.read(systemsProvider.notifier);
    final madeHere = credentials?.tokenMadeHere ?? false;
    return ConnectionTile(
      name: profile.name,
      kind: type.name,
      icon: type.icon,
      address: profile.displayAddress,
      facts: [
        madeHere ? '${profile.method.label}, with a token for this app' : profile.method.label,
        if ((profile.username ?? '').isNotEmpty) profile.username!,
        if ((version ?? '').isNotEmpty) 'v$version',
      ],
      state: status,
      tags: [
        if (profile.isHttp) const Tag('Unencrypted HTTP', tone: Tone.warning),
        if (profile.pinnedCertSha256 != null) const Tag('Own certificate'),
      ],
      picked: picked,
      onTap: status.needsSignIn
          ? () => context.push(Routes.editSystem(profile.id))
          : profile.paused
          ? () => controller.update(profile.copyWith(paused: false), renewClient: true)
          : () => context.push(Routes.system(profile.id)),
      menu: [
        ConnectionMenu('Edit', () => context.push(Routes.editSystem(profile.id))),
        ConnectionMenu('Open its web page', () => Links.open('${profile.address}')),
        if (type.tokens != null && !madeHere && profile.method != SystemAuthMethod.token)
          ConnectionMenu('Use a token made for this app', () => offerToken(context, profile, asked: true)),
        if (madeHere) ConnectionMenu('Delete this app’s token', () => _dropToken(context, ref)),
        if (profile.pinnedCertSha256 case final pin?)
          ConnectionMenu('Forget pinned certificate', () async {
            if (await confirmForgetPin(context, profile.name, pin)) {
              await controller.update(profile.copyWith(clearPin: true), renewClient: true);
            }
          }),
        ConnectionMenu(
          profile.paused ? 'Turn on' : 'Turn off',
          () => controller.update(profile.copyWith(paused: !profile.paused), renewClient: true),
        ),
        ConnectionMenu('Remove', () => _remove(context, ref, madeHere), color: context.palette.tones.danger),
      ],
    );
  }

  Future<void> _dropToken(BuildContext context, WidgetRef ref) async {
    final ok = await confirmAction(
      context,
      title: 'Delete this app’s token?',
      message:
          'The token is deleted from ${profile.name}. The app then signs in as before, and asks for a code again if the '
          'account has a second factor',
      confirmLabel: 'Delete the token',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    final controller = ref.read(systemsProvider.notifier);
    if (!await deleteAppToken(context, profile)) return;
    final saved = await controller.credentials(profile.id);
    if (saved != null) await controller.replaceCredentials(profile.id, saved.withoutToken());
  }

  Future<void> _remove(BuildContext context, WidgetRef ref, bool madeHere) async {
    final answer = await showModalBottomSheet<(bool, bool)>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _RemoveSheet(name: profile.name, madeHere: madeHere),
    );
    if (answer == null || !context.mounted) return;
    final controller = ref.read(systemsProvider.notifier);
    if (answer.$2 && !await deleteAppToken(context, profile)) {
      if (!context.mounted) return;
      final anyway = await confirmAction(
        context,
        title: 'Remove it without deleting the token?',
        message: 'The token stays on ${profile.name} and keeps working until you delete it there yourself',
        confirmLabel: 'Remove anyway',
        destructive: true,
      );
      if (!anyway) return;
    }
    await controller.remove(profile.id);
  }
}

class _RemoveSheet extends StatefulWidget {
  const _RemoveSheet({required this.name, required this.madeHere});
  final String name;
  final bool madeHere;

  @override
  State<_RemoveSheet> createState() => _RemoveSheetState();
}

class _RemoveSheetState extends State<_RemoveSheet> {
  late bool _deleteToken = widget.madeHere;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x5, 0, Space.x5, Space.x5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Remove ${widget.name}?', style: context.text.titleLarge),
          const SizedBox(height: Space.x2),
          Text(
            'The connection and its saved sign-in are removed from this phone. What runs on ${widget.name} stays as it is',
            style: context.text.bodyMedium!.copyWith(color: p.textSecondary),
          ),
          if (widget.madeHere)
            CheckboxListTile(
              value: _deleteToken,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Also delete this app’s token there'),
              subtitle: const Text('Nobody needs it once the connection is gone'),
              onChanged: (v) => setState(() => _deleteToken = v ?? false),
            ),
          const SizedBox(height: Space.x5),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: p.tones.danger, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(context).pop((true, _deleteToken)),
            child: const Text('Remove'),
          ),
          const SizedBox(height: Space.x2),
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ],
      ),
    );
  }
}

/// The saved sign-in of a connection, read again when it changes.
final systemCredentialsProvider = FutureProvider.autoDispose.family<SystemCredentials?, String>((ref, id) {
  ref.watch(systemsProvider.select((s) => s.revisions[id]));
  return ref.read(systemsProvider.notifier).credentials(id);
});
