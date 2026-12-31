import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/machines.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/icons.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../proxmox/consoles.dart';
import '../proxmox/host_overview.dart';
import '../proxmox/proxmox_client.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';
import 'create_guest.dart';
import 'guest_tile.dart';
import 'models.dart';
import 'node_areas.dart';
import 'storage_screen.dart';

/// One node of Proxmox VE: its figures, its guests, its storages and all of
/// its settings.
class NodeScreen extends ConsumerWidget {
  const NodeScreen({super.key, required this.system, required this.node});

  final String system;
  final String node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ClusterResources(watchGet(ref, system, '/cluster/resources').value);
    final row = all.nodes.where((n) => n.name == node).firstOrNull;
    final place = {'node': node};
    final access = watchAccess(ref, system);
    final guests = all.guestsOn(node);
    final storages = [
      for (final s in all.storages)
        if (s.node == node) s,
    ];
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text(node),
          actions: [
            if (access.can('POST', '/nodes/{node}/termproxy', place) && (row?.online ?? true))
              IconButton(
                tooltip: 'Shell',
                icon: const Icon(Ic.squareTerminal, size: 20),
                onPressed: () => openPage<void>(context, nodeShell(system, node)),
              ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              const Tab(text: 'Overview'),
              Tab(text: 'Guests ${guests.length}'),
              Tab(text: 'Storage ${storages.length}'),
              const Tab(text: 'Manage'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _Overview(system: system, node: node, row: row, guests: guests),
            ListView(
              padding: pagePadding,
              children: [
                CreateButtons(system: system, nodes: [node]),
                if (guests.isEmpty) const EmptyState(icon: Ic.boxes, title: 'No guests on this node'),
                if (guests.isNotEmpty) ...[
                  GuestFloor(system: system, title: node, guests: guests),
                  const SizedBox(height: Space.x3),
                ],
                for (final g in guests)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: GuestTile(system: system, guest: g),
                  ),
              ],
            ),
            ListView(
              padding: pagePadding,
              children: [StoragesView(system: system, storages: storages)],
            ),
            ListView(
              padding: pagePadding,
              children: [EntryGroups(system: system, groups: nodeGroups, place: place)],
            ),
          ],
        ),
      ),
    );
  }
}

class _Overview extends ConsumerWidget {
  const _Overview({required this.system, required this.node, required this.row, required this.guests});

  final String system;
  final String node;
  final NodeRow? row;
  final List<Guest> guests;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    final place = {'node': node};
    final off = row != null && !row!.online;
    final power = [
      for (final s in _power(node, off))
        if (access.can(s.verb, s.path, place)) s,
    ];
    if (off) {
      return ListView(
        padding: pagePadding,
        children: [
          Center(
            child: DrawingView(ServerDrawing(ServerFigures(name: node, link: Link.lost))),
          ),
          const SizedBox(height: Space.x3),
          const Center(
            child: StatusLabel('', text: 'The cluster can’t reach it', tone: Tone.danger),
          ),
          const SizedBox(height: Space.x4),
          StepBar(system: system, steps: power, place: place, item: const J({}), name: node),
        ],
      );
    }
    return HostOverview(
      system: system,
      product: ProxmoxProduct.pve,
      node: node,
      title: node,
      power: power,
      charts: '/nodes/$node/rrddata',
    );
  }

  static List<AreaStep> _power(String node, bool off) => [
    if (off)
      AreaStep(
        'Wake it up',
        Ic.power,
        'POST',
        '/nodes/{node}/wakeonlan',
        done: 'The wake-up packet is sent. It works only if the network card is set up for it',
        primary: true,
      )
    else ...[
      AreaStep(
        'Reboot',
        Ic.rotateCw,
        'POST',
        '/nodes/{node}/status',
        values: (_) => const {'command': 'reboot'},
        confirm: (_) => 'Every guest on $node is shut down, and the node starts again',
        destructive: true,
        typed: true,
      ),
      AreaStep(
        'Shut down',
        Ic.powerOff,
        'POST',
        '/nodes/{node}/status',
        values: (_) => const {'command': 'shutdown'},
        confirm: (_) =>
            'Every guest on $node is shut down, and the node goes off. To turn it on again somebody has to be there, or it '
            'needs wake on LAN',
        destructive: true,
        typed: true,
      ),
      AreaStep(
        'Maintenance on',
        Ic.wrench,
        'PUT',
        '/nodes/{node}/maintenance',
        values: (_) => const {'maintenance-mode': 'enable'},
        confirm: (_) => 'The cluster moves the guests it looks after to other nodes',
      ),
      AreaStep(
        'Maintenance off',
        Ic.circleCheck,
        'PUT',
        '/nodes/{node}/maintenance',
        values: (_) => const {'maintenance-mode': 'disable'},
      ),
    ],
  ];
}

/// The guests of a node or a cluster as blocks on its floor, each to tap.
class GuestFloor extends StatelessWidget {
  const GuestFloor({super.key, required this.system, required this.title, required this.guests, this.open});

  final String system;
  final String title;
  final List<Guest> guests;
  final void Function(BuildContext context, Guest g)? open;

  @override
  Widget build(BuildContext context) => Center(
    child: DrawingView(
      FloorDrawing(title, [
        for (final g in guests) Block(g.name, g.look, kind: g.isVm ? BlockKind.machine : BlockKind.container),
      ]),
      onPick: (i) => open == null ? openGuest(context, system, guests[i]) : open!(context, guests[i]),
    ),
  );
}

class CreateButtons extends ConsumerWidget {
  const CreateButtons({super.key, required this.system, required this.nodes});

  final String system;
  final List<String> nodes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    final place = {'node': nodes.firstOrNull ?? ''};
    final vm = access.can('POST', '/nodes/{node}/qemu', place), ct = access.can('POST', '/nodes/{node}/lxc', place);
    if (!vm && !ct) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.x3),
      child: Wrap(
        spacing: Space.x2,
        runSpacing: Space.x2,
        children: [
          if (vm)
            OutlinedButton.icon(
              icon: const Icon(Ic.plus, size: 16),
              label: const Text('New VM'),
              onPressed: () => createGuest(context, system, nodes, container: false),
            ),
          if (ct)
            OutlinedButton.icon(
              icon: const Icon(Ic.plus, size: 16),
              label: const Text('New container'),
              onPressed: () => createGuest(context, system, nodes, container: true),
            ),
        ],
      ),
    );
  }
}
