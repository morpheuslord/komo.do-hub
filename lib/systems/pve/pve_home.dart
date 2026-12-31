import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area_screens.dart';
import '../proxmox/tasks/past.dart';
import '../proxmox/tasks/task_screen.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import 'ceph_screen.dart';
import 'cluster_screen.dart';
import 'datacenter_areas.dart';
import 'guest_tile.dart';
import 'models.dart';
import 'node_screen.dart';
import 'storage_screen.dart';

/// Proxmox VE as a whole: the datacenter with its nodes, guests, storages
/// and settings.
class PveHome extends ConsumerWidget {
  const PveHome({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(systemProfileProvider(system))?.name ?? 'Proxmox VE';
    final value = watchGet(ref, system, '/cluster/resources');
    final all = ClusterResources(value.value);
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: Text(name),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              const Tab(text: 'Overview'),
              Tab(text: 'Guests ${value.hasValue ? all.guests.length : ''}'),
              const Tab(text: 'Nodes'),
              const Tab(text: 'Storage'),
              const Tab(text: 'Datacenter'),
            ],
          ),
        ),
        body: SystemBody(
          system: system,
          value: value,
          onRetry: () => refreshGet(ref, system, '/cluster/resources'),
          builder: (context, _) => TabBarView(
            children: [
              _Overview(system: system, all: all),
              GuestsView(system: system, all: all),
              _Nodes(system: system, all: all),
              RefreshIndicator(
                onRefresh: () => refreshGet(ref, system, '/cluster/resources'),
                child: ListView(
                  padding: pagePadding,
                  children: [StoragesView(system: system, storages: all.distinctStorages)],
                ),
              ),
              ListView(
                padding: pagePadding,
                children: [EntryGroups(system: system, groups: datacenterGroups)],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

ServerFigures nodeFigures(NodeRow n) => ServerFigures(
  name: n.name,
  link: n.online ? Link.ok : (n.known ? Link.lost : Link.unknown),
  cpu: n.cpu,
  memory: n.memory,
  disk: n.disk,
  disks: [n.disk],
  traffic: n.online,
);

class _Overview extends ConsumerStatefulWidget {
  const _Overview({required this.system, required this.all});

  final String system;
  final ClusterResources all;

  @override
  ConsumerState<_Overview> createState() => _OverviewState();
}

class _OverviewState extends ConsumerState<_Overview> {
  int? _picked;

  /// Whether the online nodes have a subscription.
  static String _support(List<J> rows) {
    final levels = [
      for (final n in rows)
        if (n.str('type') == 'node' && n.integer('online') == 1 && n.has('level')) n.str('level'),
    ];
    if (levels.isEmpty) return '';
    final having = levels.where((l) => l.isNotEmpty).length;
    return having == 0
        ? 'No subscription'
        : having == levels.length
        ? 'Subscription on every node'
        : 'Subscription on $having of ${levels.length} nodes';
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.all, system = widget.system;
    final rows = jList(watchGet(ref, system, '/cluster/status').value);
    // Only where a storage shows that there is one: the call fails otherwise.
    final ceph = all.storages.any((s) => const {'rbd', 'cephfs'}.contains(s.j.str('plugintype')))
        ? CephScreen.health(J.of(watchGet(ref, system, '/cluster/ceph/status').value).obj('health').str('status')).$1
        : '';
    final cluster = rows.where((j) => j.str('type') == 'cluster').firstOrNull;
    final running = all.guests.where((g) => g.running).length;
    final templates = all.guests.where((g) => g.template).length;
    final lost = [
      for (final n in all.nodes)
        if (!n.online && n.known) n.name,
    ];
    final gone = [
      for (final s in all.distinctStorages)
        if (!s.ok) s.name,
    ];
    final failed = [
      for (final g in all.guests)
        if (g.hastate == 'error') g.name,
    ];
    final tasks = watchGet(ref, system, '/cluster/tasks');
    final recent = [for (final j in jList(tasks.value)) PxTask(j)];
    final worked = Worked(recent);
    double sum(double Function(NodeRow) f) => all.nodes.where((n) => n.online).fold(0, (a, n) => a + f(n));
    final cores = sum((n) => n.cores.toDouble());
    final memory = sum((n) => n.j.number('maxmem'));
    final pools = all.distinctStorages.where((s) => s.ok);
    final total = pools.fold<double>(0, (a, s) => a + s.total), used = pools.fold<double>(0, (a, s) => a + s.used);
    return RefreshIndicator(
      onRefresh: () => refreshGet(ref, system, '/cluster/resources'),
      child: ListView(
        padding: pagePadding,
        children: [
          if (all.nodes.length == 1)
            Center(
              child: GestureDetector(
                onTap: () => openPage<void>(context, NodeScreen(system: system, node: all.nodes.first.name)),
                child: DrawingView(ServerDrawing(nodeFigures(all.nodes.first))),
              ),
            )
          else if (all.nodes.isNotEmpty)
            Center(
              child: DrawingView(
                RackDrawing([for (final n in all.nodes.take(RackDrawing.cap)) nodeFigures(n)]),
                maxWidth: 300,
                picked: _picked,
                onPick: (i) {
                  if (_picked == i) {
                    openPage<void>(context, NodeScreen(system: system, node: all.nodes[i].name));
                  } else {
                    setState(() => _picked = i);
                  }
                },
              ),
            ),
          const SizedBox(height: Space.x3),
          if (lost.isNotEmpty)
            InlineNotice(
              'The cluster can’t reach ${lost.join(', ')}',
              tone: NoticeTone.danger,
              margin: const EdgeInsets.only(bottom: Space.x2),
            ),
          if (cluster != null && cluster.integer('quorate') != 1)
            const InlineNotice(
              'The cluster has no majority, so nothing can be changed or started',
              tone: NoticeTone.danger,
              margin: EdgeInsets.only(bottom: Space.x2),
            ),
          if (gone.isNotEmpty)
            InlineNotice('Storage out of reach: ${gone.join(', ')}', margin: const EdgeInsets.only(bottom: Space.x2)),
          if (failed.isNotEmpty)
            InlineNotice(
              'High availability gave up on ${failed.join(', ')}',
              tone: NoticeTone.danger,
              margin: const EdgeInsets.only(bottom: Space.x2),
            ),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MetricBar(
                  label: 'CPU',
                  percent: cores <= 0 ? 0 : sum((n) => n.cpu * n.cores) / cores,
                  detail: 'of ${many(cores.round(), 'CPU')}',
                  metric: Metric.cpu,
                ),
                const SizedBox(height: Space.x3),
                MetricBar(
                  label: 'Memory',
                  percent: memory <= 0 ? 0 : sum((n) => n.j.number('mem')) / memory * 100,
                  detail: '${Fmt.bytes(sum((n) => n.j.number('mem')))} of ${Fmt.bytes(memory)}',
                  metric: Metric.memory,
                ),
                const SizedBox(height: Space.x3),
                MetricBar(
                  label: 'Storage',
                  percent: total <= 0 ? 0 : used / total * 100,
                  detail: '${Fmt.bytes(used)} of ${Fmt.bytes(total)}',
                  metric: Metric.disk,
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.x3),
          FactsPanel([
            (
              'Guests',
              '$running running, ${all.guests.length - running - templates} off${templates == 0 ? '' : ', ${many(templates, 'template')}'}',
            ),
            ('Nodes', '${all.nodes.where((n) => n.online).length} of ${all.nodes.length} online'),
            if (cluster != null) ('Cluster', cluster.str('name')),
            ('Support', _support(rows)),
            if (ceph.isNotEmpty) ('Ceph', ceph),
          ]),
          const SizedBox(height: Space.x3),
          if (all.guests.isNotEmpty)
            GuestFloor(system: system, title: cluster?.str('name') ?? 'Guests', guests: all.guests),
          PageHeader(
            'Latest tasks',
            trailing: TextButton(
              onPressed: () =>
                  openPage<void>(context, TaskListScreen(system: system, path: '/cluster/tasks', canFilter: false)),
              child: const Text('All'),
            ),
          ),
          for (final t in recent.take(6)) TaskTile(system: system, task: t, worked: worked),
          if (tasks.hasValue && recent.isEmpty) Text('None yet', style: context.text.bodySmall),
          if (cluster == null && all.nodes.length == 1)
            Padding(
              padding: const EdgeInsets.only(top: Space.x4),
              child: LinkPanel([
                LinkRow(
                  Ic.waypoints,
                  'Cluster',
                  () => openPage<void>(context, ClusterScreen(system: system)),
                  subtitle: 'This server is on its own. Create a cluster or join one',
                ),
              ]),
            ),
        ],
      ),
    );
  }
}

enum _Kind { all, vms, containers, templates }

/// Every guest of the cluster with a search and filters.
class GuestsView extends ConsumerStatefulWidget {
  const GuestsView({super.key, required this.system, required this.all});

  final String system;
  final ClusterResources all;

  @override
  ConsumerState<GuestsView> createState() => _GuestsViewState();
}

class _GuestsViewState extends ConsumerState<GuestsView> {
  String _filter = '';
  _Kind _kind = _Kind.all;
  bool _on = false;

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final g in widget.all.guests)
        if (switch (_kind) {
              _Kind.all => true,
              _Kind.vms => g.isVm && !g.template,
              _Kind.containers => !g.isVm && !g.template,
              _Kind.templates => g.template,
            } &&
            (!_on || g.running) &&
            (_filter.isEmpty ||
                '${g.vmid} ${g.name} ${g.node} ${g.pool} ${g.tags.join(' ')}'.toLowerCase().contains(_filter)))
          g,
    ];
    return Column(
      children: [
        ListFilterField(
          hint: 'Search by name, number, tag or pool',
          onChanged: (v) => setState(() => _filter = v.toLowerCase().trim()),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: Row(
            children: [
              for (final (k, label) in const [
                (_Kind.all, 'All'),
                (_Kind.vms, 'VMs'),
                (_Kind.containers, 'Containers'),
                (_Kind.templates, 'Templates'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: Space.x2),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: _kind == k,
                    onSelected: (_) => setState(() => _kind = k),
                  ),
                ),
              FilterChip(
                label: const Text('Running'),
                selected: _on,
                showCheckmark: false,
                onSelected: (v) => setState(() => _on = v),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => refreshGet(ref, widget.system, '/cluster/resources'),
            child: ListView(
              padding: pagePadding,
              children: [
                CreateButtons(
                  system: widget.system,
                  nodes: [
                    for (final n in widget.all.nodes)
                      if (n.online) n.name,
                  ],
                ),
                if (widget.all.guests.isEmpty)
                  const EmptyState(icon: Ic.boxes, title: 'No guests yet')
                else if (shown.isEmpty)
                  const NoMatches(),
                for (final g in shown)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: GuestTile(system: widget.system, guest: g, showNode: widget.all.nodes.length > 1),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Nodes extends ConsumerWidget {
  const _Nodes({required this.system, required this.all});

  final String system;
  final ClusterResources all;

  @override
  Widget build(BuildContext context, WidgetRef ref) => RefreshIndicator(
    onRefresh: () => refreshGet(ref, system, '/cluster/resources'),
    child: ListView(
      padding: pagePadding,
      children: [
        for (final n in all.nodes)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.x2),
            child: NodeTile(
              node: n,
              guests: all.guestsOn(n.name),
              onTap: () => openPage<void>(context, NodeScreen(system: system, node: n.name)),
            ),
          ),
      ],
    ),
  );
}

/// One node in a list, with what it uses now.
class NodeTile extends StatelessWidget {
  const NodeTile({super.key, required this.node, required this.guests, required this.onTap});

  final NodeRow node;
  final List<Guest> guests;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final n = node;
    return Panel(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(n.name, style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600)),
              ),
              StatusLabel(
                '',
                dense: true,
                text: n.online ? 'Online' : 'Can’t be reached',
                tone: n.online ? Tone.success : Tone.danger,
              ),
            ],
          ),
          Text(
            dots([
              '${guests.where((g) => g.running).length} of ${guests.length} guests running',
              if (n.online) 'up ${Fmt.duration(Duration(seconds: n.j.integer('uptime')))}',
            ]),
            style: context.text.bodySmall!.copyWith(color: context.palette.textSecondary),
          ),
          if (n.online) ...[
            const SizedBox(height: Space.x3),
            MetricBar(label: 'CPU', percent: n.cpu, detail: 'of ${many(n.cores, 'CPU')}', metric: Metric.cpu),
            const SizedBox(height: Space.x2),
            MetricBar(
              label: 'Memory',
              percent: n.memory,
              detail: '${Fmt.bytes(n.j.number('mem'))} of ${Fmt.bytes(n.j.number('maxmem'))}',
              metric: Metric.memory,
            ),
          ],
        ],
      ),
    );
  }
}
