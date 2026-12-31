import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/machines.dart';
import '../../ui/icons.dart';
import '../../ui/terminal/live_terminal.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../console/screen_view.dart';
import '../forms/call_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/charts.dart';
import '../proxmox/proxmox_client.dart';
import '../proxmox/shared_areas.dart';
import '../proxmox/tasks/task_screen.dart';
import '../proxmox/termproxy.dart';
import '../proxmox/words.dart';
import '../pve/guest_areas.dart';
import '../pve/guest_screen.dart';
import '../pve/models.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/notes_screen.dart';
import '../ui/pages.dart';
import '../ui/session_access.dart';
import 'direct.dart';
import 'models.dart';
import 'remotes.dart';

void openRemoteGuest(BuildContext context, String system, Guest g) =>
    openPage<void>(context, RemoteGuestScreen(system: system, remote: g.remote!, vmid: g.vmid, first: g));

/// A guest on another server, with what Datacenter Manager can do with it.
class RemoteGuestScreen extends ConsumerWidget {
  const RemoteGuestScreen({
    super.key,
    required this.system,
    required this.remote,
    required this.vmid,
    required this.first,
  });

  final String system;
  final String remote;
  final int vmid;
  final Guest first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = watchRemotes(ref, system).value?.where((r) => r.name == remote).firstOrNull ?? Remote(remote);
    final g = server.guests.where((g) => g.vmid == vmid).firstOrNull ?? first;
    final access = watchAccess(ref, system);
    final can = access.can('POST', '${g.base}/${g.isVm ? 'vncproxy' : 'termproxy'}', g.place);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(g.name),
          actions: [
            if (g.running && can)
              IconButton(
                tooltip: g.isVm ? 'Screen' : 'Terminal',
                icon: Icon(g.isVm ? Ic.monitor : Ic.squareTerminal, size: 20),
                onPressed: () => openPage<void>(
                  context,
                  g.isVm
                      ? RemoteGuestDisplay(system: system, guest: g)
                      : remoteTerminal(system, g.name, 'Container ${g.vmid} on $remote', g.path),
                ),
              ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Overview'),
              Tab(text: 'Snapshots'),
              Tab(text: 'Manage'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _Overview(system: system, guest: g, server: server),
            SnapshotsView(system: system, guest: g),
            ListView(
              padding: pagePadding,
              children: [
                DirectPanel(
                  remote: server,
                  missing: 'Hardware, disks, clones and backups',
                  open: (s) => GuestScreen(system: s, vmid: g.vmid, first: Guest(J({...g.j.raw, 'type': g.kind}))),
                ),
                EntryGroups(system: system, groups: _groups(g), place: g.place),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<(String, List<Entry>)> _groups(Guest g) => [
    (
      'Guest',
      [
        PageEntry(
          'CPU, memory and options',
          Ic.settings2,
          (s, p) => RemoteGuestConfig(system: s, guest: g),
          when: (a, p) => a.can('PUT', '${g.base}/config', p),
        ),
        PageEntry(
          'Notes',
          Ic.notebookPen,
          (s, p) => NotesScreen(system: s, path: '${g.path}/config', query: const {'state': 'active'}),
          reads: '${g.base}/config',
        ),
        PageEntry(
          'Move to another node',
          Ic.arrowRightLeft,
          (s, p) => _move(s, g),
          when: (a, p) => a.can('POST', '${g.base}/migrate', p),
        ),
        PageEntry(
          'Move to another server',
          Ic.send,
          (s, p) => _moveFar(s, g),
          when: (a, p) => a.can('POST', '${g.base}/remote-migrate', p),
          subtitle: 'Into another cluster, disks included',
        ),
        if (g.isVm)
          PageEntry(
            'Terminal on the serial port',
            Ic.squareTerminal,
            (s, p) => remoteTerminal(s, g.name, 'Serial port', g.path, fits: false),
            when: (a, p) => g.running && a.can('POST', '${g.base}/termproxy', p),
          ),
      ],
    ),
    (
      'Firewall',
      [
        Area('Settings', Ic.shieldCheck, '${g.base}/firewall/options', single: true, subtitle: 'On or off, defaults'),
        remoteRules('${g.base}/firewall/rules'),
      ],
    ),
    (
      'History',
      [
        PageEntry(
          'Tasks',
          Ic.listChecks,
          (s, p) => TaskListScreen(system: s, path: '/remotes/tasks/list', query: {'remote': g.remote, 'vmid': g.vmid}),
        ),
      ],
    ),
  ];

  Widget _move(String system, Guest g) => CallFormScreen(
    system: system,
    verb: 'POST',
    path: '${g.base}/migrate',
    place: g.place,
    title: 'Move ${g.name}',
    submit: 'Move',
    fixed: {if (g.running) g.isVm ? 'online' : 'restart': 1},
    confirm: (_) => g.running && !g.isVm
        ? 'The container is stopped, moved and started again'
        : g.running
        ? 'It keeps running while it moves'
        : 'Its settings and disks move to the other node',
    plan: FormPlan(
      groups: [
        FormGroup('Move', ['target', if (g.isVm) 'with-local-disks', 'target-storage', 'bwlimit']),
      ],
      hidden: const {'node', 'online', 'restart'},
      tweaks: {
        'target': (f) => f.copyWith(label: 'Node'),
        'with-local-disks': (f) => f.copyWith(label: 'Take disks along that only this node has'),
        'target-storage': (f) => f.copyWith(label: 'Storage there', help: 'Empty for the same as now'),
      },
      pickers: {
        'target': (s) async => [
          for (final n in jList(await s.client.get('/pve/remotes/${Uri.encodeComponent(g.remote!)}/nodes')))
            if (n.str('node') != g.node) Choice(n.str('node'), detail: n.str('status')),
        ],
        'target-storage': (s) => _storages(s, g.remote!, s['target'] ?? g.node),
      },
    ),
  );

  Widget _moveFar(String system, Guest g) => CallFormScreen(
    system: system,
    verb: 'POST',
    path: '${g.base}/remote-migrate',
    place: g.place,
    title: 'Move ${g.name} to another server',
    submit: 'Move',
    fixed: {if (g.running) g.isVm ? 'online' : 'restart': 1},
    preset: const {
      'target-storage': ['1'],
      'target-bridge': ['1'],
      'delete': false,
    },
    confirm: (v) => [
      if (g.running) g.isVm ? 'It keeps running while it moves.' : 'The container is stopped for the move.',
      if (v['delete'] == true || v['delete'] == 1)
        '${g.name} and its disks are deleted from ${g.remote} once they have arrived.'
      else
        'The original stays here, turned off.',
      '${g.remote} is given the access that Datacenter Manager has to the other server.',
    ].join(' '),
    plan: FormPlan(
      groups: const [
        FormGroup('Where to', ['target', 'target-vmid', 'target-storage', 'target-bridge']),
        FormGroup('How', ['delete', 'target-endpoint', 'bwlimit', 'timeout']),
      ],
      hidden: const {'node', 'online', 'restart'},
      tweaks: {
        'target': (f) => f.copyWith(label: 'Server'),
        'target-vmid': (f) => f.copyWith(label: 'Number there', help: 'Empty for the same number'),
        'target-storage': (f) => f.copyWith(
          label: 'Storage there',
          help: '1 for the same names, one name for everything, or old:new for each',
        ),
        'target-bridge': (f) =>
            f.copyWith(label: 'Network there', help: '1 for the same names, one name, or old:new for each'),
        'delete': (f) => f.copyWith(label: 'Delete it here afterwards'),
        'target-endpoint': (f) => f.copyWith(label: 'Through which node', help: 'Empty to let the manager pick'),
      },
      pickers: {
        'target': (s) async => [
          for (final r in jList(await s.client.get('/remotes/remote')))
            if (r.str('type') == 'pve' && r.str('id') != g.remote) Choice(r.str('id')),
        ],
        'target-endpoint': (s) async => [
          for (final r in jList(await s.client.get('/remotes/remote')))
            if (r.str('id') == s['target'])
              for (final n in r.strs('nodes')) Choice(n.split(',').first),
        ],
        'target-storage': (s) async => [
          const Choice('1', label: 'Same names as here'),
          if (s['target'] != null) ...await _storages(s, s['target']!, await _node(s, s['target']!)),
        ],
        'target-bridge': (s) async => [
          const Choice('1', label: 'Same names as here'),
          if (s['target'] != null)
            for (final n in jList(
              await s.client.get(
                '/pve/remotes/${Uri.encodeComponent(s['target']!)}/nodes/${await _node(s, s['target']!)}/network',
                query: const {'interface-type': 'any_bridge'},
              ),
            ))
              Choice(n.str('iface'), detail: n.str('comments').trim()),
        ],
      },
    ),
  );

  static Future<String> _node(PickScope s, String remote) async =>
      jList(await s.client.get('/pve/remotes/${Uri.encodeComponent(remote)}/nodes')).firstOrNull?.str('node') ?? '';

  static Future<List<Choice>> _storages(PickScope s, String remote, String node) async => [
    for (final j in jList(
      await s.client.get('/pve/remotes/${Uri.encodeComponent(remote)}/nodes/${Uri.encodeComponent(node)}/storage'),
    ))
      if (j.str('content').contains('images') || j.str('content').contains('rootdir'))
        Choice(j.str('storage'), detail: dots([j.str('type'), '${Fmt.bytes(j.number('avail'))} free'])),
  ];
}

/// The rules of a firewall on another server, which Datacenter Manager only
/// shows.
Area remoteRules(String path) {
  final rules = firewallRules(path);
  return Area(
    rules.title,
    rules.icon,
    path,
    idKey: 'pos',
    subtitle: 'Only to look at from here',
    name: rules.name,
    line: rules.line,
    state: rules.state,
    empty: 'No rules',
    reads: false,
    edits: false,
    deletes: false,
  );
}

/// A terminal of another server, for which the person signs in: Datacenter
/// Manager opens none for a token.
Widget remoteTerminal(String system, String title, String subtitle, String path, {bool fits = true}) => Builder(
  builder: (context) => LiveTerminalScreen(
    title: title,
    subtitle: subtitle,
    fits: fits,
    connect: () => _asPerson(context, system, (c) => TermproxyPipe.open(c, path, remote: true)),
    quiet: 'Press Enter. If nothing comes, there is no login on this console',
  ),
);

Future<T> _asPerson<T>(BuildContext context, String system, Future<T> Function(ProxmoxClient client) run) async {
  final client =
      await ProviderScope.containerOf(context, listen: false).read(systemClientProvider(system).future)
          as ProxmoxClient;
  if (!client.credentials.hasToken) return run(client);
  if (!context.mounted) throw const ClientException('Closed');
  final got = await withSession<T>(
    context,
    system,
    why: 'Datacenter Manager opens a console for a person who signed in, not for the token the app uses',
    run: (c) => run(c as ProxmoxClient),
  );
  if (got == null) throw const ClientException('Nobody signed in');
  return got;
}

/// The screen of a VM on another server.
class RemoteGuestDisplay extends ConsumerWidget {
  const RemoteGuestDisplay({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) => MachineScreenPage(
    title: guest.name,
    connect: (onDone) => _asPerson(context, system, (c) => openVnc(c, guest.path, onDone)),
    menu: [
      (
        Ic.squareTerminal,
        'Open the terminal',
        (context) =>
            openPage<void>(context, remoteTerminal(system, guest.name, 'Serial port', guest.path, fits: false)),
      ),
    ],
  );
}

/// What can be changed about a guest through Datacenter Manager.
class RemoteGuestConfig extends ConsumerWidget {
  const RemoteGuestConfig({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = guest;
    const query = {'state': 'pending'};
    final value = watchGet(ref, system, '${g.path}/config', query);
    if (!value.hasValue) {
      return Scaffold(
        appBar: AppBar(title: Text(g.name)),
        body: SystemBody(
          system: system,
          value: value,
          onRetry: () => refreshGet(ref, system, '${g.path}/config', query),
          builder: (_, _) => const SizedBox.shrink(),
        ),
      );
    }
    final waiting = [
      for (final p in jList(watchGet(ref, system, '${g.path}/pending').value))
        if (p.has('pending') || p.has('delete')) p.str('key'),
    ];
    return CallFormScreen(
      system: system,
      verb: 'PUT',
      path: '${g.base}/config',
      place: g.place,
      title: g.name,
      actions: [
        if (waiting.isNotEmpty)
          IconButton(
            tooltip: 'Drop what waits',
            icon: const Icon(Ic.undo2, size: 20),
            onPressed: () async {
              final ok = await runCall(
                context,
                system: system,
                verb: 'PUT',
                path: '${g.path}/config',
                values: {'revert': waiting, 'digest': J.of(value.value).strOrNull('digest')},
                label: 'Drop the changes that wait',
                confirm: '${waiting.join(', ')}: the settings stay as they are now',
                confirmLabel: 'Drop them',
                done: 'The changes are dropped',
              );
              if (ok && context.mounted) Navigator.of(context).pop();
            },
          ),
      ],
      initial: J.of(value.value).raw,
      fixed: {'digest': J.of(value.value).strOrNull('digest')},
      done: 'Saved',
      plan: FormPlan(
        rest: false,
        note: waiting.isEmpty ? null : 'Waits for a restart: ${waiting.join(', ')}',
        groups: g.isVm
            ? const [
                FormGroup('CPU and memory', [
                  'sockets', 'cores', 'cpu', 'vcpus', 'cpulimit', 'cpuunits', 'numa', 'memory', 'balloon', 'shares', //
                  'allow-ksm',
                ]),
                FormGroup('Options', [
                  'name', 'onboot', 'startup', 'ostype', 'agent', 'protection', 'localtime', 'startdate', 'keyboard', //
                  'reboot', 'autostart', 'tdf', 'migrate_downtime', 'migrate_speed',
                ]),
              ]
            : const [
                FormGroup('CPU and memory', ['cores', 'cpulimit', 'cpuunits', 'memory', 'swap']),
                FormGroup('Options', [
                  'hostname', 'onboot', 'startup', 'console', 'tty', 'cmode', 'protection', 'timezone', 'debug', //
                ]),
              ],
      ),
    );
  }
}

/// The power buttons of a guest on another server.
List<AreaStep> remotePower(Guest g) {
  final base = g.base;
  const lost = 'What isn’t saved inside is lost, like when the plug is pulled';
  if (g.template) return const [];
  if (const {'paused', 'suspended', 'prelaunch'}.contains(g.j.str('qmpstatus', g.status))) {
    return [AreaStep('Resume', Ic.play, 'POST', '$base/resume', primary: true)];
  }
  if (!g.running) return [AreaStep('Start', Ic.play, 'POST', '$base/start', primary: true)];
  return [
    AreaStep('Shut down', Ic.powerOff, 'POST', '$base/shutdown', confirm: (_) => '${g.name} is asked to shut down'),
    AreaStep(
      'Reboot',
      Ic.rotateCw,
      'POST',
      '$base/reboot',
      confirm: (_) => '${g.name} is asked to restart, and takes on changes that wait for it',
    ),
    AreaStep('Stop', Ic.square, 'POST', '$base/stop', confirm: (_) => lost, destructive: true),
    if (g.isVm) ...[
      AreaStep('Reset', Ic.zap, 'POST', '$base/reset', confirm: (_) => lost, destructive: true),
      AreaStep(
        'Pause',
        Ic.pause,
        'POST',
        '$base/suspend',
        confirm: (_) => '${g.name} stands still until you resume it',
      ),
      AreaStep(
        'Hibernate',
        Ic.moon,
        'POST',
        '$base/suspend',
        values: (_) => const {'todisk': true},
        confirm: (_) => 'Its memory is written to storage and it turns off. Starting it goes on where it was',
      ),
    ],
  ];
}

class _Overview extends ConsumerWidget {
  const _Overview({required this.system, required this.guest, required this.server});

  final String system;
  final Guest guest;
  final Remote server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = guest, access = watchAccess(ref, system);
    final got = watchGet(ref, system, '${g.path}/status');
    const query = {'state': 'active'};
    final config = J.of(watchGet(ref, system, '${g.path}/config', query).value);
    final s = got.hasValue ? J({...g.j.raw, ...J.of(got.value).raw}) : g.j;
    final live = RemoteGuest(J({...s.raw, 'type': g.kind, 'tags': config['tags'] ?? s['tags']}), g.remote!);
    final disks = [
      for (final k in config.raw.keys)
        if (RegExp(r'^((scsi|virtio|sata|ide|mp)\d+|rootfs)$').hasMatch(k) && !'${config[k]}'.contains('media=cdrom'))
          k,
    ]..sort();
    return SystemBody(
      system: system,
      value: got,
      onRetry: () => refreshGet(ref, system, '${g.path}/status'),
      builder: (context, _) => RefreshIndicator(
        onRefresh: () => refreshGet(ref, system, '${g.path}/status'),
        child: ListView(
          padding: pagePadding,
          children: [
            Center(
              child: DrawingView(
                MachineDrawing(
                  MachineFigures(
                    name: g.name,
                    look: live.look,
                    container: !g.isVm,
                    cores: config.integer('cores', s.integer('cpus', 1)) * config.integer('sockets', 1),
                    cpu: live.cpu,
                    memory: live.memory,
                    disks: [for (final d in disks) (d, null)],
                    nets: config.raw.keys.where((k) => RegExp(r'^net\d+$').hasMatch(k)).length,
                    traffic: live.running,
                    busyDisks: false,
                  ),
                ),
              ),
            ),
            const SizedBox(height: Space.x2),
            Center(
              child: StatusLabel('', text: live.words, tone: live.tone),
            ),
            const SizedBox(height: Space.x4),
            StepBar(
              system: system,
              steps: [
                for (final p in remotePower(live))
                  if (access.can(p.verb, p.path, g.place)) p,
              ],
              place: g.place,
              item: live.j,
              name: g.name,
            ),
            const SizedBox(height: Space.x4),
            if (live.running)
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    MetricBar(
                      label: 'CPU',
                      percent: live.cpu,
                      detail: 'of ${many(s.number('cpus', s.number('maxcpu')).round(), 'CPU')}',
                      metric: Metric.cpu,
                    ),
                    const SizedBox(height: Space.x3),
                    MetricBar(
                      label: 'Memory',
                      percent: live.memory,
                      detail: '${Fmt.bytes(s.number('mem'))} of ${Fmt.bytes(s.number('maxmem'))}',
                      metric: Metric.memory,
                    ),
                  ],
                ),
              ),
            const SizedBox(height: Space.x3),
            FactsPanel([
              ('Number', '${g.vmid}'),
              ('Server', g.remote ?? ''),
              ('Node', live.node),
              ('Up for', live.running ? Fmt.duration(Duration(seconds: s.integer('uptime'))) : ''),
              ('Disks', disks.join(', ')),
              ('Pool', g.pool),
              ('Tags', live.tags.join(', ')),
              ('Kept up by the cluster', s.obj('ha').integer('managed') == 1 ? s.obj('ha').str('state', 'Yes') : ''),
            ]),
            if (config.str('description').trim().isNotEmpty) ...[
              const PageHeader('Notes'),
              Panel(child: SelectableText(config.str('description').trim())),
            ],
            if (!g.template) ...[
              const PageHeader('Over time'),
              RrdPanel(system: system, path: '${g.path}/rrddata', charts: guestCharts),
            ],
            const SizedBox(height: Space.x4),
            DirectPanel(
              remote: server,
              missing: 'Hardware, disks, clones and backups',
              open: (s) => GuestScreen(system: s, vmid: g.vmid, first: Guest(J({...g.j.raw, 'type': g.kind}))),
            ),
          ],
        ),
      ),
    );
  }
}
