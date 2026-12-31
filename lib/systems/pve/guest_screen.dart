import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/drawings/containers.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/machines.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../forms/call_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/charts.dart';
import '../proxmox/consoles.dart';
import '../proxmox/pickers.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';
import 'backups.dart';
import 'guest_areas.dart';
import 'guest_config.dart';
import 'models.dart';

/// One virtual machine or container: what it does now, its parts, and
/// everything that can be done with it.
class GuestScreen extends ConsumerWidget {
  const GuestScreen({super.key, required this.system, required this.vmid, required this.first});

  final String system;
  final int vmid;

  /// The guest as the list had it, until the page read it itself.
  final Guest first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = watchGet(ref, system, '/cluster/resources');
    final all = ClusterResources(list.value);
    // It can have moved to another node meanwhile.
    final g = all.guests.where((g) => g.vmid == vmid).firstOrNull ?? first;
    final gone = list.hasValue && !all.guests.any((g) => g.vmid == vmid);
    final access = watchAccess(ref, system);
    final place = {'node': g.node, 'vmid': '$vmid', 'kind': g.kind};
    final tabs = <(String, Widget)>[
      ('Overview', _Overview(system: system, guest: g)),
      (g.isVm ? 'Hardware' : 'Resources', GuestConfig(system: system, guest: g, parts: const [ConfigPart.hardware])),
      if (g.isVm)
        ('Cloud-init', GuestConfig(system: system, guest: g, parts: const [ConfigPart.cloudInit]))
      else
        ('Network', GuestConfig(system: system, guest: g, parts: const [ConfigPart.network])),
      ('Options', GuestConfig(system: system, guest: g, parts: const [ConfigPart.options])),
      ('Snapshots', SnapshotsView(system: system, guest: g)),
      ('Backups', GuestBackups(system: system, guest: g)),
      (
        'More',
        ListView(
          padding: pagePadding,
          children: [EntryGroups(system: system, groups: guestGroups(g), place: place)],
        ),
      ),
    ];
    final can = access.can('POST', '/nodes/{node}/${g.kind}/{vmid}/termproxy', place);
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(g.name),
          actions: [
            if (!gone && g.running && can)
              IconButton(
                tooltip: g.isVm ? 'Screen' : 'Terminal',
                icon: Icon(g.isVm ? Ic.monitor : Ic.squareTerminal, size: 20),
                onPressed: () => openPage<void>(context, guestConsole(system, g)),
              ),
            if (!gone)
              PopupMenuButton<int>(
                tooltip: 'More',
                icon: const Icon(Ic.ellipsisVertical, size: 20),
                itemBuilder: (_) => [
                  for (final (i, s) in _menu(g).indexed)
                    if (s.page != null || access.can(s.verb, s.path, place))
                      if (s.when?.call(g.j) ?? true)
                        PopupMenuItem(
                          value: i,
                          child: Row(
                            children: [
                              Icon(s.icon, size: 18, color: s.destructive ? context.palette.tones.danger : null),
                              const SizedBox(width: Space.x3),
                              Text(
                                s.label,
                                style: s.destructive ? TextStyle(color: context.palette.tones.danger) : null,
                              ),
                            ],
                          ),
                        ),
                ],
                onSelected: (i) =>
                    runStep(context, system: system, step: _menu(g)[i], place: place, item: g.j, name: g.name),
              ),
          ],
          bottom: gone
              ? null
              : TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [for (final (t, _) in tabs) Tab(text: t)],
                ),
        ),
        body: gone
            ? const EmptyState(icon: Ic.ghost, title: 'This guest is gone')
            : TabBarView(children: [for (final (_, w) in tabs) w]),
      ),
    );
  }

  List<AreaStep> _menu(Guest g) {
    final base = '/nodes/{node}/${g.kind}/{vmid}';
    return [
      AreaStep.open('Terminal', Ic.squareTerminal, (s, p, _) => guestTerminal(s, g), when: (_) => g.running && g.isVm),
      AreaStep.open('Clone', Ic.copyPlus, (s, p, _) => CloneScreen(system: s, guest: g)),
      AreaStep.open('Migrate', Ic.arrowRightLeft, (s, p, _) => MigrateScreen(system: s, guest: g)),
      AreaStep(
        'Make it a template',
        Ic.stamp,
        'POST',
        '$base/template',
        when: (_) => !g.template,
        confirm: (_) =>
            '${g.name} can’t be started any more, only cloned. There is no way back from here. It has to be stopped, and '
            'without snapshots',
        destructive: true,
        typed: true,
      ),
      if (g.isVm)
        AreaStep(
          'Send Ctrl+Alt+Del',
          Ic.keyboard,
          'PUT',
          '$base/sendkey',
          values: (_) => const {'key': 'ctrl-alt-delete'},
          when: (_) => g.running,
          done: 'Sent',
        ),
      AreaStep(
        'Remove',
        Ic.trash2,
        'DELETE',
        base,
        plan: FormPlan(
          note: g.isVm ? 'It has to be stopped. Its backups stay' : 'Its backups stay',
          hidden: {'skiplock', if (g.isVm) 'force'},
          tweaks: {'force': (f) => f.copyWith(label: 'Also while it runs')},
        ),
        preset: (_) => const {'purge': true},
        submit: 'Remove',
        confirm: (_) =>
            'Every disk of ${g.name}, its snapshots and its settings are deleted for good. Its backups stay',
        destructive: true,
        typed: true,
      ),
    ];
  }
}

/// The power buttons of a guest, only those that fit what it does now.
List<AreaStep> powerSteps(Guest g) {
  final base = '/nodes/{node}/${g.kind}/{vmid}/status';
  final paused =
      const {'paused', 'suspended', 'prelaunch'}.contains(g.j.str('qmpstatus', g.status)) || g.lock == 'suspended';
  const lost = 'What isn’t saved inside is lost, like when the plug is pulled';
  return [
    if (g.template)
      ...[]
    else if (paused)
      AreaStep('Resume', Ic.play, 'POST', '$base/${g.lock == 'suspended' ? 'start' : 'resume'}', primary: true)
    else if (!g.running)
      AreaStep('Start', Ic.play, 'POST', '$base/start', primary: true)
    else ...[
      AreaStep('Shut down', Ic.powerOff, 'POST', '$base/shutdown', confirm: (_) => '${g.name} is asked to shut down'),
      AreaStep(
        'Reboot',
        Ic.rotateCw,
        'POST',
        '$base/reboot',
        confirm: (_) => '${g.name} shuts down and starts again. Settings that wait are applied',
      ),
    ],
    if (g.running) ...[
      if (g.isVm && !paused)
        AreaStep('Pause', Ic.pause, 'POST', '$base/suspend', confirm: (_) => 'It stands still and keeps its memory'),
      if (g.isVm && !paused)
        AreaStep(
          'Hibernate',
          Ic.moon,
          'POST',
          '$base/suspend',
          values: (_) => const {'todisk': 1},
          confirm: (_) => 'Its memory is saved to disk and it goes off. The next start carries on from there',
        ),
      if (g.isVm) AreaStep('Reset', Ic.zap, 'POST', '$base/reset', confirm: (_) => lost, destructive: true),
      AreaStep(
        'Stop',
        Ic.square,
        'POST',
        '$base/stop',
        values: (_) => const {'overrule-shutdown': 1},
        confirm: (_) => lost,
        destructive: true,
      ),
    ],
  ];
}

class _Overview extends ConsumerStatefulWidget {
  const _Overview({required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  ConsumerState<_Overview> createState() => _OverviewState();
}

class _OverviewState extends ConsumerState<_Overview> {
  /// The sample before the present one, for how much each disk moves now.
  J? _before, _now;
  DateTime _beforeAt = DateTime.now(), _nowAt = DateTime.now();

  Guest get g => widget.guest;

  @override
  Widget build(BuildContext context) {
    final path = '${g.path}/status/current';
    final value = watchGet(ref, widget.system, path);
    final access = watchAccess(ref, widget.system);
    final place = {'node': g.node, 'vmid': '${g.vmid}'};
    final config = J.of(watchGet(ref, widget.system, '${g.path}/config').value);
    final s = J.of(value.value);
    if (value.hasValue && !identical(_now?.raw, s.raw)) {
      _before = _now;
      _beforeAt = _nowAt;
      _now = s;
      _nowAt = DateTime.now();
    }
    // The status knows more than the list, like a paused VM.
    final live = value.hasValue ? Guest(J({...g.j.raw, ...s.raw, 'type': g.kind, 'node': g.node})) : g;
    final agent = g.isVm && live.running && '${config['agent'] ?? ''}'.startsWith(RegExp('1|enabled=1'));
    final inside = !live.running
        ? null
        : g.isVm
        ? (agent ? watchGet(ref, widget.system, '${g.path}/agent/network-get-interfaces') : null)
        : watchGet(ref, widget.system, '${g.path}/interfaces');
    final fs = agent
        ? J.of(watchGet(ref, widget.system, '${g.path}/agent/get-fsinfo').value).objs('result')
        : const <J>[];
    final activity = _activity();
    return SystemBody(
      system: widget.system,
      value: value,
      onRetry: () => refreshGet(ref, widget.system, path),
      builder: (context, _) => RefreshIndicator(
        onRefresh: () => refreshGet(ref, widget.system, path),
        child: ListView(
          padding: pagePadding,
          children: [
            Center(child: DrawingView(MachineDrawing(_figures(live, config, s, activity)))),
            const SizedBox(height: Space.x2),
            Center(
              child: StatusLabel(
                '',
                text: dots([
                  live.words,
                  if (live.running) 'up ${Fmt.duration(Duration(seconds: s.integer('uptime')))}',
                ]),
                tone: live.tone,
              ),
            ),
            const SizedBox(height: Space.x4),
            StepBar(
              system: widget.system,
              place: place,
              item: live.j,
              name: g.name,
              steps: [
                for (final x in powerSteps(live))
                  if (access.can(x.verb, x.path, place)) x,
              ],
            ),
            if (live.lock.isNotEmpty && live.lock != 'suspended')
              InlineNotice(
                'Locked by ${live.lock}. It opens again when that is done',
                tone: NoticeTone.info,
                margin: const EdgeInsets.only(top: Space.x3),
              ),
            const SizedBox(height: Space.x4),
            if (live.running)
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    MetricBar(
                      label: 'CPU',
                      percent: s.number('cpu') * 100,
                      detail: 'of ${s.number('cpus').round()} ${s.number('cpus') == 1 ? 'CPU' : 'CPUs'}',
                      metric: Metric.cpu,
                    ),
                    const SizedBox(height: Space.x3),
                    MetricBar(
                      label: 'Memory',
                      percent: live.memory,
                      detail: '${Fmt.bytes(s.number('mem'))} of ${Fmt.bytes(s.number('maxmem'))}',
                      metric: Metric.memory,
                    ),
                    if (!g.isVm) ...[
                      if (s.number('maxswap') > 0) ...[
                        const SizedBox(height: Space.x3),
                        MetricBar(
                          label: 'Swap',
                          percent: s.number('swap') / s.number('maxswap') * 100,
                          detail: '${Fmt.bytes(s.number('swap'))} of ${Fmt.bytes(s.number('maxswap'))}',
                        ),
                      ],
                      const SizedBox(height: Space.x3),
                      MetricBar(
                        label: 'Root disk',
                        percent: live.disk,
                        detail: '${Fmt.bytes(s.number('disk'))} of ${Fmt.bytes(s.number('maxdisk'))}',
                        metric: Metric.disk,
                      ),
                    ],
                    for (final f in fs)
                      if (f.number('total-bytes') > 0) ...[
                        const SizedBox(height: Space.x3),
                        MetricBar(
                          label: f.str('mountpoint'),
                          percent: f.number('used-bytes') / f.number('total-bytes') * 100,
                          detail: '${Fmt.bytes(f.number('used-bytes'))} of ${Fmt.bytes(f.number('total-bytes'))}',
                          metric: Metric.disk,
                        ),
                      ],
                  ],
                ),
              ),
            if (live.running && activity.isNotEmpty) ...[
              const PageHeader('Each disk now'),
              FactsPanel([
                for (final a in activity)
                  (
                    a.$1,
                    _before == null
                        ? 'Read ${Fmt.bytes(a.$4)}, written ${Fmt.bytes(a.$5)} since start'
                        : '${Fmt.bytes(a.$2)}/s read, ${Fmt.bytes(a.$3)}/s written\n'
                              '${Fmt.bytes(a.$4)} and ${Fmt.bytes(a.$5)} since start',
                  ),
              ]),
            ],
            const SizedBox(height: Space.x3),
            FactsPanel(
              [
                ('Number', '${g.vmid}'),
                (
                  'Kind',
                  g.isVm
                      ? 'Virtual machine'
                      : 'Container${config.integer('unprivileged') == 1 ? ', unprivileged' : ''}',
                ),
                ('Node', g.node),
                ('Addresses', _addresses(inside?.value)),
                if (agent && inside!.hasError && !inside.hasValue) ('Addresses', 'The guest agent doesn’t answer yet'),
                ('System', config.str('ostype')),
                ('Pool', g.pool),
                ('Kept up by the cluster', s.obj('ha').integer('managed') == 1 ? s.obj('ha').str('state', 'Yes') : ''),
                ('QEMU', s.str('running-qemu')),
                ('Machine', s.str('running-machine')),
                ('Made', _made(config.str('meta'))),
              ],
              mono: const {'Addresses'},
            ),
            const SizedBox(height: Space.x3),
            _Tags(
              system: widget.system,
              guest: g,
              tags: config.str('tags'),
              digest: config.strOrNull('digest'),
              may: access.can('PUT', '/nodes/{node}/${g.kind}/{vmid}/config', place),
            ),
            if (config.str('description').trim().isNotEmpty) ...[
              const PageHeader('Notes'),
              Panel(child: SelectableText(config.str('description').trim())),
            ],
            if (!live.template) ...[
              const PageHeader('Over time'),
              RrdPanel(system: widget.system, path: '${g.path}/rrddata', charts: guestCharts),
            ],
          ],
        ),
      ),
    );
  }

  /// `creation-qemu=9.2.0,ctime=1735689600` in words.
  static String _made(String meta) {
    String part(String k) => RegExp('(?:^|,)$k=([^,]+)').firstMatch(meta)?[1] ?? '';
    final at = int.tryParse(part('ctime')) ?? 0, qemu = part('creation-qemu');
    return dots([
      if (at > 0) when(J({'t': at}), 't'),
      if (qemu.isNotEmpty) 'with QEMU $qemu',
    ]);
  }

  /// Each disk with its reads and writes per second, and in all.
  List<(String, double, double, double, double)> _activity() {
    final now = _now;
    if (now == null) return const [];
    final seconds = _before == null ? 0.0 : _nowAt.difference(_beforeAt).inMilliseconds / 1000;
    double rate(double a, double? b) => b == null || seconds <= 0 || a < b ? 0 : (a - b) / seconds;
    if (!g.isVm) {
      return [
        (
          'All disks',
          rate(now.number('diskread'), _before?.numberOrNull('diskread')),
          rate(now.number('diskwrite'), _before?.numberOrNull('diskwrite')),
          now.number('diskread'),
          now.number('diskwrite'),
        ),
      ];
    }
    final stats = now.obj('blockstat').raw, old = _before?.obj('blockstat');
    return [
      for (final k in stats.keys.toList()..sort())
        if (J.of(stats[k]) case final j
            when !k.startsWith('efidisk') && !k.startsWith('tpm') && !k.startsWith('pflash'))
          (
            k,
            rate(j.number('rd_bytes'), old?.obj(k).numberOrNull('rd_bytes')),
            rate(j.number('wr_bytes'), old?.obj(k).numberOrNull('wr_bytes')),
            j.number('rd_bytes'),
            j.number('wr_bytes'),
          ),
    ];
  }

  MachineFigures _figures(Guest live, J config, J s, List<(String, double, double, double, double)> activity) {
    final keys = config.raw.keys;
    final disks = [
      for (final k in keys)
        if (RegExp(r'^((scsi|virtio|sata|ide|mp)\d+|rootfs)$').hasMatch(k) && !'${config[k]}'.contains('media=cdrom'))
          k,
    ]..sort();
    return MachineFigures(
      name: g.name,
      look: live.template ? Look.stopped : live.look,
      container: !g.isVm,
      cores: (g.isVm
          ? config.integer('cores', 1) * config.integer('sockets', 1)
          : config.integer('cores', s.integer('cpus', 1))),
      cpu: s.number('cpu') * 100,
      memory: live.memory,
      disks: [for (final k in disks) (k, k == 'rootfs' ? live.disk : null)],
      nets: keys.where((k) => RegExp(r'^net\d+$').hasMatch(k)).length,
      traffic:
          live.running &&
          s.number('netin') + s.number('netout') >
              (_before == null ? 0 : _before!.number('netin') + _before!.number('netout')),
      busyDisks: activity.any((a) => a.$2 + a.$3 > 0),
    );
  }

  static String _addresses(Object? data) {
    final rows = data is Map ? J.of(data).objs('result') : jList(data);
    final out = <String>[];
    for (final n in rows) {
      if (n.str('name') == 'lo' || n.str('hardware-address', n.str('hwaddr')) == '00:00:00:00:00:00') continue;
      final many = n.objs('ip-addresses');
      if (many.isNotEmpty) {
        for (final a in many) {
          final ip = a.str('ip-address');
          if (ip.isNotEmpty && !ip.startsWith('fe80') && ip != '127.0.0.1' && ip != '::1') out.add(ip);
        }
      } else {
        for (final k in const ['inet', 'inet6']) {
          final ip = n.str(k).split('/').first;
          if (ip.isNotEmpty && !ip.startsWith('fe80')) out.add(ip);
        }
      }
    }
    return out.take(6).join('\n');
  }
}

class _Tags extends StatelessWidget {
  const _Tags({required this.system, required this.guest, required this.tags, required this.may, this.digest});

  final String system;
  final Guest guest;
  final String tags;
  final String? digest;
  final bool may;

  @override
  Widget build(BuildContext context) {
    final all = tags.split(RegExp('[;, ]+')).where((t) => t.isNotEmpty).toList();
    if (all.isEmpty && !may) return const SizedBox.shrink();
    Future<void> save(List<String> next) => runCall(
      context,
      system: system,
      verb: 'PUT',
      path: '${guest.path}/config',
      label: 'Change the tags',
      values: next.isEmpty ? {'delete': 'tags', 'digest': digest} : {'tags': next.join(';'), 'digest': digest},
      done: 'Saved',
    );
    return Wrap(
      spacing: Space.x2,
      runSpacing: Space.x1,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final t in all)
          InputChip(
            label: Text(t),
            onDeleted: may ? () => save([...all]..remove(t)) : null,
            deleteButtonTooltipMessage: 'Remove the tag',
          ),
        if (may)
          ActionChip(
            avatar: const Icon(Ic.plus, size: 16),
            label: const Text('Tag'),
            onPressed: () async {
              final text = await askText(context, title: 'New tag', hint: 'web');
              if (text != null && text.isNotEmpty) await save([...all, text.toLowerCase()]);
            },
          ),
      ],
    );
  }
}

/// A copy of a guest or a guest from a template.
class CloneScreen extends ConsumerWidget {
  const CloneScreen({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(freshIdProvider(system));
    if (id.isLoading) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator(strokeWidth: 1.5)),
      );
    }
    final g = guest;
    return CallFormScreen(
      system: system,
      verb: 'POST',
      path: '/nodes/{node}/${g.kind}/{vmid}/clone',
      place: {'node': g.node, 'vmid': '${g.vmid}', 'kind': g.kind},
      title: 'Clone ${g.name}',
      submit: 'Clone',
      preset: {'newid': id.value ?? '', if (g.template) 'full': false},
      fixed: {if (!g.template) 'full': 1},
      plan: FormPlan(
        note: g.template
            ? 'A linked clone is quick and small, and needs the template to stay. A full clone stands on its own'
            : 'Everything on its disks is copied',
        groups: [
          FormGroup('New guest', [
            'newid',
            if (g.isVm) 'name' else 'hostname',
            if (g.template) 'full',
            'storage',
            'pool',
            'target',
            'snapname', //
          ]),
        ],
        tweaks: {
          'newid': (f) => f.copyWith(label: 'Number', format: 'none'),
          'full': (f) => f.copyWith(label: 'Full clone'),
          'storage': (f) => f.copyWith(help: 'Empty for the same as now. Only for a full clone'),
          'target': (f) => f.copyWith(label: 'Node', help: 'Another one only works with shared storage'),
          'snapname': (f) => f.copyWith(label: 'From snapshot', help: 'Empty for how it is now'),
        },
        pickers: {'storage': pickStorage(g.isVm ? 'images' : 'rootdir')},
      ),
    );
  }
}

/// Moves a guest to another node, after a look at what stands in the way.
class MigrateScreen extends ConsumerWidget {
  const MigrateScreen({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = guest;
    final others = [
      for (final n in ClusterResources(watchGet(ref, system, '/cluster/resources').value).nodes)
        if (n.name != g.node && n.online) n.name,
    ];
    if (others.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text('Migrate ${g.name}')),
        body: const EmptyState(
          icon: Ic.server,
          title: 'No other node',
          message: 'Moving a guest needs a second node in the cluster that is online',
        ),
      );
    }
    final check = J.of(watchGet(ref, system, '${g.path}/migrate').value);
    final local = [for (final d in check.objs('local_disks')) d.str('volid')];
    final blocked = [
      ...check.strs('local_resources').map((r) => '$r is a device of ${g.node}'),
      for (final e in {...check.obj('not_allowed_nodes').raw, ...check.obj('not-allowed-nodes').raw}.entries)
        '${e.key} can’t take it: ${_why(e.value)}',
    ];
    return CallFormScreen(
      system: system,
      verb: 'POST',
      path: '/nodes/{node}/${g.kind}/{vmid}/migrate',
      place: {'node': g.node, 'vmid': '${g.vmid}'},
      title: 'Migrate ${g.name}',
      submit: 'Migrate',
      fixed: {
        if (g.running && g.isVm) 'online': 1,
        if (g.running && !g.isVm) 'restart': 1,
        if (local.isNotEmpty && g.isVm) 'with-local-disks': 1,
      },
      preset: {'target': others.first},
      confirm: (_) => g.running && !g.isVm
          ? 'The container is stopped, moved and started again'
          : g.running
          ? 'It keeps running while it moves'
          : 'Its settings and disks move to the other node',
      plan: FormPlan(
        note: [
          if (g.running && !g.isVm) 'A running container is stopped for the move.',
          if (local.isNotEmpty) 'These disks are copied over the network, which takes a while: ${local.join(', ')}.',
          ...blocked.map((b) => '$b.'),
        ].join(' '),
        groups: [
          FormGroup('Move', [
            'target',
            if (local.isNotEmpty) ...['targetstorage', 'target-storage'],
            'bwlimit',
          ]),
        ],
      ),
    );
  }

  static String _why(Object? v) {
    final j = J.of(v);
    final parts = [
      if (j.strs('unavailable_storages').isNotEmpty)
        'it lacks the storage ${j.strs('unavailable_storages').join(', ')}',
      if (j.strs('unavailable-resources').isNotEmpty) 'it lacks ${j.strs('unavailable-resources').join(', ')}',
    ];
    return parts.isEmpty ? '$v' : parts.join(', ');
  }
}
