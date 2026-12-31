import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/stores.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/api_browser.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../forms/form_model.dart';
import '../proxmox/consoles.dart';
import '../proxmox/drives.dart';
import '../proxmox/host_areas.dart';
import '../proxmox/host_overview.dart';
import '../proxmox/proxmox_client.dart';
import '../proxmox/tasks/past.dart';
import '../proxmox/tasks/task_screen.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/notes_screen.dart';
import '../ui/pages.dart';
import 'config_areas.dart';
import 'datastore_screen.dart';
import 'job_areas.dart';
import 'models.dart';
import 'tape_areas.dart';

const _host = {'node': 'localhost'};

/// Backup Server as a whole: its datastores, its jobs, the machine and every
/// setting.
class PbsHome extends ConsumerWidget {
  const PbsHome({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(systemProfileProvider(system))?.name ?? 'Backup Server';
    final value = watchGet(ref, system, '/status/datastore-usage');
    final stores = [for (final j in jList(value.value)) Datastore(j)]..sort((a, b) => a.name.compareTo(b.name));
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: Text(name),
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Overview'),
              Tab(text: 'Datastores'),
              Tab(text: 'Jobs'),
              Tab(text: 'Server'),
              Tab(text: 'Settings'),
            ],
          ),
        ),
        body: SystemBody(
          system: system,
          value: value,
          onRetry: () => refreshGet(ref, system, '/status/datastore-usage'),
          builder: (context, _) => TabBarView(
            children: [
              _Overview(system: system, stores: stores),
              _Stores(system: system, stores: stores),
              ListView(
                padding: pagePadding,
                children: [
                  EntryGroups(
                    system: system,
                    groups: [
                      ('Jobs of every datastore', [collection, pruneJobs, verifyJobs, syncJobs]),
                      ('Tape', tapeEntries),
                    ],
                  ),
                ],
              ),
              _Server(system: system, name: name),
              ListView(
                padding: pagePadding,
                children: [EntryGroups(system: system, groups: configGroups)],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What a kind of task counts as in the summary.
String? _kind(String type) {
  if (type == 'backup') return 'Backups';
  if (type.startsWith('tape')) return 'Tape';
  if (type.startsWith('prune')) return 'Pruning';
  if (type.startsWith('garbage')) return 'Freeing space';
  if (type.startsWith('sync')) return 'Copying';
  if (type.startsWith('verif')) return 'Verifying';
  return null;
}

class _Overview extends ConsumerStatefulWidget {
  const _Overview({required this.system, required this.stores});

  final String system;
  final List<Datastore> stores;

  @override
  ConsumerState<_Overview> createState() => _OverviewState();
}

class _OverviewState extends ConsumerState<_Overview> {
  int _days = 7;

  static int _length(PxTask t) => (t.end ?? t.start) - t.start;

  @override
  Widget build(BuildContext context) {
    final system = widget.system, stores = widget.stores;
    // By the day, so the same list is asked for while the screen is open.
    final now = DateTime.now();
    final since = DateTime(now.year, now.month, now.day - _days).millisecondsSinceEpoch ~/ 1000;
    final query = {'limit': 0, 'since': since};
    final got = watchGet(ref, system, '/nodes/localhost/tasks', query);
    final tasks = [for (final j in jList(got.value)) PxTask(j)];
    final running = tasks.where((t) => t.running).toList();
    final worked = Worked(tasks);
    bool settled(PxTask t) => settledBy(t, worked: worked) != null;
    final summary = <String, ({int fine, int warned, int failed, int settled})>{};
    for (final t in tasks) {
      final k = _kind(t.type);
      if (k == null || t.running) continue;
      final n = summary[k] ?? (fine: 0, warned: 0, failed: 0, settled: 0);
      final past = settled(t);
      summary[k] = (
        fine: n.fine + (t.tone == Tone.success ? 1 : 0),
        warned: n.warned + (t.tone == Tone.warning ? 1 : 0),
        failed: n.failed + (t.tone == Tone.danger && !past ? 1 : 0),
        settled: n.settled + (past ? 1 : 0),
      );
    }
    // What still matters comes first.
    final bad = tasks.where((t) => t.tone == Tone.danger);
    final failed = [...bad.where((t) => !settled(t)), ...bad.where(settled)].take(5).toList();
    final longest = tasks.where((t) => !t.running && _length(t) >= 60000).toList()
      ..sort((a, b) => _length(b).compareTo(_length(a)));
    final broken = stores.where((d) => d.broken > 0 || (d.error.isNotEmpty && !d.away)).toList();
    return RefreshIndicator(
      onRefresh: () => Future.wait([
        refreshGet(ref, system, '/status/datastore-usage'),
        refreshGet(ref, system, '/nodes/localhost/tasks', query),
      ]),
      child: ListView(
        padding: pagePadding,
        children: [
          if (stores.isNotEmpty)
            Center(
              child: DrawingView(
                StoresDrawing([for (final d in stores) storeFigure(d)]),
                maxWidth: stores.length == 1 ? 220 : 340,
                onPick: (i) => _open(context, system, stores[i]),
              ),
            ),
          const SizedBox(height: Space.x3),
          for (final d in broken)
            InlineNotice(
              d.broken > 0 ? '${d.name} has ${d.broken} damaged pieces of data' : '${d.name}: ${d.error}',
              tone: NoticeTone.danger,
              margin: const EdgeInsets.only(bottom: Space.x2),
              action: TextButton(onPressed: () => _open(context, system, d), child: const Text('Show')),
            ),
          for (final d in stores)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.x2),
              child: _StoreTile(system: system, d: d),
            ),
          PageHeader(
            _days == 1 ? 'Since yesterday' : 'The last $_days days',
            trailing: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 1, label: Text('1')),
                ButtonSegment(value: 7, label: Text('7')),
                ButtonSegment(value: 30, label: Text('30')),
              ],
              selected: {_days},
              onSelectionChanged: (s) => setState(() => _days = s.first),
            ),
          ),
          if (summary.isNotEmpty) ...[
            Panel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final (i, e) in summary.entries.indexed) ...[
                    if (i > 0) const Divider(indent: Space.x4),
                    KeyValueRow(
                      e.key,
                      '',
                      valueWidget: Wrap(
                        spacing: Space.x3,
                        children: [
                          StatusLabel('', dense: true, text: '${e.value.fine} fine', tone: Tone.success),
                          if (e.value.warned > 0)
                            StatusLabel('', dense: true, text: '${e.value.warned} with warnings', tone: Tone.warning),
                          if (e.value.failed > 0)
                            StatusLabel('', dense: true, text: '${e.value.failed} failed', tone: Tone.danger),
                          if (e.value.settled > 0)
                            StatusLabel(
                              '',
                              dense: true,
                              text: '${e.value.settled} failed, worked later',
                              tone: Tone.idle,
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (running.isNotEmpty) ...[
            const PageHeader('Running now'),
            for (final t in running) TaskTile(system: system, task: t, worked: worked),
          ],
          if (failed.isNotEmpty) ...[
            const PageHeader('Failed lately'),
            for (final t in failed) TaskTile(system: system, task: t, worked: worked),
          ],
          if (longest.isNotEmpty) ...[
            const PageHeader('Took longest'),
            LinkPanel([
              for (final t in longest.take(5))
                LinkRow(
                  Ic.clock,
                  t.title,
                  () => openPage<void>(context, TaskScreen(system: system, upid: t.upid)),
                  subtitle: Fmt.ago(t.start),
                  trailing: Fmt.duration(Duration(milliseconds: _length(t))),
                ),
            ]),
          ],
          PageHeader(
            'Latest tasks',
            trailing: TextButton(
              onPressed: () => openPage<void>(context, TaskListScreen(system: system, path: '/nodes/localhost/tasks')),
              child: const Text('All'),
            ),
          ),
          for (final t in tasks.where((t) => !t.running).take(5)) TaskTile(system: system, task: t, worked: worked),
          if (got.hasValue && tasks.isEmpty) Text('None in this time', style: context.text.bodySmall),
        ],
      ),
    );
  }
}

void _open(BuildContext context, String system, Datastore d) =>
    openPage<void>(context, DatastoreScreen(system: system, store: d.name, row: d));

class _StoreTile extends StatelessWidget {
  const _StoreTile({required this.system, required this.d});

  final String system;
  final Datastore d;

  @override
  Widget build(BuildContext context) {
    final (words, tone) = d.state;
    return Panel(
      onTap: () => _open(context, system, d),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(d.name, style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600)),
              ),
              Flexible(
                child: StatusLabel('', dense: true, text: words, tone: tone),
              ),
            ],
          ),
          if (d.percent != null) ...[
            const SizedBox(height: Space.x2),
            MetricBar(
              label: 'Used',
              percent: d.percent!,
              detail: '${Fmt.bytes(d.used)} of ${Fmt.bytes(d.size)}',
              metric: Metric.disk,
            ),
            const SizedBox(height: Space.x2),
            Text(
              dots([
                if (d.gc.number('disk-bytes') > 0) 'each piece used ${d.dedup.toStringAsFixed(1)} times',
                if (d.fullOn.isNotEmpty && !d.fullOn.startsWith('Never')) 'full on ${d.fullOn}',
                if (d.s3) 'S3',
              ]),
              style: context.text.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

final _storePlan = FormPlan(
  note: 'The server makes a folder for every group of chunks, which can take some minutes',
  groups: const [
    FormGroup('Datastore', ['name', 'path', 'comment']),
    FormGroup('Clean up by itself', [
      'gc-schedule', 'prune-schedule', 'keep-last', 'keep-hourly', 'keep-daily', 'keep-weekly', 'keep-monthly', //
      'keep-yearly',
    ]),
    FormGroup('Another place than a folder', ['backing-device', 'backend'], open: false),
    FormGroup('Take over an existing one', ['reuse-datastore', 'overwrite-in-use'], open: false),
  ],
  tweaks: {
    'path': (f) => f.copyWith(label: 'Folder on the server', help: 'Like /mnt/datastore/main'),
    'backing-device': (f) => f.copyWith(
      label: 'Removable drive',
      help: 'The UUID of its partition. The folder is then a path on that drive',
    ),
    'backend': (f) => f.copyWith(
      label: 'S3 bucket',
      help: 'Like type=s3,client=ENDPOINT,bucket=NAME. The folder then holds a local cache',
    ),
    'reuse-datastore': (f) => f.copyWith(label: 'The folder already holds a datastore'),
    'overwrite-in-use': (f) => f.copyWith(label: 'Even if another server used it'),
  },
  pickers: {
    'path': (_) async => const [],
    'backing-device': (s) async => [
      for (final d in jList(await s.client.get('/nodes/localhost/disks/list', query: {'include-partitions': 1})))
        for (final p in d.objs('partitions'))
          if (p.str('uuid').isNotEmpty)
            Choice(
              p.str('uuid'),
              label: p.str('name'),
              detail: dots([Fmt.bytes(p.number('size')), p.str('filesystem')]),
            ),
    ],
  },
);

final storeArea = Area(
  'Datastores',
  Ic.database,
  '/config/datastore',
  item: '/config/datastore/{name}',
  create: _storePlan,
  preset: const {'gc-schedule': 'daily'},
  createLabel: 'Add datastore',
);

class _Stores extends ConsumerWidget {
  const _Stores({required this.system, required this.stores});

  final String system;
  final List<Datastore> stores;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    floatingActionButton: AreaCreateButton(system: system, area: storeArea, place: const {}),
    body: RefreshIndicator(
      onRefresh: () => refreshGet(ref, system, '/status/datastore-usage'),
      child: ListView(
        padding: pagePadding,
        children: [
          if (stores.isEmpty)
            const EmptyState(
              icon: Ic.database,
              title: 'No datastores yet',
              message: 'A datastore is a folder, a drive or a bucket that backups go to',
            ),
          for (final d in stores)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.x2),
              child: _StoreTile(system: system, d: d),
            ),
        ],
      ),
    ),
  );
}

class _Server extends ConsumerWidget {
  const _Server({required this.system, required this.name});

  final String system;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    return ListView(
      padding: pagePadding,
      children: [
        LinkPanel([
          LinkRow(
            Ic.gauge,
            'How it is doing',
            () => openPage<void>(
              context,
              Scaffold(
                appBar: AppBar(title: Text(name)),
                body: HostOverview(
                  system: system,
                  product: ProxmoxProduct.pbs,
                  node: 'localhost',
                  title: name,
                  power: [
                    for (final s in hostPower)
                      if (access.can(s.verb, s.path, _host)) s,
                  ],
                  charts: '/nodes/localhost/rrd',
                ),
              ),
            ),
            subtitle: 'CPU, memory, load, and turning it off',
          ),
          if (access.can('POST', '/nodes/{node}/termproxy', _host))
            LinkRow(
              Ic.squareTerminal,
              'Shell',
              () => openPage<void>(context, NodeShell(system: system, title: name, base: '/nodes/localhost')),
            ),
        ]),
        EntryGroups(system: system, place: _host, groups: hostSettings(ProxmoxProduct.pbs)),
      ],
    );
  }
}

/// Turning a machine without guests off and on.
final hostPower = <AreaStep>[
  AreaStep(
    'Reboot',
    Ic.rotateCw,
    'POST',
    '/nodes/{node}/status',
    values: (_) => const {'command': 'reboot'},
    confirm: (_) => 'What runs now, like a backup, is cut off. The server starts again by itself',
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
        'What runs now, like a backup, is cut off. The app can’t turn the server on again, so somebody has to be there',
    destructive: true,
    typed: true,
  ),
];

List<(String, List<Entry>)> hostSettings(ProxmoxProduct product) => [
  (
    'This server',
    [
      PageEntry(
        'Notes',
        Ic.notebookPen,
        (s, p) => NotesScreen(system: s, path: '/nodes/localhost/config'),
        reads: '/nodes/{node}/config',
      ),
      PageEntry(
        'Drives',
        Ic.hardDrive,
        (s, p) => DrivesScreen(system: s, node: 'localhost', product: product),
        reads: '/nodes/{node}/disks/list',
        subtitle: 'Health, wear, ZFS and directories',
      ),
    ],
  ),
  ...hostGroups(product),
  ('Everything else', [PageEntry('All functions', Ic.braces, (s, p) => ApiBrowserScreen(system: s))]),
];
