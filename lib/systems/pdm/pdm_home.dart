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
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/api_browser.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../pbs/config_areas.dart' show aclArea, pbsRealms, pbsUsers;
import '../pbs/pbs_home.dart' show hostPower;
import '../proxmox/consoles.dart';
import '../proxmox/host_areas.dart';
import '../proxmox/host_overview.dart';
import '../proxmox/proxmox_client.dart';
import '../proxmox/shared_areas.dart';
import '../proxmox/tasks/past.dart';
import '../proxmox/tasks/task_screen.dart';
import '../proxmox/words.dart';
import '../pve/guest_tile.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/notes_screen.dart';
import '../ui/pages.dart';
import 'figures.dart';
import 'manager_areas.dart';
import 'models.dart';
import 'remote_guest_screen.dart';
import 'remote_screen.dart';
import 'remote_settings.dart';
import 'remotes.dart';

const _host = {'node': 'localhost'};

/// Datacenter Manager as a whole: every server it looks after, their guests
/// and datastores, and its own settings.
class PdmHome extends ConsumerWidget {
  const PdmHome({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(systemProfileProvider(system))?.name ?? 'Datacenter Manager';
    final value = watchRemotes(ref, system);
    final remotes = value.value ?? const <Remote>[];
    final guests = remotes.fold(0, (a, r) => a + r.guests.length);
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
              Tab(text: 'Servers ${value.hasValue ? remotes.length : ''}'),
              Tab(text: 'Guests ${value.hasValue ? guests : ''}'),
              const Tab(text: 'Datastores'),
              const Tab(text: 'Manage'),
            ],
          ),
        ),
        body: SystemBody(
          system: system,
          value: value,
          onRetry: () => refreshRemotes(ref, system),
          builder: (context, _) => TabBarView(
            children: [
              _Overview(system: system, remotes: remotes),
              _Servers(system: system, remotes: remotes),
              _Guests(system: system, remotes: remotes),
              _Datastores(system: system, remotes: remotes),
              ListView(
                padding: pagePadding,
                children: [EntryGroups(system: system, groups: _groups(name), place: _host)],
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<(String, List<Entry>)> _groups(String name) => [
    (
      'All servers',
      [
        PageEntry(
          'Tasks',
          Ic.listChecks,
          (s, p) => TaskListScreen(system: s, path: '/remotes/tasks/list'),
          reads: '/remotes/tasks/list',
        ),
        PageEntry(
          'How tasks ended',
          Ic.circleCheck,
          (s, p) => TaskCountsScreen(system: s),
          reads: '/remotes/tasks/statistics',
        ),
        PageEntry(
          'What uses most',
          Ic.chartLine,
          (s, p) => BusiestScreen(system: s),
          subtitle: 'Guests, nodes and storage over time',
          reads: '/resources/top-entities',
        ),
        updatesOverview,
        firewallOverview,
        migrations,
        PageEntry(
          'Bulk actions',
          Ic.listTodo,
          (s, p) => RemoteBulkScreen(system: s),
          subtitle: 'Start, shut down or hibernate many guests',
          when: (a, p) => a.schema?.has('POST', '/pve/remotes/{remote}/bulk-action/guest/start') ?? false,
        ),
        cephClusters,
      ],
    ),
    ('Networks across servers', [sdnZones, sdnVnets, sdnControllers]),
    ('Order', [remotesArea, folders, views]),
    ('Subscriptions', [subscriptionKeys, subscriptionNodes]),
    ('Automatic installation', [preparedAnswers, installTokens, installations]),
    (
      'Access',
      [
        pbsUsers,
        aclArea(),
        roles(editable: false),
        pbsRealms,
        const Area(
          'WebAuthn',
          Ic.fingerprint,
          '/config/access/tfa/webauthn',
          single: true,
          subtitle: 'The address passkeys and security keys belong to',
          note: 'Changing the ID or the name makes every key that is set up stop working',
        ),
      ],
    ),
    (
      'This manager',
      [
        PageEntry(
          'How it is doing',
          Ic.gauge,
          (s, p) => Scaffold(
            appBar: AppBar(title: Text(name)),
            body: Consumer(
              builder: (context, ref, _) => HostOverview(
                system: s,
                product: ProxmoxProduct.pdm,
                node: 'localhost',
                title: name,
                power: [
                  for (final step in hostPower)
                    if (watchAccess(ref, s).can(step.verb, step.path, _host)) step,
                ],
                charts: '/nodes/localhost/rrddata',
              ),
            ),
          ),
          reads: '/nodes/{node}/status',
          subtitle: 'CPU, memory, load, and turning it off',
        ),
        PageEntry(
          'Shell',
          Ic.squareTerminal,
          (s, p) => NodeShell(system: s, title: name, base: '/nodes/localhost'),
          when: (a, p) => a.can('POST', '/nodes/{node}/termproxy', _host),
        ),
        PageEntry(
          'Notes',
          Ic.notebookPen,
          (s, p) => NotesScreen(system: s, path: '/config/notes', field: 'notes', clears: false),
          reads: '/config/notes',
        ),
        const Area(
          'Names on the certificate',
          Ic.badgeCheck,
          '/config/certificate',
          single: true,
          subtitle: 'Which ones ACME asks for',
        ),
        acmeAccounts('/config/acme'),
        acmePlugins('/config/acme'),
      ],
    ),
    ...hostGroups(ProxmoxProduct.pdm),
    ('Everything else', [PageEntry('All functions', Ic.braces, (s, p) => ApiBrowserScreen(system: s))]),
  ];
}

ServerFigures _figures(Remote r) {
  final cores = r.sum((n) => n.j.number('maxcpu')), memory = r.sum((n) => n.j.number('maxmem'));
  final stores = r.resources.distinctStorages.where((s) => s.ok);
  final size = r.isBackup
      ? r.datastores.fold<double>(0, (a, d) => a + d.size)
      : stores.fold<double>(0, (a, s) => a + s.total);
  final used = r.isBackup
      ? r.datastores.fold<double>(0, (a, d) => a + d.used)
      : stores.fold<double>(0, (a, s) => a + s.used);
  final disk = size <= 0 ? 0.0 : used / size * 100;
  final (_, tone) = r.state;
  return ServerFigures(
    name: r.name,
    link: r.disabled
        ? Link.disabled
        : tone == Tone.danger
        ? Link.lost
        : tone == Tone.idle
        ? Link.unknown
        : Link.ok,
    cpu: cores <= 0 ? 0 : r.sum((n) => n.cpu * n.j.number('maxcpu')) / cores,
    memory: memory <= 0 ? 0 : r.sum((n) => n.j.number('mem')) / memory * 100,
    disk: disk,
    disks: [disk],
    traffic: r.guests.any((g) => g.running),
  );
}

void _open(BuildContext context, String system, Remote r) =>
    openPage<void>(context, RemoteScreen(system: system, name: r.name));

class _Overview extends ConsumerStatefulWidget {
  const _Overview({required this.system, required this.remotes});

  final String system;
  final List<Remote> remotes;

  @override
  ConsumerState<_Overview> createState() => _OverviewState();
}

class _OverviewState extends ConsumerState<_Overview> {
  int? _picked;

  @override
  Widget build(BuildContext context) {
    final system = widget.system, remotes = widget.remotes;
    final s = J.of(watchGet(ref, system, '/resources/status').value);
    if (remotes.isEmpty) {
      return EmptyState(
        icon: Ic.server,
        title: 'No servers yet',
        message: 'Add the Proxmox VE and Backup Server machines this manager should look after',
        action: FilledButton(
          onPressed: () => openPage<void>(context, AddRemoteScreen(system: system)),
          child: const Text('Add a server'),
        ),
      );
    }
    final bad = remotes.where((r) => r.state.$2 == Tone.danger).toList();
    final now = DateTime.now();
    final since = DateTime(now.year, now.month, now.day - 2).millisecondsSinceEpoch ~/ 1000;
    final failedQuery = {'errors': true, 'limit': 5, 'since': since};
    final failed = [for (final j in jList(watchGet(ref, system, '/remotes/tasks/list', failedQuery).value)) PxTask(j)];
    const latestQuery = {'limit': 6};
    final latest = watchGet(ref, system, '/remotes/tasks/list', latestQuery);
    final recent = [for (final j in jList(latest.value)) PxTask(j)];
    // What worked after a failure is not among the failures.
    final later = failed.any(canRepeat)
        ? jList(watchGet(ref, system, '/remotes/tasks/list', {'limit': 500, 'since': since}).value)
        : const <J>[];
    final worked = Worked([...recent, for (final j in later) PxTask(j)]);
    final off = [
      for (final r in remotes)
        for (final n in r.resources.nodes)
          if (!n.online && !r.isBackup) '${n.name} of ${r.name}',
    ];
    Widget bar(String label, J j, String whole, Metric m, String Function(double) f) => MetricBar(
      label: label,
      percent: j.number(whole) <= 0 ? 0 : j.number('used') / j.number(whole) * 100,
      detail: '${f(j.number('used'))} of ${f(j.number(whole))}',
      metric: m,
    );
    final busy = [
      for (final g in remotes.expand((r) => r.guests))
        if (g.running) g,
    ]..sort((a, b) => b.cpu.compareTo(a.cpu));
    final vms = s.obj('qemu'), cts = s.obj('lxc');
    String counts(J j) => [
      '${j.integer('running')} running',
      '${j.integer('stopped')} off',
      if (j.integer('unknown') > 0) '${j.integer('unknown')} unknown',
      if (j.integer('template') > 0) many(j.integer('template'), 'template'),
    ].join(', ');
    return RefreshIndicator(
      onRefresh: () => Future.wait([
        refreshRemotes(ref, system),
        refreshGet(ref, system, '/resources/status'),
        refreshGet(ref, system, '/remotes/tasks/list', latestQuery),
      ]),
      child: ListView(
        padding: pagePadding,
        children: [
          Center(
            child: DrawingView(
              RackDrawing([for (final r in remotes.take(RackDrawing.cap)) _figures(r)]),
              maxWidth: 300,
              picked: _picked,
              onPick: (i) => _picked == i ? _open(context, system, remotes[i]) : setState(() => _picked = i),
            ),
          ),
          const SizedBox(height: Space.x3),
          for (final r in bad)
            InlineNotice(
              '${r.name}: ${r.error.isEmpty ? 'can’t be reached' : r.error}',
              tone: NoticeTone.danger,
              margin: const EdgeInsets.only(bottom: Space.x2),
              action: TextButton(onPressed: () => _open(context, system, r), child: const Text('Show')),
            ),
          if (off.isNotEmpty)
            InlineNotice(
              'Offline: ${off.join(', ')}',
              tone: NoticeTone.danger,
              margin: const EdgeInsets.only(bottom: Space.x2),
            ),
          if (s.raw.isNotEmpty)
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  bar('CPU', s.obj('pve_cpu_stats'), 'max', Metric.cpu, (v) => v.toStringAsFixed(v < 10 ? 1 : 0)),
                  const SizedBox(height: Space.x3),
                  bar('Memory', s.obj('pve_memory_stats'), 'total', Metric.memory, Fmt.bytes),
                  const SizedBox(height: Space.x3),
                  bar('Storage', s.obj('pve_storage_stats'), 'total', Metric.disk, Fmt.bytes),
                  if (s.obj('pbs_storage_stats').number('total') > 0) ...[
                    const SizedBox(height: Space.x3),
                    bar('Backup storage', s.obj('pbs_storage_stats'), 'total', Metric.disk, Fmt.bytes),
                  ],
                ],
              ),
            ),
          const SizedBox(height: Space.x3),
          FactsPanel([
            if (vms.raw.isNotEmpty) ('Virtual machines', counts(vms)),
            if (cts.raw.isNotEmpty) ('Containers', counts(cts)),
          ]),
          if (busy.isNotEmpty) ...[
            const PageHeader('Busiest guests'),
            for (final g in busy.take(4))
              Padding(
                padding: const EdgeInsets.only(bottom: Space.x2),
                child: _RemoteGuestTile(system: system, guest: g),
              ),
          ],
          if (failed.isNotEmpty) ...[
            const PageHeader('Failed in the last two days'),
            for (final t in failed) TaskTile(system: system, task: t, worked: worked),
          ],
          PageHeader(
            'Latest tasks',
            trailing: TextButton(
              onPressed: () => openPage<void>(context, TaskListScreen(system: system, path: '/remotes/tasks/list')),
              child: const Text('All'),
            ),
          ),
          for (final t in recent) TaskTile(system: system, task: t, worked: worked),
          if (latest.hasValue && recent.isEmpty) Text('None yet', style: context.text.bodySmall),
        ],
      ),
    );
  }
}

class _RemoteGuestTile extends StatelessWidget {
  const _RemoteGuestTile({required this.system, required this.guest});

  final String system;
  final RemoteGuest guest;

  @override
  Widget build(BuildContext context) =>
      GuestTile(system: system, guest: guest, showNode: true, open: (c, g) => openRemoteGuest(c, system, g));
}

class _Servers extends ConsumerWidget {
  const _Servers({required this.system, required this.remotes});

  final String system;
  final List<Remote> remotes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = {for (final r in remotes) r.folder}.toList()..sort();
    final can = watchAccess(ref, system).can('POST', '/remotes/remote');
    return Scaffold(
      floatingActionButton: can
          ? CreateButton(
              label: 'Add server',
              onPressed: () => openPage<void>(context, AddRemoteScreen(system: system)),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () => refreshRemotes(ref, system),
        child: ListView(
          padding: pagePadding,
          children: [
            if (remotes.isEmpty) const EmptyState(icon: Ic.server, title: 'No servers yet'),
            for (final f in folders) ...[
              if (f.isNotEmpty) PageHeader(f),
              for (final r in remotes)
                if (r.folder == f)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: _RemoteTile(system: system, r: r),
                  ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RemoteTile extends StatelessWidget {
  const _RemoteTile({required this.system, required this.r});

  final String system;
  final Remote r;

  @override
  Widget build(BuildContext context) {
    final (words, tone) = r.state;
    final f = _figures(r), p = context.palette;
    final nodes = r.resources.nodes;
    return Panel(
      onTap: () => _open(context, system, r),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(r.isBackup ? Ic.archive : Ic.server, size: 18, color: p.textSecondary),
              const SizedBox(width: Space.x3),
              Expanded(
                child: Text(r.name, style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600)),
              ),
              StatusLabel('', dense: true, text: words, tone: tone),
            ],
          ),
          const SizedBox(height: Space.x1),
          Text(
            dots([
              r.isBackup ? 'Backup Server' : 'Proxmox VE',
              if (nodes.length > 1) '${nodes.length} nodes',
              if (r.guests.isNotEmpty)
                '${r.guests.where((g) => g.running).length} of ${r.guests.length} guests running',
              if (r.datastores.isNotEmpty)
                r.datastores.length == 1 ? '1 datastore' : '${r.datastores.length} datastores',
              if (nodes.isEmpty) r.addresses.join(', '),
            ]),
            style: context.text.bodySmall!.copyWith(color: p.textSecondary),
          ),
          if (nodes.isNotEmpty) ...[
            const SizedBox(height: Space.x3),
            MetricBar(label: 'CPU', percent: f.cpu, metric: Metric.cpu),
            const SizedBox(height: Space.x2),
            MetricBar(label: 'Memory', percent: f.memory, metric: Metric.memory),
            const SizedBox(height: Space.x2),
            MetricBar(label: r.isBackup ? 'Datastores' : 'Storage', percent: f.disk, metric: Metric.disk),
          ],
        ],
      ),
    );
  }
}

class _Guests extends ConsumerStatefulWidget {
  const _Guests({required this.system, required this.remotes});

  final String system;
  final List<Remote> remotes;

  @override
  ConsumerState<_Guests> createState() => _GuestsState();
}

class _GuestsState extends ConsumerState<_Guests> {
  String _filter = '';
  bool _on = false;
  String? _remote;

  @override
  Widget build(BuildContext context) {
    final words = _filter.split(' ').where((w) => w.isNotEmpty);
    final servers = [
      for (final r in widget.remotes)
        if (r.guests.isNotEmpty) r,
    ];
    final many = servers.length > 1;
    return Column(
      children: [
        ListFilterField(
          hint: 'Search by name, number, tag, pool or server',
          onChanged: (v) => setState(() => _filter = v.toLowerCase().trim()),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: Row(
            children: [
              FilterChip(
                label: const Text('Running'),
                selected: _on,
                showCheckmark: false,
                onSelected: (v) => setState(() => _on = v),
              ),
              if (many)
                for (final r in servers)
                  Padding(
                    padding: const EdgeInsets.only(left: Space.x2),
                    child: ChoiceChip(
                      label: Text(r.name),
                      selected: _remote == r.name,
                      onSelected: (v) => setState(() => _remote = v ? r.name : null),
                    ),
                  ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => refreshRemotes(ref, widget.system),
            child: ListView(
              padding: pagePadding,
              children: [
                if (servers.isEmpty) const EmptyState(icon: Ic.boxes, title: 'No guests yet'),
                for (final r in servers)
                  if (_remote == null || _remote == r.name)
                    if ([
                          for (final g in r.guests)
                            if ((!_on || g.running) &&
                                words.every(
                                  '${g.vmid} ${g.name} ${g.node} ${g.pool} ${r.name} ${g.tags.join(' ')}'
                                      .toLowerCase()
                                      .contains,
                                ))
                              g,
                        ]
                        case final shown when shown.isNotEmpty) ...[
                      if (many) PageHeader(r.name),
                      for (final g in shown)
                        Padding(
                          padding: const EdgeInsets.only(bottom: Space.x2),
                          child: _RemoteGuestTile(system: widget.system, guest: g),
                        ),
                    ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Datastores extends ConsumerWidget {
  const _Datastores({required this.system, required this.remotes});

  final String system;
  final List<Remote> remotes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final backup = remotes.where((r) => r.isBackup).toList();
    return RefreshIndicator(
      onRefresh: () => refreshRemotes(ref, system),
      child: ListView(
        padding: pagePadding,
        children: [
          if (backup.every((r) => r.datastores.isEmpty && r.error.isEmpty))
            const EmptyState(
              icon: Ic.database,
              title: 'No datastores',
              message: 'They show here once a Backup Server is added',
            ),
          for (final r in backup) ...[
            PageHeader(r.name),
            if (r.error.isNotEmpty) InlineNotice(r.error, tone: NoticeTone.danger),
            for (final d in r.datastores)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.x2),
                child: RemoteStoreTile(system: system, r: r, d: d),
              ),
          ],
        ],
      ),
    );
  }
}
