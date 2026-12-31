import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/profile.dart';
import '../../features/auth/login_screen.dart';
import '../../router.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../core/system_profile.dart';
import '../registry.dart';
import '../state/komodo_health.dart';
import '../state/system_data.dart';
import '../state/systems.dart';
import 'connection_tile.dart';
import 'komodo_connection.dart';
import 'system_connection.dart';

/// Every connection of the app in one place, any number of each kind, with
/// their state. Opens, adds, edits and removes them.
class ControlCenterScreen extends ConsumerStatefulWidget {
  const ControlCenterScreen({super.key});

  @override
  ConsumerState<ControlCenterScreen> createState() => _ControlCenterScreenState();
}

/// One sled of the rack.
typedef _Sled = ({String id, ConnectionStatus status, ServerFigures figures});

class _ControlCenterScreenState extends ConsumerState<ControlCenterScreen> {
  String? _pickedId;

  Future<void> _refresh() async {
    await Future.wait([
      for (final k in ref.read(komodoProfilesProvider)) ref.read(komodoHealthProvider(k.id).notifier).refresh(),
      for (final s in ref.read(systemsProvider).systems)
        if (!s.paused) ref.read(systemHealthProvider(s.id).notifier).refresh(),
    ]);
  }

  _Sled _komodoSled(ServerProfile k) {
    final look = ref.watch(komodoHealthProvider(k.id));
    final status = ConnectionStatus.of(look, summary: (h) => h.summary, problems: (h) => h.problems);
    return (id: k.id, status: status, figures: _figures(k.name, status, look.value?.figures));
  }

  _Sled _systemSled(SystemProfile s) {
    final status = watchSystemStatus(ref, s);
    final look = s.paused ? null : ref.watch(systemHealthProvider(s.id)).value;
    return (id: s.id, status: status, figures: _figures(s.name, status, look?.figures(s.name)));
  }

  ServerFigures _figures(String name, ConnectionStatus status, ServerFigures? seen) => ServerFigures(
    name: name,
    link: status.link,
    cpu: seen?.cpu ?? 0,
    memory: seen?.memory ?? 0,
    disk: seen?.disk ?? 0,
    disks: seen?.disks ?? const [],
    traffic: status.link == Link.ok,
  );

  @override
  Widget build(BuildContext context) {
    final komodos = ref.watch(komodoProfilesProvider);
    final systems = ref.watch(systemsProvider.select((s) => s.systems));
    final sleds = [...komodos.map(_komodoSled), ...systems.map(_systemSled)];
    final bad = sleds.where((s) => s.status.tone == Tone.danger).length;
    final needs = sleds.where((s) => s.status.needsSignIn).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Control center'),
        actions: [
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Ic.settings, size: 20),
            onPressed: () => context.push(Routes.settings),
          ),
          const SizedBox(width: Space.x1),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push(Routes.addSystem),
        elevation: 0,
        highlightElevation: 0,
        backgroundColor: context.palette.ink,
        foregroundColor: context.palette.onInk,
        icon: const Icon(Ic.plus, size: 18),
        label: const Text('Add a connection'),
      ),
      body: sleds.isEmpty
          ? const EmptyState(
              icon: Ic.layoutGrid,
              title: 'Nothing connected yet',
              message: 'Add a Komodo, Proxmox or Portainer server to manage it from here',
            )
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                padding: const EdgeInsets.only(bottom: Space.x12 + Space.x10),
                children: [
                  _rack(sleds),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, 0),
                    child: Text(
                      [
                        '${sleds.length} ${sleds.length == 1 ? 'connection' : 'connections'}',
                        if (bad > 0) '$bad with problems',
                        if (needs > 0) '$needs to sign in to',
                      ].join(', '),
                      style: context.text.bodyMedium!.copyWith(color: context.palette.textSecondary),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  if (komodos.isNotEmpty) ...[
                    const SectionHeader('Komodo'),
                    for (final k in komodos) _padded(KomodoConnection(profile: k, picked: k.id == _pickedId)),
                  ],
                  for (final type in systemTypes)
                    if (systems.any((s) => s.type == type.id)) ...[
                      SectionHeader(type.name),
                      for (final s in systems)
                        if (s.type == type.id) _padded(SystemConnection(profile: s, picked: s.id == _pickedId)),
                    ],
                ],
              ),
            ),
    );
  }

  Widget _padded(Widget child) =>
      Padding(padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2), child: child);

  Widget _rack(List<_Sled> sleds) {
    final shown = sleds.take(RackDrawing.cap).toList();
    final i = shown.indexWhere((s) => s.id == _pickedId);
    final bad = shown.indexWhere((s) => s.status.tone == Tone.danger);
    final picked = i >= 0 ? i : (bad >= 0 ? bad : 0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x3),
      child: Center(
        child: DrawingView(
          RackDrawing([for (final s in shown) s.figures]),
          maxWidth: 300,
          maxHeight: 320,
          picked: picked,
          onPick: (at) {
            final sled = shown[at.clamp(0, shown.length - 1)];
            unawaited(HapticFeedback.selectionClick());
            // The first tap pulls it out, the second opens it.
            if (sled.id == _pickedId) {
              final system = ref.read(systemsProvider).byId(sled.id);
              final komodo = ref.read(komodoProfilesProvider).where((k) => k.id == sled.id).firstOrNull;
              if (system != null && !system.paused) unawaited(context.push(Routes.system(sled.id)));
              if (komodo != null) unawaited(openKomodo(context, komodo));
            }
            setState(() => _pickedId = sled.id);
          },
        ),
      ),
    );
  }
}

/// Changes any detail of a saved Komodo server.
class EditKomodoScreen extends ConsumerWidget {
  const EditKomodoScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.read(komodoProfilesProvider).where((k) => k.id == id).firstOrNull;
    if (profile == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(icon: Ic.server, title: 'This server was removed'),
      );
    }
    return LoginScreen(edit: profile);
  }
}
