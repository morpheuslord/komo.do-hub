import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/drawings/stores.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../pbs/datastore_screen.dart';
import '../pbs/models.dart';
import '../proxmox/charts.dart';
import '../proxmox/host_overview.dart';
import '../proxmox/host_pages.dart';
import '../proxmox/proxmox_client.dart';
import '../proxmox/tasks/past.dart';
import '../proxmox/tasks/task_screen.dart';
import '../proxmox/words.dart';
import '../pve/guest_tile.dart';
import '../pve/models.dart';
import '../pve/node_screen.dart';
import '../pve/pve_home.dart' show NodeTile, nodeFigures;
import '../pve/storage_screen.dart';
import '../state/system_api.dart';
import '../ui/notes_screen.dart';
import '../ui/pages.dart';
import 'direct.dart';
import 'models.dart';
import 'remote_guest_screen.dart';
import 'remote_settings.dart';
import 'remotes.dart';

/// One server or cluster of Datacenter Manager.
class RemoteScreen extends ConsumerWidget {
  const RemoteScreen({super.key, required this.system, required this.name});

  final String system;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchRemotes(ref, system);
    final r = value.value?.where((r) => r.name == name).firstOrNull;
    if (r == null) {
      return Scaffold(
        appBar: AppBar(title: Text(name)),
        body: SystemBody(
          system: system,
          value: value,
          onRetry: () => refreshRemotes(ref, system),
          builder: (_, _) => const EmptyState(icon: Ic.ghost, title: 'This server is gone'),
        ),
      );
    }
    final place = {'remote': name, 'id': name};
    final tabs = <(String, Widget)>[
      ('Overview', _Overview(system: system, r: r)),
      if (r.isBackup)
        ('Datastores', _Datastores(system: system, r: r))
      else ...[
        ('Guests ${r.guests.length}', _Guests(system: system, r: r)),
        ('Nodes', _Nodes(system: system, r: r)),
        (
          'Storage',
          RefreshIndicator(
            onRefresh: () => refreshRemotes(ref, system),
            child: ListView(
              padding: pagePadding,
              children: [
                StoragesView(
                  system: system,
                  storages: r.resources.distinctStorages,
                  open: (s) => RemoteStorageScreen(system: system, r: r, storage: s),
                ),
              ],
            ),
          ),
        ),
      ],
      (
        'Manage',
        ListView(
          padding: pagePadding,
          children: [
            DirectPanel(
              remote: r,
              missing: r.isBackup ? 'Jobs, pruning, restoring and settings' : 'New guests, storage and every setting',
            ),
            EntryGroups(system: system, groups: remoteGroups(r), place: place),
          ],
        ),
      ),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(name),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [for (final (t, _) in tabs) Tab(text: t)],
          ),
        ),
        body: TabBarView(children: [for (final (_, w) in tabs) w]),
      ),
    );
  }
}

class _Overview extends ConsumerWidget {
  const _Overview({required this.system, required this.r});

  final String system;
  final Remote r;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (words, tone) = r.state;
    final status = jList(
      watchGet(ref, system, '/remotes/status').value,
    ).where((s) => s.str('remote') == r.name).firstOrNull;
    final off = [for (final e in status?.objs('unreachable-endpoints') ?? const <J>[]) e.str('hostname')];
    final nodes = r.resources.nodes;
    final query = {'remote': r.name, 'limit': 6};
    final tasks = watchGet(ref, system, '/remotes/tasks/list', query);
    final recent = [for (final j in jList(tasks.value)) PxTask(j)];
    final worked = Worked(recent);
    if (r.isBackup && nodes.isNotEmpty) {
      return _BackupHost(system: system, r: r);
    }
    final cores = r.sum((n) => n.j.number('maxcpu')), memory = r.sum((n) => n.j.number('maxmem'));
    final stores = r.resources.distinctStorages.where((s) => s.ok);
    final total = stores.fold<double>(0, (a, s) => a + s.total), used = stores.fold<double>(0, (a, s) => a + s.used);
    final running = r.guests.where((g) => g.running).length, templates = r.guests.where((g) => g.template).length;
    return RefreshIndicator(
      onRefresh: () => refreshRemotes(ref, system),
      child: ListView(
        padding: pagePadding,
        children: [
          Center(
            child: nodes.length > 1
                ? DrawingView(
                    RackDrawing([for (final n in nodes.take(RackDrawing.cap)) nodeFigures(n)]),
                    maxWidth: 300,
                    onPick: (i) => openPage<void>(context, RemoteNodeScreen(system: system, r: r, node: nodes[i].name)),
                  )
                : DrawingView(
                    ServerDrawing(
                      nodes.isEmpty
                          ? ServerFigures(name: r.name, link: r.disabled ? Link.disabled : Link.lost)
                          : nodeFigures(nodes.first),
                    ),
                  ),
          ),
          const SizedBox(height: Space.x2),
          Center(
            child: StatusLabel('', text: words, tone: tone),
          ),
          const SizedBox(height: Space.x3),
          if (r.error.isNotEmpty)
            InlineNotice(
              r.error,
              tone: NoticeTone.danger,
              margin: const EdgeInsets.only(bottom: Space.x3),
              action: TextButton(
                onPressed: () => openPage<void>(context, CertificateScreen(system: system, r: r)),
                child: const Text('Certificate'),
              ),
            ),
          if (off.isNotEmpty)
            InlineNotice('Didn’t answer: ${off.join(', ')}', margin: const EdgeInsets.only(bottom: Space.x3)),
          if (nodes.isNotEmpty) ...[
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MetricBar(
                    label: 'CPU',
                    percent: cores <= 0 ? 0 : r.sum((n) => n.cpu * n.j.number('maxcpu')) / cores,
                    detail: 'of ${many(cores.round(), 'CPU')}',
                    metric: Metric.cpu,
                  ),
                  const SizedBox(height: Space.x3),
                  MetricBar(
                    label: 'Memory',
                    percent: memory <= 0 ? 0 : r.sum((n) => n.j.number('mem')) / memory * 100,
                    detail: '${Fmt.bytes(r.sum((n) => n.j.number('mem')))} of ${Fmt.bytes(memory)}',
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
          ],
          FactsPanel([
            if (nodes.isNotEmpty) ('Nodes', '${nodes.where((n) => n.online).length} of ${nodes.length} online'),
            if (r.guests.isNotEmpty)
              (
                'Guests',
                '$running running, ${r.guests.length - running - templates} off${templates == 0 ? '' : ', $templates templates'}',
              ),
            ('Version', status?.obj('versions').raw.values.toSet().join(', ') ?? ''),
            ('Last asked', status == null ? '' : when(status, 'last-collection')),
            ('Folder', r.folder),
            ('Also in the list as', status?.strs('same-cluster').join(', ') ?? ''),
            ('Address', r.addresses.join('\n')),
          ]),
          if (r.guests.isNotEmpty) ...[
            const SizedBox(height: Space.x3),
            GuestFloor(system: system, title: r.name, guests: r.guests, open: (c, g) => openRemoteGuest(c, system, g)),
          ],
          PageHeader(
            'Latest tasks',
            trailing: TextButton(
              onPressed: () => openPage<void>(
                context,
                TaskListScreen(system: system, path: '/remotes/tasks/list', query: {'remote': r.name}),
              ),
              child: const Text('All'),
            ),
          ),
          for (final t in recent) TaskTile(system: system, task: t, worked: worked),
          if (tasks.hasValue && recent.isEmpty) Text('None yet', style: context.text.bodySmall),
        ],
      ),
    );
  }
}

/// Reboot and shut down, for a machine that Datacenter Manager reaches at
/// [path].
List<AreaStep> _hostPower(String path, {required bool guests}) => [
  for (final (label, icon, command, text) in [
    (
      'Reboot',
      Ic.rotateCw,
      'reboot',
      guests
          ? 'Its guests go down, unless high availability moves them. It starts again by itself'
          : 'What runs now, like a backup, is cut off. It starts again by itself',
    ),
    (
      'Shut down',
      Ic.powerOff,
      'shutdown',
      '${guests ? 'Its guests go down' : 'What runs now is cut off'}. It can’t be turned on again from here, so somebody has '
          'to be there',
    ),
  ])
    AreaStep(
      label,
      icon,
      'POST',
      '$path/status',
      values: (_) => {'command': command},
      confirm: (_) => text,
      destructive: true,
      typed: true,
    ),
];

class _BackupHost extends ConsumerWidget {
  const _BackupHost({required this.system, required this.r});

  final String system;
  final Remote r;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system), place = {'remote': r.name};
    return HostOverview(
      system: system,
      product: ProxmoxProduct.pbs,
      node: 'localhost',
      title: r.name,
      base: r.path,
      apt: '${r.path}/nodes/localhost',
      place: place,
      power: [
        for (final s in _hostPower('/pbs/remotes/{remote}', guests: false))
          if (access.can(s.verb, s.path, place)) s,
      ],
      charts: '${r.path}/rrddata',
    );
  }
}

class _Guests extends ConsumerWidget {
  const _Guests({required this.system, required this.r});

  final String system;
  final Remote r;

  @override
  Widget build(BuildContext context, WidgetRef ref) => RefreshIndicator(
    onRefresh: () => refreshRemotes(ref, system),
    child: ListView(
      padding: pagePadding,
      children: [
        if (r.guests.isEmpty) const EmptyState(icon: Ic.boxes, title: 'No guests'),
        for (final g in r.guests)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.x2),
            child: GuestTile(
              system: system,
              guest: g,
              showNode: r.resources.nodes.length > 1,
              open: (c, g) => openRemoteGuest(c, system, g),
            ),
          ),
      ],
    ),
  );
}

class _Nodes extends ConsumerWidget {
  const _Nodes({required this.system, required this.r});

  final String system;
  final Remote r;

  @override
  Widget build(BuildContext context, WidgetRef ref) => RefreshIndicator(
    onRefresh: () => refreshRemotes(ref, system),
    child: ListView(
      padding: pagePadding,
      children: [
        for (final n in r.resources.nodes)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.x2),
            child: NodeTile(
              node: n,
              guests: r.resources.guestsOn(n.name),
              onTap: () => openPage<void>(context, RemoteNodeScreen(system: system, r: r, node: n.name)),
            ),
          ),
      ],
    ),
  );
}

/// One node of a cluster that Datacenter Manager reaches.
class RemoteNodeScreen extends ConsumerWidget {
  const RemoteNodeScreen({super.key, required this.system, required this.r, required this.node});

  final String system;
  final Remote r;
  final String node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = '${r.path}/nodes/${Uri.encodeComponent(node)}';
    const tpl = '/pve/remotes/{remote}/nodes/{node}';
    final place = {'remote': r.name, 'node': node};
    final access = watchAccess(ref, system);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(node),
          actions: [
            if (access.can('POST', '$tpl/termproxy', place))
              IconButton(
                tooltip: 'Shell',
                icon: const Icon(Ic.squareTerminal, size: 20),
                onPressed: () => openPage<void>(context, remoteTerminal(system, node, 'Shell on ${r.name}', base)),
              ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Overview'),
              Tab(text: 'Manage'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            HostOverview(
              system: system,
              product: ProxmoxProduct.pve,
              node: node,
              title: node,
              base: base,
              place: place,
              power: [
                for (final s in _hostPower(tpl, guests: true))
                  if (access.can(s.verb, s.path, place)) s,
              ],
              charts: '$base/rrddata',
            ),
            ListView(
              padding: pagePadding,
              children: [
                DirectPanel(
                  remote: r,
                  missing: 'Drives, network and every setting',
                  open: (s) => NodeScreen(system: s, node: node),
                ),
                EntryGroups(
                  system: system,
                  place: place,
                  groups: [
                    (
                      'Node',
                      [
                        PageEntry(
                          'Notes',
                          Ic.notebookPen,
                          (s, p) => NotesScreen(system: s, path: '$base/config'),
                          reads: '$tpl/config',
                        ),
                        Area(
                          'Network',
                          Ic.network,
                          '$tpl/network',
                          idKey: 'iface',
                          reads: false,
                          edits: false,
                          deletes: false,
                          line: (j) => dots([j.str('type'), j.str('cidr'), j.str('comments').trim()]),
                          state: (j) => flag(j, 'active') ? ('Active', Tone.success) : ('Not active', Tone.idle),
                        ),
                        Area('Subscription', Ic.creditCard, '$tpl/subscription', single: true, edits: false),
                        PageEntry(
                          'Tasks',
                          Ic.listChecks,
                          (s, p) => TaskListScreen(
                            system: s,
                            path: '/remotes/tasks/list',
                            query: {'remote': r.name, 'node': node},
                          ),
                        ),
                      ],
                    ),
                    (
                      'Firewall',
                      [
                        Area('Settings', Ic.shieldCheck, '$tpl/firewall/options', single: true),
                        remoteRules('$tpl/firewall/rules'),
                      ],
                    ),
                    ('Updates', remoteUpdates(tpl)),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Updates of a machine reached at [tpl]: shown and looked for from here,
/// and installed in its shell.
List<Entry> remoteUpdates(String tpl) => [
  Area(
    'Updates',
    Ic.packageCheck,
    '$tpl/apt/update',
    name: (j) => j.str('Package'),
    line: (j) => dots(['${j.str('OldVersion', 'new')} to ${j.str('Version')}', j.str('Origin'), j.str('Title')]),
    empty: 'Everything is up to date',
    note: 'To install them, open the shell and run: apt full-upgrade',
    tools: [
      AreaStep('Look for updates', Ic.refreshCw, 'POST', '$tpl/apt/update', done: 'Package lists are up to date'),
      AreaStep.open(
        'Open the shell',
        Ic.squareTerminal,
        (s, p, _) => remoteTerminal(s, p['node'] ?? p['remote']!, 'Shell on ${p['remote']}', fillPath(tpl, p)),
      ),
    ],
    steps: [
      AreaStep.open(
        'What changed',
        Ic.scrollText,
        (s, p, j) => ServerTextScreen(
          system: s,
          path: '${fillPath(tpl, p)}/apt/changelog',
          query: {'name': j.str('Package'), 'version': j.str('Version')},
          title: j.str('Package'),
        ),
      ),
    ],
  ),
  Area(
    'Update history',
    Ic.history,
    '$tpl/apt/history',
    name: (j) => when(j, 'start-time'),
    line: (j) => dots(['${j.objs('packages').length} packages', j.str('command-line')]),
    state: (j) => j.str('error').isEmpty ? ('Done', Tone.success) : ('Failed', Tone.danger),
    order: (a, b) => b.integer('start-time') - a.integer('start-time'),
    empty: 'No updates yet',
    reads: false,
  ),
  Area(
    'Repositories',
    Ic.library,
    '$tpl/apt/repositories',
    subtitle: 'Only to look at from here',
    listOf: (a) => [
      for (final f in J.of(a).objs('files'))
        for (final r in f.objs('repositories')) J({...r.raw, 'file': f.str('path')}),
    ],
    name: (j) => dots([j.strs('URIs').join(' '), j.strs('Suites').join(' ')]),
    line: (j) => dots([j.strs('Components').join(' '), j.str('file')]),
    state: (j) => flag(j, 'Enabled') ? ('On', Tone.success) : ('Off', Tone.idle),
    reads: false,
    edits: false,
    deletes: false,
  ),
];

/// How full a storage of another server is, now and over time.
class RemoteStorageScreen extends ConsumerWidget {
  const RemoteStorageScreen({super.key, required this.system, required this.r, required this.storage});

  final String system;
  final Remote r;
  final StorageRow storage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = storage;
    final path = '${r.path}/nodes/${Uri.encodeComponent(s.node)}/storage/${Uri.encodeComponent(s.name)}';
    final value = watchGet(ref, system, '$path/status');
    return Scaffold(
      appBar: AppBar(title: Text(s.name)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, '$path/status'),
        builder: (context, data) {
          final j = J.of(data), size = j.number('total');
          final percent = size <= 0 ? null : j.number('used') / size * 100;
          return ListView(
            padding: pagePadding,
            children: [
              Center(
                child: DrawingView(
                  StoresDrawing([
                    StoreFigure(name: s.name, percent: percent, ok: flag(j, 'active', true), shared: s.shared),
                  ]),
                  maxWidth: 220,
                ),
              ),
              const SizedBox(height: Space.x3),
              Panel(
                child: MetricBar(
                  label: 'Used',
                  percent: percent ?? 0,
                  detail: '${Fmt.bytes(j.number('used'))} of ${Fmt.bytes(size)}',
                  metric: Metric.disk,
                ),
              ),
              const SizedBox(height: Space.x3),
              FactsPanel([
                ('Kind', j.str('type')),
                ('Holds', [for (final c in j.str('content').split(',')) contentKinds[c]?.$1 ?? c].join(', ')),
                ('Shared', flag(j, 'shared') ? 'By every node' : 'Only ${s.node}'),
              ]),
              const SizedBox(height: Space.x3),
              DirectPanel(
                remote: r,
                missing: 'Its files, uploads and backups',
                open: (d) => StorageScreen(system: d, node: s.node, storage: s.name),
              ),
              const PageHeader('Over time'),
              RrdPanel(system: system, path: '$path/rrddata', charts: storageCharts),
            ],
          );
        },
      ),
    );
  }
}

class _Datastores extends ConsumerWidget {
  const _Datastores({required this.system, required this.r});

  final String system;
  final Remote r;

  @override
  Widget build(BuildContext context, WidgetRef ref) => RefreshIndicator(
    onRefresh: () => refreshRemotes(ref, system),
    child: ListView(
      padding: pagePadding,
      children: [
        if (r.datastores.isEmpty) const EmptyState(icon: Ic.database, title: 'No datastores'),
        if (r.datastores.isNotEmpty)
          Center(child: DrawingView(StoresDrawing([for (final d in r.datastores) storeFigure(d)]))),
        const SizedBox(height: Space.x3),
        for (final d in r.datastores)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.x2),
            child: RemoteStoreTile(system: system, r: r, d: d),
          ),
      ],
    ),
  );
}

class RemoteStoreTile extends StatelessWidget {
  const RemoteStoreTile({super.key, required this.system, required this.r, required this.d, this.showRemote = false});

  final String system;
  final Remote r;
  final Datastore d;
  final bool showRemote;

  @override
  Widget build(BuildContext context) {
    final (words, tone) = d.state;
    return Panel(
      onTap: () => openPage<void>(context, RemoteDatastoreScreen(system: system, r: r, d: d)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(d.name, style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600)),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: StatusLabel('', dense: true, text: words, tone: tone),
              ),
            ],
          ),
          if (showRemote) Text(r.name, style: context.text.bodySmall),
          if (d.percent != null) ...[
            const SizedBox(height: Space.x2),
            MetricBar(
              label: 'Used',
              percent: d.percent!,
              detail: '${Fmt.bytes(d.used)} of ${Fmt.bytes(d.size)}',
              metric: Metric.disk,
            ),
          ],
        ],
      ),
    );
  }
}

/// A datastore of another backup server: how full it is and what it holds.
class RemoteDatastoreScreen extends ConsumerStatefulWidget {
  const RemoteDatastoreScreen({super.key, required this.system, required this.r, required this.d});

  final String system;
  final Remote r;
  final Datastore d;

  @override
  ConsumerState<RemoteDatastoreScreen> createState() => _RemoteDatastoreScreenState();
}

class _RemoteDatastoreScreenState extends ConsumerState<RemoteDatastoreScreen> {
  String _ns = '';

  @override
  Widget build(BuildContext context) {
    final r = widget.r, d = widget.d, system = widget.system;
    final path = '${r.path}/datastore/${Uri.encodeComponent(d.name)}';
    final spaces = [
      for (final n in jList(watchGet(ref, system, '$path/namespaces').value))
        if (n.str('ns').isNotEmpty) n.str('ns'),
    ];
    final got = watchGet(ref, system, '$path/snapshots', inNs(_ns));
    final groups = <String, List<Snapshot>>{};
    for (final j in jList(got.value)) {
      final s = Snapshot(j);
      groups.putIfAbsent(s.group, () => []).add(s);
    }
    final names = groups.keys.toList()..sort();
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(d.name),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Overview'),
              Tab(text: 'Backups'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            ListView(
              padding: pagePadding,
              children: [
                Center(child: DrawingView(StoresDrawing([storeFigure(d)]), maxWidth: 220)),
                const SizedBox(height: Space.x3),
                if (d.broken > 0)
                  InlineNotice(
                    '${d.broken} damaged pieces of data. Verify it on the server itself',
                    tone: NoticeTone.danger,
                    margin: const EdgeInsets.only(bottom: Space.x3),
                  ),
                if (d.percent != null)
                  Panel(
                    child: MetricBar(
                      label: 'Used',
                      percent: d.percent!,
                      detail: '${Fmt.bytes(d.used)} of ${Fmt.bytes(d.size)}',
                      metric: Metric.disk,
                    ),
                  ),
                const SizedBox(height: Space.x3),
                FactsPanel([
                  ('State', d.state.$1),
                  ('Full on', d.fullOn),
                  ('Each piece used', d.dedup > 0 ? '${d.dedup.toStringAsFixed(1)} times' : ''),
                  ('Kept on', d.s3 ? 'S3' : ''),
                ]),
                const SizedBox(height: Space.x3),
                DirectPanel(
                  remote: r,
                  missing: 'Pruning, checking, restoring and deleting backups',
                  open: (s) => DatastoreScreen(system: s, store: d.name, row: d),
                ),
                const PageHeader('Over time'),
                RrdPanel(system: system, path: '$path/rrddata', charts: storageCharts),
              ],
            ),
            SystemBody(
              system: system,
              value: got,
              onRetry: () => refreshGet(ref, system, '$path/snapshots', inNs(_ns)),
              builder: (context, _) => ListView(
                padding: pagePadding,
                children: [
                  if (spaces.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x3),
                      child: Wrap(
                        spacing: Space.x2,
                        children: [
                          for (final n in ['', ...spaces])
                            ChoiceChip(
                              label: Text(n.isEmpty ? 'Root' : n),
                              selected: _ns == n,
                              onSelected: (_) => setState(() => _ns = n),
                            ),
                        ],
                      ),
                    ),
                  if (names.isEmpty) const EmptyState(icon: Ic.archive, title: 'No backups here'),
                  for (final n in names) _GroupTile(name: n, snapshots: groups[n]!),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.name, required this.snapshots});

  final String name;
  final List<Snapshot> snapshots;

  @override
  Widget build(BuildContext context) {
    final all = [...snapshots]..sort((a, b) => b.time - a.time);
    final [type, ...id] = name.split('/');
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.x2),
      child: Panel(
        padding: EdgeInsets.zero,
        child: ExpansionTile(
          shape: const Border(),
          title: Text('${typeWord(type)} ${id.join('/')}'),
          subtitle: Text(
            dots([
              '${all.length} ${all.length == 1 ? 'backup' : 'backups'}',
              'latest ${Fmt.ago(all.first.time * 1000)}',
              first(all.first.j.str('comment')),
            ]),
            style: context.text.bodySmall,
          ),
          children: [
            for (final s in all)
              KeyValueRow(
                Fmt.dateTime(s.time * 1000),
                '',
                valueWidget: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(dots([Fmt.bytes(s.j.number('size')), s.crypt]), style: context.text.bodySmall),
                    StatusLabel('', dense: true, text: s.verified.$1, tone: s.verified.$2),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Everything about one server that isn't its guests.
List<(String, List<Entry>)> remoteGroups(Remote r) {
  final tpl = '/${r.type}/remotes/{remote}';
  return [
    (
      'This entry',
      [
        PageEntry(
          'Address and sign-in',
          Ic.settings2,
          (s, p) => remotesArea.itemPage(s, p, r.j),
          subtitle: 'Change, turn off or remove it',
        ),
        PageEntry(
          'Certificate',
          Ic.badgeCheck,
          (s, p) => CertificateScreen(system: s, r: r),
          when: (a, p) => a.can('POST', '/remotes/remote/{id}/probe-certificate', p),
        ),
        Area(
          'Permissions',
          Ic.lock,
          '/access/acl',
          keep: (j, _) => j.str('path') == '/resource/${r.name}' || j.str('path').startsWith('/resource/${r.name}/'),
          name: (j) => '${j.str('ugid')}: ${j.str('roleid')}',
          line: (j) => 'On ${j.str('path')}',
          reads: false,
          edits: false,
          deletes: false,
          empty: 'None of its own. Those above it count too',
        ),
      ],
    ),
    (
      'Server',
      [
        PageEntry(
          'Tasks',
          Ic.listChecks,
          (s, p) => TaskListScreen(system: s, path: '/remotes/tasks/list', query: {'remote': r.name}),
        ),
        if (!r.isBackup)
          PageEntry(
            'Bulk actions',
            Ic.listTodo,
            (s, p) => RemoteBulkScreen(system: s, remote: r.name),
            when: (a, p) => a.can('POST', '$tpl/bulk-action/guest/start', p),
            subtitle: 'Start, shut down, hibernate or move many',
          ),
        if (!r.isBackup) Area('Datacenter options', Ic.slidersHorizontal, '$tpl/options', single: true, edits: false),
        PageEntry(
          'Package versions',
          Ic.package,
          (s, p) => PackageVersionsScreen(system: s, remote: r.name),
          reads: '/remotes/remote/{id}/package-versions',
        ),
        if (r.isBackup)
          PageEntry(
            'Shell',
            Ic.squareTerminal,
            (s, p) => remoteTerminal(s, r.name, 'Shell', '${r.path}/nodes/localhost'),
            when: (a, p) => a.can('POST', '$tpl/nodes/{node}/termproxy', {...p, 'node': 'localhost'}),
          ),
      ],
    ),
    if (!r.isBackup)
      (
        'Firewall',
        [
          Area('Settings', Ic.shieldCheck, '$tpl/firewall/options', single: true, subtitle: 'For the whole cluster'),
          remoteRules('$tpl/firewall/rules'),
        ],
      ),
    if (r.isBackup)
      (
        'Updates',
        [
          for (final e in remoteUpdates('/pbs/remotes/{remote}/nodes/{node}'))
            PageEntry(e.title, e.icon, (s, p) => e.page(s, {...p, 'node': 'localhost'}), subtitle: e.subtitle),
        ],
      ),
  ];
}
