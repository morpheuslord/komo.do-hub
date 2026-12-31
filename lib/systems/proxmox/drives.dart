import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/drives.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../forms/form_model.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';
import 'charts.dart';
import 'proxmox_client.dart';
import 'words.dart';

/// One physical drive of a node, as Virtual Environment and Backup Server
/// both know it.
class Drive {
  Drive(this.j, this.parts);
  final J j;
  final List<J> parts;

  /// `/dev/sda`.
  String get path => j.str('devpath');
  String get name => j.str('name', path.split('/').last);
  String get kind => j.str('type', j.str('disk-type', 'unknown'));
  String get kindWords => switch (kind) {
    'hdd' => 'Hard disk',
    'ssd' => 'SSD',
    'nvme' => 'NVMe',
    'usb' => 'USB',
    _ => 'Drive',
  };
  int get size => j.integer('size');
  String get model => j.str('model').trim();
  String get vendor => j.str('vendor').trim();
  String get serial => j.str('serial').trim();

  /// PASSED, OK, FAILED or UNKNOWN.
  String get health => j.str('health', j.str('status')).toUpperCase();
  bool get failing => health.contains('FAIL');
  bool get healthy => health == 'PASSED' || health == 'OK';

  /// The life that is left, in percent, or null when the drive doesn't say.
  /// Backup Server counts what is worn instead of what is left.
  double? get life {
    final v = j['wearout'];
    final n = v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    if (n == null) return null;
    return j.has('disk-type') ? 100 - n : n;
  }

  /// What it is used for, or empty for a free one.
  String get used {
    final u = j.str('used');
    return u == 'unused' ? '' : u;
  }

  String get usedWords {
    if (j.intOrNull('osdid') != null && j.integer('osdid') >= 0) return 'Ceph OSD ${j.integer('osdid')}';
    if (used.isEmpty) return 'Not used';
    if (used == 'partitions' || (used == 'mounted' && parts.isNotEmpty)) {
      final kinds = {
        for (final x in parts)
          if (x.str('used').isNotEmpty && x.str('used') != 'BIOS boot' && x.str('used') != 'EFI') _use(x.str('used')),
      };
      return kinds.isEmpty ? 'Partitions' : kinds.join(', ');
    }
    return _use(used);
  }

  bool get free => used.isEmpty && !(j.intOrNull('osdid') != null && j.integer('osdid') >= 0);

  static String _use(String u) => switch (u) {
    'lvm' => 'LVM',
    'zfs' => 'ZFS',
    'mounted' => 'Mounted',
    'device-mapper' => 'Device mapper',
    'filesystem' => 'File system',
    _ => u,
  };

  DriveFigure get figure => DriveFigure(
    name: name,
    spinning: kind == 'hdd',
    state: failing
        ? DriveState.failing
        : free
        ? DriveState.free
        : DriveState.used,
    life: life,
    size: Fmt.bytes(size, decimals: 0),
  );
}

List<Drive> readDrives(Object? data) {
  final all = jList(data);
  return [
    for (final j in all)
      if (!j.has('parent'))
        Drive(j, [
          ...j.objs('partitions'),
          for (final x in all)
            if (x.str('parent') == j.str('devpath') && x.has('parent')) x,
        ]),
  ]..sort((a, b) => a.name.compareTo(b.name));
}

/// Every drive of a node with its health, its life and what is on it.
class DrivesScreen extends ConsumerWidget {
  const DrivesScreen({super.key, required this.system, required this.node, required this.product});

  final String system;
  final String node;
  final ProxmoxProduct product;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/nodes/$node/disks/list';
    final query = {'include-partitions': 1};
    final value = watchGet(ref, system, path, query);
    final groups = driveGroups(product);
    return Scaffold(
      appBar: AppBar(title: const Text('Drives')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path, query),
        builder: (context, data) {
          final drives = readDrives(data);
          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, path, query),
            child: ListView(
              padding: pagePadding,
              children: [
                if (drives.isEmpty)
                  const EmptyState(
                    icon: Ic.hardDrive,
                    title: 'No drives found',
                    message: 'A node inside a container or on network storage has none of its own',
                  )
                else ...[
                  Center(child: DrawingView(DrivesDrawing([for (final d in drives) d.figure]))),
                  const SizedBox(height: Space.x4),
                  for (final d in drives)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x2),
                      child: DriveTile(
                        d,
                        onTap: () => openPage<void>(
                          context,
                          DriveScreen(system: system, node: node, product: product, path: d.path),
                        ),
                      ),
                    ),
                ],
                EntryGroups(system: system, groups: groups, place: {'node': node}),
                const PageHeader('Reading and writing'),
                Text(
                  'Figures for the whole node. Proxmox has none for a single drive; each guest shows its own disks',
                  style: context.text.bodySmall!.copyWith(color: context.palette.textMuted),
                ),
                const SizedBox(height: Space.x2),
                RrdPanel(
                  system: system,
                  path: '/nodes/$node/${product == ProxmoxProduct.pve ? 'rrddata' : 'rrd'}',
                  charts: [
                    for (final c in nodeCharts)
                      if (const {'CPU', 'Drives', 'Time lost waiting', 'System drive'}.contains(c.title)) c,
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class DriveTile extends StatelessWidget {
  const DriveTile(this.drive, {super.key, this.onTap});
  final Drive drive;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, d = drive;
    return Panel(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(d.path, style: mono(context, size: 14, weight: FontWeight.w600)),
              ),
              Text(Fmt.bytes(d.size, decimals: 0), style: monoStyle(context, size: 12.5)),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            dots([d.kindWords, d.model.isEmpty ? d.vendor : d.model]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodySmall!.copyWith(color: p.textSecondary),
          ),
          const SizedBox(height: Space.x2),
          Wrap(
            spacing: Space.x4,
            runSpacing: Space.x1,
            children: [
              DriveHealth(d),
              Text(d.usedWords, style: context.text.bodySmall),
              if (d.life != null) Text('${d.life!.round()}% life left', style: context.text.bodySmall),
            ],
          ),
        ],
      ),
    );
  }
}

class DriveHealth extends StatelessWidget {
  const DriveHealth(this.drive, {super.key});
  final Drive drive;

  @override
  Widget build(BuildContext context) => StatusLabel(
    '',
    dense: true,
    text: drive.failing
        ? 'Failing'
        : drive.healthy
        ? 'Healthy'
        : 'Health unknown',
    tone: drive.failing
        ? Tone.danger
        : drive.healthy
        ? Tone.success
        : Tone.idle,
  );
}

/// One drive: its health values, its partitions, and what can be done with
/// a free one.
class DriveScreen extends ConsumerWidget {
  const DriveScreen({super.key, required this.system, required this.node, required this.product, required this.path});

  final String system;
  final String node;
  final ProxmoxProduct product;

  /// `/dev/sda`.
  final String path;

  bool get _pve => product == ProxmoxProduct.pve;

  /// Backup Server wants `sda` where Virtual Environment wants `/dev/sda`.
  String get _id => _pve ? path : path.split('/').last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = '/nodes/$node/disks/list';
    const query = {'include-partitions': 1};
    final value = watchGet(ref, system, list, query);
    final access = watchAccess(ref, system);
    return Scaffold(
      appBar: AppBar(title: Text(path)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, list, query),
        builder: (context, data) {
          final d = readDrives(data).where((d) => d.path == path).firstOrNull;
          if (d == null) return const EmptyState(icon: Ic.hardDrive, title: 'This drive is gone');
          final what =
              '${d.kindWords} ${d.model} (${d.serial.isEmpty ? 'no serial number' : d.serial}), ${Fmt.bytes(d.size)}';
          final steps = _steps(d, what, access);
          return ListView(
            padding: pagePadding,
            children: [
              Center(child: DrawingView(DrivesDrawing([d.figure]), maxWidth: 260)),
              if (d.failing)
                const InlineNotice(
                  'The drive says it is failing. Copy what is on it somewhere else now',
                  tone: NoticeTone.danger,
                  margin: EdgeInsets.only(top: Space.x3),
                ),
              const SizedBox(height: Space.x3),
              if (d.life != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.x3),
                  child: Panel(
                    child: MetricBar(
                      label: 'Worn',
                      percent: 100 - d.life!,
                      detail: '${d.life!.round()}% life left',
                      metric: Metric.disk,
                    ),
                  ),
                ),
              FactsPanel(
                [
                  ('Kind', d.kindWords),
                  ('Model', d.model),
                  ('Maker', d.vendor),
                  ('Serial number', d.serial),
                  ('Size', Fmt.bytes(d.size)),
                  ('Health', d.health),
                  ('Used for', d.usedWords),
                  ('Partition table', flag(d.j, 'gpt') ? 'GPT' : 'None or old'),
                  ('Turns per minute', d.j.integer('rpm') > 0 ? '${d.j.integer('rpm')}' : ''),
                  ('WWN', d.j.str('wwn') == 'unknown' ? '' : d.j.str('wwn')),
                  ('Lasting name', d.j.str('by_id_link')),
                ],
                mono: const {'Serial number', 'WWN', 'Lasting name'},
              ),
              if (steps.isNotEmpty) ...[
                const PageHeader('Use this drive'),
                StepBar(system: system, steps: steps, place: {'node': node}, item: d.j, name: d.name),
              ],
              if (d.parts.isNotEmpty) ...[
                const PageHeader('Partitions'),
                Panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final (i, x) in d.parts.indexed) ...[
                        if (i > 0) const Divider(indent: Space.x4),
                        KeyValueRow(
                          x.str('devpath', x.str('name')).split('/').last,
                          dots([
                            Fmt.bytes(x.number('size')),
                            Drive._use(x.str('used')),
                            x.str('filesystem'),
                            if (x['mounted'] is String) x.str('mounted'),
                          ]),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              _Holds(system: system, node: node, drive: d, product: product),
              const PageHeader('Health values'),
              _Smart(system: system, node: node, id: _id),
            ],
          );
        },
      ),
    );
  }

  List<AreaStep> _steps(Drive d, String what, SystemAccess access) {
    final lost = 'Everything on $path is lost for good: $what';
    AreaStep make(String label, IconData icon, String path, FormPlan plan, Map<String, Object?> values) => AreaStep(
      label,
      icon,
      'POST',
      path,
      plan: plan,
      values: (_) => values,
      submit: 'Create',
      confirm: (_) => lost,
      destructive: true,
      typed: true,
    );
    const base = '/nodes/{node}/disks';
    final all = [
      if (d.free) ...[
        AreaStep(
          'Write an empty partition table',
          Ic.table2,
          'POST',
          '$base/initgpt',
          values: (_) => {'disk': _id},
          confirm: (_) => 'The drive gets a new GPT table: $what',
          destructive: true,
          typed: true,
        ),
        if (_pve) ...[
          make('LVM group', Ic.layers, '$base/lvm', const FormPlan(), {'device': path}),
          make('LVM thin pool', Ic.layers2, '$base/lvmthin', const FormPlan(), {'device': path}),
        ],
        make('Directory', Ic.folder, '$base/directory', const FormPlan(), _pve ? {'device': path} : {'disk': _id}),
        AreaStep(
          'ZFS pool',
          Ic.database,
          'POST',
          '$base/zfs',
          plan: zfsPlan,
          preset: (_) => {'devices': _id, 'raidlevel': 'single'},
          submit: 'Create',
          confirm: (_) => 'Everything on each drive you picked is lost for good',
          destructive: true,
          typed: true,
        ),
        if (_pve) make('Ceph OSD', Ic.boxes, '/nodes/{node}/ceph/osd', const FormPlan(), {'dev': path}),
      ],
      AreaStep(
        'Wipe',
        Ic.eraser,
        'PUT',
        '$base/wipedisk',
        values: (_) => {'disk': _id},
        confirm: (_) => '$lost.${d.free ? '' : ' It is in use now: ${d.usedWords}'}',
        destructive: true,
        typed: true,
      ),
    ];
    return [
      for (final s in all)
        if (access.can(s.verb, s.path, {'node': node})) s,
    ];
  }
}

const zfsPlan = FormPlan(
  groups: [
    FormGroup('Pool', ['name', 'devices', 'raidlevel', 'compression', 'ashift', 'add_storage', 'add-datastore']),
  ],
);

/// The groups, pools and guests on a drive.
class _Holds extends ConsumerWidget {
  const _Holds({required this.system, required this.node, required this.drive, required this.product});

  final String system;
  final String node;
  final Drive drive;
  final ProxmoxProduct product;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (product != ProxmoxProduct.pve || drive.free) return const SizedBox.shrink();
    final base = '/nodes/$node/disks';
    // Any of these may be refused or empty: what is known is shown.
    final lvm = J.of(watchGet(ref, system, '$base/lvm').value).objs('children');
    final zfs = jList(watchGet(ref, system, '$base/zfs').value);
    final storages = jList(watchGet(ref, system, '/storage').value);
    bool mine(String dev) =>
        dev.startsWith(drive.path) || (drive.name.isNotEmpty && dev.split('/').last.startsWith(drive.name));
    final groups = <(String kind, String name, String detail)>[
      for (final g in lvm)
        if (g.objs('children').any((c) => mine(c.str('name'))))
          ('LVM group', g.str('name'), '${Fmt.bytes(g.number('free'))} free of ${Fmt.bytes(g.number('size'))}'),
    ];
    for (final z in zfs) {
      final tree = J.of(watchGet(ref, system, '$base/zfs/${Uri.encodeComponent(z.str('name'))}').value);
      final leaf = _find(tree, mine, drive);
      if (leaf == null) continue;
      final errors = leaf.integer('read') + leaf.integer('write') + leaf.integer('cksum');
      groups.add((
        'ZFS pool',
        z.str('name'),
        dots([z.str('health'), errors == 0 ? 'no errors on this drive' : '$errors errors on this drive']),
      ));
    }
    if (groups.isEmpty) return const SizedBox.shrink();
    final names = {for (final g in groups) g.$2};
    final on = [
      for (final s in storages)
        if (names.contains(s.str('vgname')) || names.contains(s.str('pool').split('/').first)) s,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeader('On this drive'),
        FactsPanel([
          for (final g in groups) ('${g.$1} ${g.$2}', g.$3),
          for (final s in on) ('Storage ${s.str('storage')}', s.str('content').replaceAll(',', ', ')),
        ]),
        for (final s in on) _Volumes(system: system, node: node, storage: s.str('storage')),
      ],
    );
  }

  static J? _find(J at, bool Function(String) mine, Drive d) {
    for (final c in at.objs('children')) {
      final name = c.str('name');
      if (c.objs('children').isEmpty) {
        if (mine(name) || (d.serial.isNotEmpty && name.contains(d.serial))) return c;
      } else if (_find(c, mine, d) case final J found) {
        return found;
      }
    }
    return null;
  }
}

class _Volumes extends ConsumerWidget {
  const _Volumes({required this.system, required this.node, required this.storage});
  final String system;
  final String node;
  final String storage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = jList(watchGet(ref, system, '/nodes/$node/storage/${Uri.encodeComponent(storage)}/content').value);
    final byGuest = <int, double>{};
    for (final r in rows) {
      if (r.intOrNull('vmid') != null) {
        byGuest.update(r.integer('vmid'), (v) => v + r.number('size'), ifAbsent: () => r.number('size'));
      }
    }
    if (byGuest.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Space.x2),
      child: FactsPanel([for (final e in byGuest.entries) ('Guest ${e.key}', '${Fmt.bytes(e.value)} on $storage')]),
    );
  }
}

class _Smart extends ConsumerWidget {
  const _Smart({required this.system, required this.node, required this.id});
  final String system;
  final String node;
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, '/nodes/$node/disks/smart', {'disk': id});
    if (value.hasError && !value.hasValue) return Text(describeError(value.error!).$2, style: context.text.bodySmall);
    if (!value.hasValue) return const LinearProgressIndicator(minHeight: 2);
    final j = J.of(value.value);
    final rows = j.objs('attributes');
    if (rows.isEmpty) {
      final text = j.str('text').trim();
      return text.isEmpty
          ? Text('The drive gives none', style: context.text.bodySmall)
          : Panel(child: SelectableText(text, style: monoStyle(context, size: 11.5)));
    }
    final p = context.palette;
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (i, a) in rows.indexed) ...[
            if (i > 0) const Divider(indent: Space.x4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x2 + 2),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(a.str('name').replaceAll('_', ' '), style: context.text.bodyMedium),
                        Text(
                          dots([
                            if (a.str('id').isNotEmpty) 'No. ${a.str('id').trim()}',
                            if (a.str('normalized', a.str('value')).isNotEmpty && a.str('threshold').isNotEmpty)
                              'value ${a.str('normalized', a.str('value')).trim()}, bad at ${a.str('threshold').trim()}',
                            if (a.str('worst').isNotEmpty) 'worst ${a.str('worst').trim()}',
                          ]),
                          style: context.text.labelSmall!.copyWith(color: p.textMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Space.x3),
                  Text(
                    a.str('raw', a.str('value')),
                    style: monoStyle(context, size: 12, color: _bad(a) ? p.tones.danger : null),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// A value that failed, or counts of lost sectors above zero.
  static bool _bad(J a) {
    final fail = a.str('fail', '-').trim();
    if (fail.isNotEmpty && fail != '-') return true;
    final raw = int.tryParse(a.str('raw').split(' ').first) ?? 0;
    return raw > 0 && const {'5', '196', '197', '198'}.contains(a.str('id').trim());
  }
}

/// The groups and pools drives are put together in, with what makes and
/// destroys them.
List<(String, List<Entry>)> driveGroups(ProxmoxProduct product) {
  final pve = product == ProxmoxProduct.pve;
  const base = '/nodes/{node}/disks';
  AreaStep destroy(String path, {Map<String, Object?> Function(J)? values}) => AreaStep(
    'Destroy',
    Ic.trash2,
    'DELETE',
    path,
    plan: const FormPlan(note: 'Clean up the drives to use them again right away'),
    preset: (_) => const {'cleanup-disks': true, 'cleanup-config': true},
    values: values,
    confirm: (_) => 'Everything on it is lost for good, the disks of guests included',
    destructive: true,
    typed: true,
  );
  return [
    (
      'Groups and pools',
      [
        Area(
          'LVM',
          Ic.layers,
          '$base/lvm',
          item: '$base/lvm/{name}',
          reads: false,
          edits: false,
          deletes: false,
          listOf: (a) => J.of(a).objs('children'),
          line: (j) => dots([
            '${Fmt.bytes(j.number('free'))} free of ${Fmt.bytes(j.number('size'))}',
            '${j.integer('lvcount')} volumes',
            for (final c in j.objs('children')) c.str('name'),
          ]),
          shown: {
            'children': (_, j) => [
              for (final c in j.objs('children'))
                '${c.str('name')}: ${Fmt.bytes(c.number('size'))}, ${Fmt.bytes(c.number('free'))} free',
            ].join('\n'),
          },
          create: const FormPlan(note: 'Everything on the drive you pick is lost'),
          createLabel: 'New group',
          empty: 'No LVM groups',
          steps: [destroy('$base/lvm/{name}')],
        ),
        Area(
          'LVM thin',
          Ic.layers2,
          '$base/lvmthin',
          item: '$base/lvmthin/{name}',
          idKey: 'lv',
          reads: false,
          edits: false,
          deletes: false,
          name: (j) => '${j.str('vg')}/${j.str('lv')}',
          line: (j) => dots([
            '${Fmt.bytes(j.number('used'))} of ${Fmt.bytes(j.number('lv_size'))} used',
            'metadata ${Fmt.percent(j.number('metadata_size') <= 0 ? 0 : j.number('metadata_used') / j.number('metadata_size') * 100)}',
          ]),
          state: (j) {
            double part(String a, String b) => j.number(b) <= 0 ? 0 : j.number(a) / j.number(b);
            final full = [
              part('used', 'lv_size'),
              part('metadata_used', 'metadata_size'),
            ].reduce((a, b) => a > b ? a : b);
            return full > 0.9 ? ('Nearly full', Tone.danger) : ('OK', Tone.success);
          },
          create: const FormPlan(note: 'Everything on the drive you pick is lost'),
          createLabel: 'New pool',
          empty: 'No thin pools',
          steps: [
            destroy('$base/lvmthin/{name}', values: (j) => {'volume-group': j.str('vg')}),
          ],
        ),
        Area(
          'ZFS',
          Ic.database,
          '$base/zfs',
          item: '$base/zfs/{name}',
          edits: false,
          deletes: false,
          name: (j) => j.str('name'),
          line: (j) => dots([
            '${Fmt.bytes(j.number('alloc'))} of ${Fmt.bytes(j.number('size'))} used',
            '${j.integer('frag')}% fragmented',
            if (j.number('dedup') > 1) 'dedup ${j.number('dedup')}',
          ]),
          state: (j) {
            final h = j.str('health', j.str('state'));
            return (
              h,
              h == 'ONLINE'
                  ? Tone.success
                  : h == 'DEGRADED'
                  ? Tone.warning
                  : Tone.danger,
            );
          },
          shown: {'children': (v, j) => zfsTree(j)},
          create: zfsPlan,
          createLabel: 'New pool',
          createTitle: 'New ZFS pool',
          empty: 'No ZFS pools',
          steps: [if (pve) destroy('$base/zfs/{name}')],
        ),
        Area(
          'Directories',
          Ic.folder,
          '$base/directory',
          item: '$base/directory/{name}',
          idOf: (j) => j.str('name', j.str('path').split('/').last),
          reads: false,
          edits: false,
          deletes: false,
          name: (j) => j.str('path'),
          line: (j) => dots([j.str('device').split('/').last, j.str('type', j.str('filesystem')), j.str('options')]),
          create: const FormPlan(note: 'Everything on the drive you pick is lost'),
          createLabel: 'New directory',
          empty: 'No drives mounted by the server',
          steps: [
            if (pve)
              destroy('$base/directory/{name}')
            else
              AreaStep(
                'Take out',
                Ic.trash2,
                'DELETE',
                '$base/directory/{name}',
                confirm: (_) => 'The mount is removed. The files stay on the drive',
                destructive: true,
                typed: true,
              ),
          ],
        ),
      ],
    ),
  ];
}

/// The build of a ZFS pool as indented lines, with the errors of each drive.
String zfsTree(J pool) {
  final out = <String>[];
  void walk(J at, int depth) {
    for (final c in at.objs('children')) {
      final e = [c.integer('read'), c.integer('write'), c.integer('cksum')];
      out.add(
        '${'  ' * depth}${c.str('name')}  ${c.str('state')}'
        '${e.any((n) => n > 0) ? '  read ${e[0]} write ${e[1]} checksum ${e[2]} errors' : ''}${c.str('msg').isEmpty ? '' : '  ${c.str('msg')}'}',
      );
      walk(c, depth + 1);
    }
  }

  walk(pool, 0);
  return out.join('\n');
}
