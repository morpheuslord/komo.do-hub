import 'package:flutter/widgets.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/widgets/status.dart';
import '../areas/area.dart';
import '../forms/call_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/consoles.dart';
import '../proxmox/host_pages.dart';
import '../proxmox/words.dart';
import '../ui/notes_screen.dart';
import 'ceph_screen.dart';

/// Ceph, seen from the whole cluster.
final cephClusterEntries = <Entry>[
  PageEntry('Status', Ic.activity, (s, p) => CephScreen(system: s), reads: '/cluster/ceph/status'),
  Area(
    'Flags',
    Ic.flag,
    '/cluster/ceph/flags',
    item: '/cluster/ceph/flags/{flag}',
    idKey: 'name',
    subtitle: 'Hold back recovery, scrubbing and more',
    name: (j) => j.str('name'),
    line: (j) => j.str('description'),
    state: (j) => flag(j, 'value') ? ('Set', Tone.warning) : ('Not set', Tone.idle),
    reads: false,
    edits: false,
    deletes: false,
    steps: [
      AreaStep(
        'Set',
        Ic.flag,
        'PUT',
        '/cluster/ceph/flags/{flag}',
        values: (_) => const {'value': 1},
        confirm: (j) => j.str('name') == 'pause'
            ? 'All reading and writing on Ceph stops until the flag is cleared: every guest on it hangs'
            : '${j.str('description')}. Clear it again when you are done',
        when: (j) => !flag(j, 'value'),
      ),
      AreaStep(
        'Clear',
        Ic.flagOff,
        'PUT',
        '/cluster/ceph/flags/{flag}',
        values: (_) => const {'value': 0},
        when: (j) => flag(j, 'value'),
      ),
    ],
  ),
  PageEntry(
    'Restart all services',
    Ic.rotateCw,
    (s, p) => CallFormScreen(
      system: s,
      verb: 'POST',
      path: '/cluster/ceph/restart-bulk',
      place: p,
      title: 'Restart Ceph everywhere',
      submit: 'Restart them',
      plan: const FormPlan(
        note: 'One after the other, each only once Ceph says that the last one is back',
        groups: [
          FormGroup('What', ['service-type', 'only-outdated', 'dry-run']),
        ],
      ),
    ),
    subtitle: 'After an update, without an outage',
    when: (access, place) => access.can('POST', '/cluster/ceph/restart-bulk', place),
  ),
];

AreaStep _service(String label, IconData icon, String verb, String kind, {String? confirm}) => AreaStep(
  label,
  icon,
  'POST',
  '/nodes/{node}/ceph/$verb',
  values: (j) => {'service': '$kind.${j.str('name', j.str('id'))}'},
  confirm: confirm == null ? null : (_) => confirm,
  destructive: confirm != null,
);

List<AreaStep> _daemon(String kind, String what) => [
  _service('Start', Ic.play, 'start', kind),
  _service('Restart', Ic.rotateCw, 'restart', kind, confirm: '$what is away for a moment. Do one after the other'),
  _service(
    'Stop',
    Ic.square,
    'stop',
    kind,
    confirm: '$what stops until you start it again. Ceph can stop working when too few are left',
  ),
];

(String, Tone) _up(J j) {
  final s = j.str('state', j.str('service') == '1' ? 'running' : '');
  return s.contains('active') ||
          s == 'running' ||
          s == 'leader' ||
          s == 'peon' ||
          flag(j, 'quorum') ||
          s.contains('standby')
      ? (s.isEmpty ? 'Running' : Fmt.state(s), Tone.success)
      : (s.isEmpty ? 'Stopped' : Fmt.state(s), Tone.danger);
}

/// Ceph on one node.
final cephNodeEntries = <Entry>[
  Area(
    'Monitors',
    Ic.eye,
    '/nodes/{node}/ceph/mon',
    item: '/nodes/{node}/ceph/mon/{monid}',
    idKey: 'name',
    reads: false,
    line: (j) => dots([j.str('host'), j.str('addr'), j.str('ceph_version_short')]),
    state: _up,
    create: const FormPlan(),
    createPath: '/nodes/{node}/ceph/mon/{monid}',
    createLabel: 'Add monitor',
    steps: _daemon('mon', 'The monitor'),
    children: [safetyEntry('mon', (p) => p['monid']!)],
    deleteText: (_) => 'Without a majority of monitors Ceph stops',
    typedDelete: true,
  ),
  Area(
    'Managers',
    Ic.briefcase,
    '/nodes/{node}/ceph/mgr',
    item: '/nodes/{node}/ceph/mgr/{id}',
    idKey: 'name',
    reads: false,
    line: (j) => dots([j.str('host'), j.str('addr'), j.str('ceph_version_short')]),
    state: _up,
    create: const FormPlan(),
    createPath: '/nodes/{node}/ceph/mgr/{id}',
    createLabel: 'Add manager',
    steps: _daemon('mgr', 'The manager'),
  ),
  PageEntry(
    'OSDs',
    Ic.hardDrive,
    (s, p) => OsdScreen(system: s, node: p['node']!),
    reads: '/nodes/{node}/ceph/osd',
  ),
  Area(
    'Pools',
    Ic.boxes,
    '/nodes/{node}/ceph/pool',
    item: '/nodes/{node}/ceph/pool/{name}',
    idKey: 'pool_name',
    reads: false,
    name: (j) => j.str('pool_name'),
    line: (j) => dots([
      '${j.str('size')} copies, at least ${j.str('min_size')}',
      '${Fmt.bytes(j.number('bytes_used'))} used (${Fmt.percent(j.number('percent_used') * 100)})',
      '${j.str('pg_num')} PGs',
    ]),
    create: const FormPlan(
      groups: [
        FormGroup('Pool', ['name', 'size', 'min_size', 'pg_autoscale_mode', 'pg_num', 'add_storages']),
      ],
    ),
    createLabel: 'Add pool',
    deletePlan: const FormPlan(),
    deleteText: (_) => 'Every guest disk in the pool is lost for good',
    typedDelete: true,
    empty: 'No pools',
  ),
  Area(
    'CephFS',
    Ic.folderTree,
    '/nodes/{node}/ceph/fs',
    item: '/nodes/{node}/ceph/fs/{name}',
    idKey: 'name',
    reads: false,
    line: (j) => dots(['Data ${j.str('data_pool')}', 'metadata ${j.str('metadata_pool')}']),
    create: const FormPlan(note: 'It needs a metadata server that waits'),
    createPath: '/nodes/{node}/ceph/fs/{name}',
    createLabel: 'Add file system',
    deletePlan: const FormPlan(),
    deleteText: (_) => 'With "Remove pools" every file in it is lost for good',
    typedDelete: true,
    empty: 'No file systems',
  ),
  Area(
    'Metadata servers',
    Ic.fileCog,
    '/nodes/{node}/ceph/mds',
    item: '/nodes/{node}/ceph/mds/{name}',
    idKey: 'name',
    reads: false,
    line: (j) => dots([j.str('host'), j.str('addr')]),
    state: _up,
    create: const FormPlan(),
    createPath: '/nodes/{node}/ceph/mds/{name}',
    createLabel: 'Add metadata server',
    steps: _daemon('mds', 'The metadata server'),
    children: [safetyEntry('mds', (p) => p['name']!)],
    empty: 'No metadata servers',
  ),
  PageEntry(
    'Configuration file',
    Ic.fileText,
    (s, p) =>
        NotesScreen(system: s, path: '/nodes/${p['node']}/ceph/cfg/raw', field: '', title: 'ceph.conf', verb: 'NONE'),
    reads: '/nodes/{node}/ceph/cfg/raw',
  ),
  PageEntry(
    'CRUSH map',
    Ic.map,
    (s, p) =>
        NotesScreen(system: s, path: '/nodes/${p['node']}/ceph/crush', field: '', title: 'CRUSH map', verb: 'NONE'),
    reads: '/nodes/{node}/ceph/crush',
  ),
  Area(
    'Configuration database',
    Ic.database,
    '/nodes/{node}/ceph/cfg/db',
    name: (j) => j.str('name'),
    line: (j) => dots([j.str('section'), j.str('value')]),
    empty: 'Nothing set',
  ),
  PageEntry(
    'Restart its OSDs',
    Ic.rotateCw,
    (s, p) => CallFormScreen(
      system: s,
      verb: 'POST',
      path: '/nodes/{node}/ceph/restart-bulk',
      place: p,
      title: 'Restart the OSDs of this node',
      submit: 'Restart them',
      plan: const FormPlan(
        note: 'One after the other, each only once Ceph says that the last one is back',
        groups: [
          FormGroup('What', ['service-type', 'only-outdated', 'dry-run']),
        ],
      ),
    ),
    subtitle: 'After an update, without an outage',
    when: (access, place) => access.can('POST', '/nodes/{node}/ceph/restart-bulk', place),
  ),
  PageEntry(
    'Log',
    Ic.scrollText,
    (s, p) => ServerTextScreen(
      system: s,
      path: '/nodes/${p['node']}/ceph/log',
      query: const {'limit': 1000},
      title: 'Ceph log',
    ),
    reads: '/nodes/{node}/ceph/log',
  ),
  PageEntry(
    'Install Ceph',
    Ic.download,
    (s, p) => NodeShell(
      system: s,
      title: 'Install Ceph',
      base: '/nodes/${Uri.encodeComponent(p['node']!)}',
      cmd: 'ceph_install',
    ),
    subtitle: 'Its installer in a terminal, for root@pam',
    reads: '/nodes/{node}/ceph/releases',
  ),
  PageEntry(
    'First configuration',
    Ic.settings2,
    (s, p) => CallFormScreen(
      system: s,
      verb: 'POST',
      path: '/nodes/{node}/ceph/init',
      place: p,
      title: 'First configuration of Ceph',
      submit: 'Write it',
      plan: const FormPlan(note: 'Once, after installing Ceph on the first node. Then add a monitor on it'),
    ),
    subtitle: 'Networks and number of copies',
    when: (access, place) => access.can('POST', '/nodes/{node}/ceph/init', place),
  ),
];
