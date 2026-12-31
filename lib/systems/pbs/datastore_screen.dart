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
import '../proxmox/charts.dart';
import '../proxmox/tasks/task_screen.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/notes_screen.dart';
import '../ui/pages.dart';
import 'config_areas.dart';
import 'content.dart';
import 'job_areas.dart';
import 'models.dart';

StoreFigure storeFigure(Datastore d) => StoreFigure(
  name: d.name,
  percent: d.percent,
  ok: !d.away && d.error.isEmpty && d.maintenance != 'offline',
  shared: d.s3,
);

List<AreaStep> _steps(Datastore d) => [
  if (d.removable && d.away)
    const AreaStep('Mount', Ic.plug, 'POST', '/admin/datastore/{store}/mount', primary: true)
  else if (d.removable)
    AreaStep(
      'Unmount',
      Ic.unplug,
      'POST',
      '/admin/datastore/{store}/unmount',
      confirm: (_) => 'Waits until nothing reads or writes, then the drive can be taken out',
    ),
  if (d.maintenance.isEmpty)
    AreaStep(
      'Maintenance',
      Ic.wrench,
      'PUT',
      '/config/datastore/{name}',
      plan: FormPlan(
        note:
            'Read only: backups can be read and none added. Offline: nothing works, this app’s view of the backups '
            'included',
        groups: const [
          FormGroup('Maintenance', ['maintenance-mode']),
        ],
        rest: false,
        tweaks: {'maintenance-mode': (f) => f.copyWith(label: 'Kind', optional: false)},
      ),
      submit: 'Turn on',
    )
  else if (d.maintenance == 'read-only' || d.maintenance == 'offline')
    const AreaStep(
      'End the maintenance',
      Ic.circleCheck,
      'PUT',
      '/config/datastore/{name}',
      values: _endMaintenance,
      primary: true,
      done: 'Back in use',
    ),
  const AreaStep('Free space now', Ic.recycle, 'POST', '/admin/datastore/{store}/gc'),
  if (d.s3)
    AreaStep(
      'Refresh from S3',
      Ic.cloudDownload,
      'PUT',
      '/admin/datastore/{store}/s3-refresh',
      confirm: (_) => 'Reads the list of backups from the bucket again. The datastore can’t be used meanwhile',
    ),
];

Map<String, Object?> _endMaintenance(J _) => const {'delete': 'maintenance-mode'};

/// One datastore: how full it is, its backups, its jobs and its settings.
class DatastoreScreen extends ConsumerWidget {
  const DatastoreScreen({super.key, required this.system, required this.store, this.row});

  final String system;
  final String store;

  /// What the list knew of it.
  final Datastore? row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usage = watchGet(ref, system, '/status/datastore-usage');
    final d =
        [
          for (final j in jList(usage.value))
            if (j.str('store') == store) Datastore(j),
        ].firstOrNull ??
        row ??
        Datastore(J({'store': store}));
    final place = {'store': store, 'name': store};
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text(store),
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Overview'),
              Tab(text: 'Backups'),
              Tab(text: 'Jobs'),
              Tab(text: 'Manage'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _Overview(system: system, d: d, place: place),
            ContentView(system: system, store: store),
            ListView(
              padding: pagePadding,
              children: [
                EntryGroups(
                  system: system,
                  place: place,
                  groups: [
                    ('', [collection, pruneJobs, verifyJobs, syncJobs]),
                    (
                      'What ran',
                      [
                        PageEntry(
                          'Tasks',
                          Ic.listChecks,
                          (s, p) => TaskListScreen(system: s, path: '/nodes/localhost/tasks', query: {'store': store}),
                          reads: '/nodes/{node}/tasks',
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            ListView(
              padding: pagePadding,
              children: [
                EntryGroups(system: system, place: place, groups: [('', _manage(store))]),
                const SizedBox(height: Space.x5),
                _Remove(system: system, d: d, place: place),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

List<Entry> _manage(String store) => [
  PageEntry(
    'Notes',
    Ic.notebookPen,
    (s, p) => NotesScreen(system: s, path: '/config/datastore/${Uri.encodeComponent(store)}', field: 'comment'),
    reads: '/config/datastore/{name}',
  ),
  Area(
    'Options',
    Ic.settings2,
    '/config/datastore/{name}',
    single: true,
    subtitle: 'Verify new backups, notifications, tuning',
    edit: FormPlan(
      groups: const [
        FormGroup('Everyday', ['verify-new', 'gc-schedule', 'maintenance-mode']),
        FormGroup('Notifications', ['notification-mode', 'notify-user', 'notify']),
        FormGroup('Fine tuning', ['tuning', 'max-snapshot-time-skew', 'gc-on-unmount'], open: false),
        FormGroup('S3', ['notification-thresholds', 'counter-reset-schedule'], open: false),
      ],
      hidden: const {
        'comment', 'prune-schedule', 'keep-last', 'keep-hourly', 'keep-daily', 'keep-weekly', 'keep-monthly', //
        'keep-yearly',
      },
      tweaks: {
        'verify-new': (f) => f.copyWith(label: 'Verify new backups at once'),
        'notify': (f) => f.copyWith(help: 'Only counts with the old way of sending mail'),
      },
    ),
  ),
  aclArea(below: '/datastore/$store'),
  Area(
    'Running now',
    Ic.activity,
    '/admin/datastore/{store}/active-operations',
    single: true,
    subtitle: 'How many read from it and write to it',
    edits: false,
  ),
  PageEntry(
    'How to connect',
    Ic.plug,
    (s, p) => _Connect(system: s, store: store),
    subtitle: 'What a server or client needs to send backups',
  ),
  PageEntry(
    'All functions',
    Ic.braces,
    (s, p) => ApiBrowserScreen(system: s, place: p, below: '/admin/datastore/{store}'),
    subtitle: 'Every call the server has for it',
  ),
];

class _Overview extends ConsumerWidget {
  const _Overview({required this.system, required this.d, required this.place});

  final String system;
  final Datastore d;
  final Place place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    final steps = [
      for (final s in _steps(d))
        if (access.can(s.verb, s.path, place)) s,
    ];
    final path = '/admin/datastore/${Uri.encodeComponent(d.name)}/status';
    final counts = d.away ? const J({}) : J.of(watchGet(ref, system, path, const {'verbose': 1}).value).obj('counts');
    final (words, tone) = d.state;
    Future<void> refresh() => Future.wait([
      refreshGet(ref, system, '/status/datastore-usage'),
      refreshGet(ref, system, path, const {'verbose': 1}),
    ]);
    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        padding: pagePadding,
        children: [
          Center(child: DrawingView(StoresDrawing([storeFigure(d)]), maxWidth: 220)),
          const SizedBox(height: Space.x2),
          Center(
            child: StatusLabel('', text: words, tone: tone),
          ),
          if (d.maintenanceMessage.isNotEmpty) Center(child: Text(d.maintenanceMessage, style: context.text.bodySmall)),
          const SizedBox(height: Space.x4),
          if (d.broken > 0)
            InlineNotice(
              '${d.broken} pieces of data are damaged. Backups that use them can’t be restored whole. Verify the '
              'datastore to see which',
              tone: NoticeTone.danger,
              margin: const EdgeInsets.only(bottom: Space.x3),
            ),
          StepBar(system: system, steps: steps, place: place, item: d.j, name: d.name),
          const SizedBox(height: Space.x4),
          if (d.percent != null) ...[
            Panel(
              child: MetricBar(
                label: d.s3 ? 'Local cache' : 'Used',
                percent: d.percent!,
                detail: '${Fmt.bytes(d.used)} of ${Fmt.bytes(d.size)}',
                metric: Metric.disk,
              ),
            ),
            const SizedBox(height: Space.x3),
          ],
          FactsPanel([
            ('Full on', d.fullOn),
            ('Saved by sharing', d.gc.number('disk-bytes') > 0 ? '${d.dedup.toStringAsFixed(1)} times' : ''),
            for (final (k, label) in const [('vm', 'VMs'), ('ct', 'Containers'), ('host', 'Hosts')])
              (
                label,
                counts.obj(k).raw.isEmpty
                    ? ''
                    : '${counts.obj(k).integer('snapshots')} backups of ${counts.obj(k).integer('groups')}',
              ),
            ('Waiting to be freed', d.gc.number('pending-bytes') > 0 ? Fmt.bytes(d.gc.number('pending-bytes')) : ''),
            ('Last freed', d.gc.number('removed-bytes') > 0 ? Fmt.bytes(d.gc.number('removed-bytes')) : ''),
            ('Kept on', d.s3 ? 'S3, with a local cache' : (d.removable ? 'A removable drive' : '')),
          ]),
          if (!d.away) ...[
            const PageHeader('Over time'),
            RrdPanel(
              system: system,
              path: '/admin/datastore/${Uri.encodeComponent(d.name)}/rrd',
              charts: datastoreCharts,
            ),
          ],
        ],
      ),
    );
  }
}

class _Remove extends ConsumerWidget {
  const _Remove({required this.system, required this.d, required this.place});

  final String system;
  final Datastore d;
  final Place place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!watchAccess(ref, system).can('DELETE', '/config/datastore/{name}', place)) return const SizedBox.shrink();
    Future<void> remove({required bool data}) async {
      // A removal that finds a running backup leaves the datastore half
      // removed, so look first.
      final busy = J.of(
        await ref
            .read(systemClientProvider(system).future)
            .then((c) => c.get('/admin/datastore/${Uri.encodeComponent(d.name)}/active-operations'))
            .onError((_, _) => null),
      );
      if (!context.mounted) return;
      if (busy.integer('read') + busy.integer('write') > 0) {
        showMessage(context, 'Something reads or writes there now. Wait until it is done, then remove it');
        return;
      }
      final ok = await runCall(
        context,
        system: system,
        verb: 'DELETE',
        path: '/config/datastore/${Uri.encodeComponent(d.name)}',
        label: data ? 'Destroy ${d.name}' : 'Remove ${d.name}',
        values: {'destroy-data': data},
        confirm: data
            ? 'Every backup in ${d.name} is lost for good, with its jobs and permissions'
            : 'Its jobs and permissions are removed. The backups stay on the drive, and can be added again',
        destructive: true,
        typeToConfirm: d.name,
      );
      if (ok && context.mounted) Navigator.of(context).pop();
    }

    final danger = OutlinedButton.styleFrom(foregroundColor: context.palette.tones.danger);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton(
          style: danger,
          onPressed: () => remove(data: false),
          child: const Text('Remove, and keep the backups'),
        ),
        const SizedBox(height: Space.x2),
        OutlinedButton(
          style: danger,
          onPressed: () => remove(data: true),
          child: const Text('Destroy with every backup'),
        ),
      ],
    );
  }
}

class _Connect extends ConsumerWidget {
  const _Connect({required this.system, required this.store});

  final String system;
  final String store;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(systemProfileProvider(system))!;
    final status = J.of(watchGet(ref, system, '/nodes/localhost/status').value);
    final host = profile.address.host, port = profile.port;
    final repo = '$host${port == 8007 ? '' : ':$port'}:$store';
    return Scaffold(
      appBar: AppBar(title: const Text('How to connect')),
      body: ListView(
        padding: pagePadding,
        children: [
          Text(
            'In Proxmox VE, add a storage of the kind Proxmox Backup Server with these. The user needs the role '
            'DatastoreBackup on this datastore',
            style: context.text.bodySmall,
          ),
          const SizedBox(height: Space.x3),
          FactsPanel(
            [
              ('Server', host),
              ('Port', '$port'),
              ('Datastore', store),
              ('Fingerprint', status.obj('info').str('fingerprint')),
              ('Repository', repo),
              ('With a user', 'USER@pbs@$repo'),
            ],
            mono: const {'Server', 'Datastore', 'Fingerprint', 'Repository', 'With a user'},
          ),
        ],
      ),
    );
  }
}
