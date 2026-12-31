import 'package:flutter/widgets.dart';

import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/widgets/status.dart';
import '../areas/api_browser.dart';
import '../areas/area.dart';
import '../forms/form_model.dart';
import '../proxmox/more_pages.dart';
import '../proxmox/rights_screen.dart';
import '../proxmox/shared_areas.dart';
import '../proxmox/tasks/task_screen.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../ui/notes_screen.dart';
import 'bulk_screen.dart';
import 'ceph_areas.dart';
import 'cluster_screen.dart';
import 'datacenter_pages.dart';

/// Everything under "Datacenter" in Proxmox VE's own interface, in its
/// order.

(String, Tone)? _pending(J j) => switch (j.str('state')) {
  'new' => ('New, not applied yet', Tone.warning),
  'changed' => ('Changed, not applied yet', Tone.warning),
  'deleted' => ('Removed, not applied yet', Tone.warning),
  _ => null,
};

final backupJobPlan = FormPlan(
  groups: const [
    FormGroup('What', ['all', 'vmid', 'exclude', 'pool']),
    FormGroup('When and where', ['schedule', 'storage', 'node', 'enabled']),
    FormGroup('How', ['mode', 'compress', 'prune-backups', 'repeat-missed', 'comment']),
    FormGroup('Notifications', ['notification-mode', 'mailto', 'mailnotification', 'notes-template'], open: false),
  ],
  hidden: const {'starttime', 'dow', 'maxfiles', 'quiet', 'stop', 'size'},
  tweaks: {
    'all': (f) => f.copyWith(label: 'Every guest', help: 'New guests are included by themselves'),
    'vmid': (f) => f.copyWith(label: 'These guests'),
    'exclude': (f) => f.copyWith(label: 'All but these guests', help: 'Together with "Every guest"'),
    'pool': (f) => f.copyWith(label: 'Every guest of this pool'),
    'node': (f) => f.copyWith(label: 'Only on this node'),
    'enabled': (f) => f.copyWith(label: 'On'),
    'mode': (f) => f.copyWith(
      optionLabels: const {
        'snapshot': 'Snapshot: keeps running',
        'suspend': 'Suspend: stops for a moment',
        'stop': 'Stop: off while it starts',
      },
    ),
    'compress': (f) => f.copyWith(
      optionLabels: const {'0': 'None', '1': 'LZO', 'gzip': 'GZIP', 'lzo': 'LZO', 'zstd': 'ZSTD: fast and good'},
    ),
    'prune-backups': (f) => f.copyWith(
      label: 'Backups to keep',
      help: 'Older ones beyond this are deleted after each run. Not set, the storage decides',
    ),
  },
);

final backupJobs = Area(
  'Backup jobs',
  Ic.calendarClock,
  '/cluster/backup',
  item: '/cluster/backup/{id}',
  name: (j) => j.str('comment').isNotEmpty
      ? first(j.str('comment'))
      : flag(j, 'all')
      ? 'Every guest'
      : j.str('pool').isNotEmpty
      ? 'Pool ${j.str('pool')}'
      : 'Guests ${j.str('vmid').replaceAll(',', ', ')}',
  line: (j) => dots([
    j.str('schedule', j.str('starttime')),
    'to ${j.str('storage', 'local')}',
    if (j.intOrNull('next-run') != null) 'next ${next(j, 'next-run')}',
  ]),
  state: (j) => onOff(j, enable: 'enabled'),
  preset: const {'schedule': '02:30', 'mode': 'snapshot', 'compress': 'zstd', 'enabled': true},
  create: backupJobPlan,
  createLabel: 'Add job',
  empty: 'No backup jobs yet',
  steps: [
    AreaStep.open('Run now', Ic.play, (system, place, j) => RunBackupJobScreen(system: system, job: j), primary: true),
    AreaStep.open(
      'Guests and disks in it',
      Ic.listTree,
      (system, place, j) => IncludedVolumesScreen(system: system, id: j.str('id')),
    ),
    AreaStep(
      'Turn on',
      Ic.power,
      'PUT',
      '/cluster/backup/{id}',
      values: (_) => const {'enabled': 1},
      when: (j) => !flag(j, 'enabled', true),
    ),
    AreaStep(
      'Turn off',
      Ic.powerOff,
      'PUT',
      '/cluster/backup/{id}',
      values: (_) => const {'enabled': 0},
      when: (j) => flag(j, 'enabled', true),
    ),
  ],
  deleteText: (_) => 'The job no longer runs. Backups it made stay where they are',
);

final notBackedUp = Area(
  'Guests in no backup job',
  Ic.shieldAlert,
  '/cluster/backup-info/not-backed-up',
  name: (j) => '${j.str('vmid')} ${j.str('name')}',
  line: (j) => j.str('type') == 'lxc' ? 'Container' : 'VM',
  empty: 'Every guest is in a backup job',
);

final replication = Area(
  'Replication',
  Ic.copy,
  '/cluster/replication',
  subtitle: 'Copies of guest disks on another node',
  name: (j) => 'Guest ${j.str('guest')} to ${j.str('target')}',
  line: (j) => dots([j.str('schedule', '*/15'), first(j.str('comment'))]),
  state: (j) => onOff(j, disable: 'disable'),
  preset: const {'type': 'local', 'schedule': '*/15'},
  create: const FormPlan(
    note: 'The ID is the guest and a number, like 100-0. It needs two nodes and disks on ZFS',
    groups: [
      FormGroup('Job', ['id', 'target', 'schedule', 'rate', 'comment', 'disable']),
    ],
    hidden: {'type', 'remove_job', 'source'},
  ),
  createLabel: 'Add job',
  empty: 'Nothing is replicated',
  deletePlan: const FormPlan(),
  deleteText: (_) => 'The copy on the other node is deleted too, unless you keep it',
);

final storageArea = Area(
  'Storage settings',
  Ic.hardDrive,
  '/storage',
  subtitle: 'Add, change and remove storages',
  line: (j) => dots([
    storageKinds[j.str('type')] ?? j.str('type'),
    j.str('content').replaceAll(',', ', '),
    j.str('path', j.str('server', j.str('pool', j.str('vgname')))),
  ]),
  state: (j) => onOff(j, disable: 'disable'),
  types: storageKinds,
  create: storagePlan,
  createLabel: 'Add storage',
  // A key the server made is only ever in this one answer.
  created: (a) => a is Map ? J.of(a).obj('config').strOrNull('encryption-key') : null,
  hidden: const {'encryption-key'},
  empty: 'No storages',
  deleteText: (j) => j.str('type') == 'pbs'
      ? 'Only the entry is removed: the backups stay on the server. An encryption key kept here is deleted with it, and '
            'without a copy of the key those backups can’t be read'
      : 'Only the entry is removed: the data stays where it is. Guests with disks on it no longer start',
  typedDelete: true,
);

const storageKinds = {
  'dir': 'Directory',
  'lvm': 'LVM',
  'lvmthin': 'LVM-Thin',
  'zfspool': 'ZFS',
  'btrfs': 'BTRFS',
  'nfs': 'NFS',
  'cifs': 'SMB/CIFS',
  'pbs': 'Proxmox Backup Server',
  'iscsi': 'iSCSI',
  'iscsidirect': 'iSCSI, direct',
  'cephfs': 'CephFS',
  'rbd': 'Ceph RBD',
  'zfs': 'ZFS over iSCSI',
  'nvmeof': 'NVMe over Fabrics',
  'esxi': 'ESXi, to import from',
};

final storagePlan = FormPlan(
  groups: const [
    FormGroup('Storage', [
      'storage', 'path', 'server', 'portal', 'monhost', 'export', 'share', 'datastore', 'namespace', 'username', //
      'password', 'fingerprint', 'domain', 'subdir', 'target', 'pool', 'vgname', 'thinpool', 'base', 'fs-name',
      'keyring', 'iscsiprovider', 'content',
    ]),
    FormGroup('Use', ['nodes', 'shared', 'disable', 'prune-backups', 'encryption-key'], open: false),
  ],
  tweaks: {
    'storage': (f) => f.copyWith(label: 'Name'),
    'content': (f) => f.copyWith(label: 'What it may hold'),
    'encryption-key': (f) => f.copyWith(
      help:
          '"autogen" makes a new key, which is shown once after saving. Keep a copy somewhere safe: without it the '
          'backups can’t be read',
    ),
  },
  pickers: {
    'export': (s) async => [
      for (final j in jList(await s.client.get('/nodes/localhost/scan/nfs', query: {'server': s['server']})))
        Choice(j.str('path'), detail: j.str('options')),
    ],
    'share': (s) async => [
      for (final j in jList(
        await s.client.get(
          '/nodes/localhost/scan/cifs',
          query: {
            'server': s['server'],
            'username': s.values['username'],
            'password': s.values['password'],
            'domain': s.values['domain'],
          },
        ),
      ))
        Choice(j.str('share'), detail: j.str('description')),
    ],
    'target': (s) async => [
      for (final j in jList(await s.client.get('/nodes/localhost/scan/iscsi', query: {'portal': s['portal']})))
        Choice(j.str('target'), detail: j.str('portal')),
    ],
    'datastore': (s) async => [
      for (final j in jList(
        await s.client.get(
          '/nodes/localhost/scan/pbs',
          query: {
            'server': s['server'], 'username': s.values['username'], 'password': s.values['password'], //
            'fingerprint': s.values['fingerprint'], 'port': s.values['port'],
          },
        ),
      ))
        Choice(j.str('store'), detail: j.str('comment')),
    ],
    'vgname': (s) async => [
      for (final j in jList(await s.client.get('/nodes/localhost/scan/lvm'))) Choice(j.str('vg')),
    ],
    'thinpool': (s) async => [
      for (final j in jList(await s.client.get('/nodes/localhost/scan/lvmthin', query: {'vg': s['vgname']})))
        Choice(j.str('lv')),
    ],
    'pool': (s) async => [
      if (s.values['type'] == 'zfspool')
        for (final j in jList(await s.client.get('/nodes/localhost/scan/zfs'))) Choice(j.str('pool')),
    ],
  },
);

final datacenterOptions = Area(
  'Options',
  Ic.settings2,
  '/cluster/options',
  single: true,
  subtitle: 'Settings of the whole cluster',
  edit: const FormPlan(
    groups: [
      FormGroup('Everyday', [
        'keyboard',
        'console',
        'email_from',
        'http_proxy',
        'mac_prefix',
        'next-id',
        'max_workers',
      ]),
      FormGroup('Moving and high availability', ['migration', 'replication', 'ha', 'crs', 'bwlimit'], open: false),
      FormGroup('Sign-in', ['webauthn', 'u2f', 'token-policy', 'consent-text'], open: false),
      FormGroup('Tags', ['tag-style', 'user-tag-access', 'registered-tags'], open: false),
      FormGroup('Notes', ['description', 'location'], open: false),
    ],
  ),
);

final users = Area(
  'Users',
  Ic.users,
  '/access/users',
  query: const {'full': 1},
  item: '/access/users/{userid}',
  line: (j) => dots(['${j.str('firstname')} ${j.str('lastname')}'.trim(), j.str('email'), first(j.str('comment'))]),
  state: (j) => flag(j, 'totp-locked') || j.integer('tfa-locked-until') > 0
      ? ('Two-factor locked', Tone.danger)
      : onOff(j, enable: 'enable'),
  hidden: const {'tokens'},
  create: FormPlan(
    note: 'Name and realm together, like ops@pve. Only the realm pve takes a password here',
    groups: const [
      FormGroup('User', ['userid', 'password', 'enable', 'expire']),
      FormGroup('Person', ['firstname', 'lastname', 'email', 'comment', 'groups']),
    ],
    hidden: const {'append'},
    tweaks: {
      'enable': (f) => f.copyWith(label: 'May sign in'),
      'expire': (f) => f.copyWith(help: 'Seconds since 1970, or 0 for never'),
    },
    pickers: {'userid': (_) async => const []},
  ),
  createLabel: 'Add user',
  steps: [
    AreaStep(
      'Set password',
      Ic.keyRound,
      'PUT',
      '/access/password',
      plan: const FormPlan(hidden: {'userid'}),
      values: (j) => {'userid': j.str('userid')},
      when: (j) => j.str('realm-type') == 'pve' || j.str('realm-type') == 'pam' || j.str('userid').endsWith('@pve'),
      done: 'Password changed',
    ),
    AreaStep(
      'Unlock two-factor',
      Ic.lockOpen,
      'PUT',
      '/access/users/{userid}/unlock-tfa',
      confirm: (_) =>
          'Too many wrong codes lock an account. If the person didn’t type them, somebody knows the password',
      when: (j) => flag(j, 'totp-locked') || j.integer('tfa-locked-until') > 0,
    ),
  ],
  children: [
    Area(
      'API tokens',
      Ic.key,
      '/access/users/{userid}/token',
      item: '/access/users/{userid}/token/{tokenid}',
      line: (j) => dots([
        flag(j, 'privsep', true) ? 'Its own permissions' : 'Everything the user may do',
        if (j.integer('expire') > 0) 'ends ${when(j, 'expire')}',
        first(j.str('comment')),
      ]),
      create: const FormPlan(),
      createPath: '/access/users/{userid}/token/{tokenid}',
      createLabel: 'Add token',
      created: _tokenAnswer,
      steps: [
        AreaStep(
          'New secret',
          Ic.refreshCw,
          'PUT',
          '/access/users/{userid}/token/{tokenid}',
          values: (_) => const {'regenerate': 1},
          confirm: (_) => 'The old secret stops working at once, everywhere it is used',
          destructive: true,
          answer: _tokenAnswer,
        ),
      ],
      empty: 'No tokens',
      deleteText: (_) => 'Whatever signs in with this token stops working at once',
    ),
    twoFactor,
    PageEntry(
      'What this user may do',
      Ic.listChecks,
      (s, p) => RightsScreen(system: s, who: p['userid']!, field: 'userid'),
    ),
  ],
  deleteText: (j) =>
      '${j.str('userid')} loses its tokens, second factors, groups and permissions, and can’t sign in any more',
  typedDelete: true,
);

String? _tokenAnswer(Object? a) {
  final j = J.of(a);
  final id = j.str('full-tokenid', j.str('tokenid')), value = j.str('value', j.str('secret'));
  return value.isEmpty ? null : [if (id.isNotEmpty) id, value].join('\n');
}

final permissionSteps = <AreaStep>[
  AreaStep(
    'Remove',
    Ic.trash2,
    'PUT',
    '/access/acl',
    values: (j) => {
      'path': j.str('path'),
      'roles': j.str('roleid'),
      switch (j.str('type')) {
        'group' => 'groups',
        'token' => 'tokens',
        _ => 'users',
      }: j.str(
        'ugid',
      ),
      'delete': 1,
    },
    confirm: (j) =>
        '${j.str('ugid')} loses ${j.str('roleid')} on ${j.str('path')} at once. If that is your own, you can lock yourself out',
    destructive: true,
  ),
];

final permissions = Area(
  'Permissions',
  Ic.shieldCheck,
  '/access/acl',
  subtitle: 'Who may do what, and where',
  name: (j) => '${j.str('ugid')}: ${j.str('roleid')}',
  line: (j) => dots(['On ${j.str('path')}', if (flag(j, 'propagate')) 'and everything below']),
  order: (a, b) => '${a.str('path')} ${a.str('ugid')}'.compareTo('${b.str('path')} ${b.str('ugid')}'),
  empty: 'No permissions',
  tools: [
    AreaStep(
      'Add permission',
      Ic.plus,
      'PUT',
      '/access/acl',
      plan: const FormPlan(
        groups: [
          FormGroup('Permission', ['path', 'users', 'groups', 'tokens', 'roles', 'propagate']),
        ],
        hidden: {'delete'},
        note: 'A path is a place like /, /vms/100, /storage/local or /nodes/pve',
      ),
      preset: (_) => const {'path': '/', 'propagate': true},
      submit: 'Add',
    ),
  ],
  steps: permissionSteps,
);

final pools = Area(
  'Pools',
  Ic.boxes,
  '/pools',
  item: '/pools',
  idKey: 'poolid',
  reads: false,
  name: (j) => j.str('poolid'),
  line: (j) => first(j.str('comment')),
  create: const FormPlan(),
  createLabel: 'Add pool',
  empty: 'No pools',
  open: (system, place, j) => PoolScreen(system: system, pool: j.str('poolid')),
);

final realms = Area(
  'Realms',
  Ic.doorOpen,
  '/access/domains',
  subtitle: 'Where accounts come from: PAM, LDAP, OpenID',
  item: '/access/domains/{realm}',
  line: (j) => dots([j.str('type'), first(j.str('comment')), if (j.str('tfa').isNotEmpty) 'needs a second factor']),
  state: (j) => flag(j, 'default') ? ('Default', Tone.success) : null,
  types: const {'ldap': 'LDAP', 'ad': 'Active Directory', 'openid': 'OpenID Connect'},
  create: const FormPlan(
    groups: [
      FormGroup('Realm', [
        'realm', 'server1', 'server2', 'port', 'mode', 'verify', 'domain', 'base_dn', 'user_attr', 'bind_dn', //
        'password', 'issuer-url', 'client-id', 'client-key', 'autocreate', 'username-claim',
      ]),
      FormGroup('About it', ['default', 'comment', 'tfa']),
    ],
  ),
  createLabel: 'Add realm',
  steps: [
    AreaStep(
      'Sync users',
      Ic.refreshCw,
      'POST',
      '/access/domains/{realm}/sync',
      plan: const FormPlan(
        note: 'Turn on "Dry run" first: the task’s log then says what would change, and nothing does',
      ),
      preset: (_) => const {'dry-run': true, 'scope': 'both'},
      when: (j) => j.str('type') == 'ldap' || j.str('type') == 'ad',
      primary: true,
    ),
  ],
  deleteText: (_) => 'Users of this realm stay in the list but can’t sign in any more',
  typedDelete: true,
);

final haResources = Area(
  'Guests',
  Ic.heartPulse,
  '/cluster/ha/resources',
  subtitle: 'What is started again after a failure',
  line: (j) => dots(['Should be ${j.str('state', 'started')}', first(j.str('comment'))]),
  create: FormPlan(
    note: 'Setting a guest to "stopped" or "disabled" shuts it down',
    tweaks: {'sid': (f) => f.copyWith(label: 'Guest', hint: 'vm:100')},
    hidden: const {'group', 'type'},
  ),
  preset: const {'state': 'started'},
  createLabel: 'Add guest',
  empty: 'No guest is watched',
  steps: [
    AreaStep('Migrate', Ic.arrowRightLeft, 'POST', '/cluster/ha/resources/{sid}/migrate', plan: const FormPlan()),
    AreaStep(
      'Relocate',
      Ic.move,
      'POST',
      '/cluster/ha/resources/{sid}/relocate',
      plan: const FormPlan(note: 'The guest is stopped here and started there'),
    ),
  ],
  deletePlan: const FormPlan(),
  deleteText: (_) => 'The guest keeps running and is no longer started again by itself after a failure',
);

final haStatus = Area(
  'Status',
  Ic.activity,
  '/cluster/ha/status/current',
  name: (j) => dots([j.str('type'), j.str('sid', j.str('node'))]),
  line: (j) => j.str('status'),
  edits: false,
  deletes: false,
  empty: 'Nothing to show',
  tools: [
    AreaStep(
      'Arm high availability',
      Ic.shieldCheck,
      'POST',
      '/cluster/ha/status/arm-ha',
      confirm: (_) => 'Guests are watched and started again after a failure from now on',
    ),
    AreaStep(
      'Disarm high availability',
      Ic.shieldOff,
      'POST',
      '/cluster/ha/status/disarm-ha',
      plan: const FormPlan(note: 'While it is disarmed nothing is started again after a failure'),
      confirm: (_) => 'No guest of the whole cluster is recovered after a failure until you arm it again',
      destructive: true,
    ),
  ],
);

/// SDN lists show what is saved but not applied yet, too.
Area _sdn(
  String title,
  IconData icon,
  String path, {
  required String empty,
  required String label,
  String? subtitle,
  String Function(J)? line,
  String Function(J)? name,
  Map<String, String> types = const {},
  List<Entry> children = const [],
  FormPlan create = const FormPlan(hidden: {'lock-token'}),
  String? item,
  String? idKey,
  Map<String, Object?> preset = const {},
  bool pending = true,
  Place Function(J)? placeOf,
  List<AreaStep> steps = const [],
}) => Area(
  title,
  icon,
  path,
  subtitle: subtitle,
  query: pending ? const {'pending': 1} : const {},
  item: item,
  idKey: idKey,
  line: line,
  name: name,
  placeOf: placeOf,
  steps: steps,
  state: _pending,
  types: types,
  children: children,
  create: create,
  createLabel: label,
  empty: empty,
  preset: preset,
  tools: [
    AreaStep(
      'Apply changes',
      Ic.circleCheck,
      'PUT',
      '/cluster/sdn',
      confirm: (_) =>
          'The network of every node is loaded again with the changes, those that wait on the nodes included. A mistake can '
          'cut the connection to them',
    ),
    AreaStep(
      'Drop all changes',
      Ic.undo2,
      'POST',
      '/cluster/sdn/rollback',
      confirm: (_) => 'Every change that waits is lost, also those of others',
      destructive: true,
    ),
  ],
);

final sdnZones = _sdn(
  'Zones',
  Ic.globe,
  '/cluster/sdn/zones',
  label: 'Add zone',
  empty: 'No zones',
  line: (j) => dots([j.str('type'), if (j.str('nodes').isNotEmpty) 'on ${j.str('nodes')}', j.str('ipam')]),
  types: const {'simple': 'Simple', 'vlan': 'VLAN', 'qinq': 'QinQ', 'vxlan': 'VXLAN', 'evpn': 'EVPN'},
  children: [zoneState('zone')],
);

final sdnVnets = _sdn(
  'VNets',
  Ic.network,
  '/cluster/sdn/vnets',
  label: 'Add VNet',
  empty: 'No VNets',
  line: (j) => dots(['Zone ${j.str('zone')}', if (j.str('tag').isNotEmpty) 'tag ${j.str('tag')}', j.str('alias')]),
  steps: [
    AreaStep(
      'Reserve an address',
      Ic.plus,
      'POST',
      '/cluster/sdn/vnets/{vnet}/ips',
      plan: const FormPlan(hidden: {'zone'}, note: 'The guest with this hardware address always gets it'),
      values: (j) => {'zone': j.str('zone')},
      submit: 'Reserve it',
    ),
  ],
  children: [
    _sdn(
      'Subnets',
      Ic.split,
      '/cluster/sdn/vnets/{vnet}/subnets',
      label: 'Add subnet',
      empty: 'No subnets',
      name: (j) => j.str('cidr', j.str('subnet')),
      line: (j) => dots([if (j.str('gateway').isNotEmpty) 'gateway ${j.str('gateway')}', if (flag(j, 'snat')) 'SNAT']),
      preset: const {'type': 'subnet'},
    ),
    firewallRules('/cluster/sdn/vnets/{vnet}/firewall/rules', title: 'Firewall rules'),
    const Area('Firewall options', Ic.settings2, '/cluster/sdn/vnets/{vnet}/firewall/options', single: true),
    vnetState,
  ],
);

final sdnGroup = <Entry>[
  sdnZones,
  sdnVnets,
  _sdn(
    'Controllers',
    Ic.route,
    '/cluster/sdn/controllers',
    label: 'Add controller',
    empty: 'No controllers',
    line: (j) => dots([j.str('type'), if (j.str('asn').isNotEmpty) 'ASN ${j.str('asn')}', j.str('node')]),
    types: const {'evpn': 'EVPN', 'bgp': 'BGP', 'isis': 'IS-IS', 'faucet': 'Faucet'},
  ),
  _sdn(
    'IPAM',
    Ic.listOrdered,
    '/cluster/sdn/ipams',
    label: 'Add IPAM',
    empty: 'No IPAM',
    pending: false,
    line: (j) => dots([j.str('type'), j.str('url')]),
    types: const {'netbox': 'NetBox', 'phpipam': 'phpIPAM', 'pve': 'Built in'},
  ),
  _sdn(
    'DNS',
    Ic.globe,
    '/cluster/sdn/dns',
    label: 'Add DNS server',
    empty: 'No DNS servers',
    pending: false,
    line: (j) => dots([j.str('type'), j.str('url')]),
    types: const {'powerdns': 'PowerDNS'},
  ),
  Area(
    'Address leases',
    Ic.listTree,
    '/cluster/sdn/ipams/pve/status',
    subtitle: 'Addresses handed out by DHCP',
    name: (j) => j.str('ip'),
    line: (j) =>
        dots([j.str('hostname'), j.str('mac'), if (j.str('vmid').isNotEmpty) 'guest ${j.str('vmid')}', j.str('vnet')]),
    empty: 'No addresses handed out',
    placeOf: (j) => {'vnet': j.str('vnet')},
    steps: [
      AreaStep(
        'Change the address',
        Ic.pencil,
        'PUT',
        '/cluster/sdn/vnets/{vnet}/ips',
        when: (j) => !flag(j, 'gateway') && j.str('vnet').isNotEmpty,
        plan: const FormPlan(hidden: {'zone', 'mac', 'vmid'}),
        preset: (j) => {'ip': j.str('ip')},
        values: (j) => {'zone': j.str('zone'), 'mac': j.str('mac'), if (j.has('vmid')) 'vmid': j.str('vmid')},
        submit: 'Change it',
      ),
      AreaStep(
        'Remove',
        Ic.trash2,
        'DELETE',
        '/cluster/sdn/vnets/{vnet}/ips',
        when: (j) => !flag(j, 'gateway') && j.str('vnet').isNotEmpty,
        values: (j) => {'zone': j.str('zone'), 'ip': j.str('ip'), 'mac': j.str('mac')},
        confirm: (_) => 'The guest gets another address when it asks again',
        destructive: true,
      ),
    ],
  ),
  _sdn(
    'Fabrics',
    Ic.waypoints,
    '/cluster/sdn/fabrics/fabric',
    label: 'Add fabric',
    empty: 'No fabrics',
    line: (j) => dots([j.str('protocol'), j.str('ip_prefix'), j.str('ip6_prefix')]),
    children: [
      _sdn(
        'Nodes',
        Ic.server,
        '/cluster/sdn/fabrics/node/{id}',
        item: '/cluster/sdn/fabrics/node/{id}/{node_id}',
        idKey: 'node_id',
        name: (j) => j.str('node_id'),
        line: (j) => dots([j.str('ip'), j.str('ip6')]),
        label: 'Add node',
        empty: 'No nodes',
      ),
      fabricState,
    ],
  ),
  _sdn(
    'Route maps',
    Ic.map,
    '/cluster/sdn/route-maps/entries',
    item: '/cluster/sdn/route-maps/entries/{route-map-id}/entry/{order}',
    label: 'Add entry',
    empty: 'No route maps',
    name: (j) => '${j.str('route-map-id')} ${j.str('order')}',
    placeOf: (j) => {'route-map-id': j.str('route-map-id'), 'order': j.str('order')},
    line: (j) => j.str('action'),
  ),
  _sdn(
    'Prefix lists',
    Ic.list,
    '/cluster/sdn/prefix-lists',
    label: 'Add list',
    empty: 'No prefix lists',
    children: [
      _sdn(
        'Entries',
        Ic.list,
        '/cluster/sdn/prefix-lists/{id}/entries',
        label: 'Add entry',
        empty: 'No entries',
        idKey: 'seq',
        name: (j) => '${j.str('seq')} ${j.str('action')} ${j.str('prefix')}',
      ),
    ],
  ),
  PageEntry('Changes that wait', Ic.fileDiff, (s, p) => SdnDryRunScreen(system: s), reads: '/cluster/sdn/dry-run'),
];

final metricServers = Area(
  'Metric servers',
  Ic.chartLine,
  '/cluster/metrics/server',
  subtitle: 'Send figures to Graphite, InfluxDB or OpenTelemetry',
  item: '/cluster/metrics/server/{id}',
  createPath: '/cluster/metrics/server/{id}',
  line: (j) => dots([j.str('type'), '${j.str('server')}:${j.str('port')}']),
  state: (j) => onOff(j, disable: 'disable'),
  types: const {'influxdb': 'InfluxDB', 'graphite': 'Graphite', 'opentelemetry': 'OpenTelemetry'},
  create: const FormPlan(
    groups: [
      FormGroup('Server', [
        'id',
        'server',
        'port',
        'influxdbproto',
        'proto',
        'path',
        'organization',
        'bucket',
        'token',
      ]),
    ],
  ),
  createLabel: 'Add server',
  empty: 'Figures aren’t sent anywhere',
);

List<Entry> mappings = [
  _mapping('PCI devices', Ic.cpu, '/cluster/mapping/pci'),
  _mapping('USB devices', Ic.usb, '/cluster/mapping/usb'),
  _mapping('Directories', Ic.folder, '/cluster/mapping/dir'),
  Area(
    'Own CPU models',
    Ic.cpu,
    '/cluster/qemu/custom-cpu-models',
    line: (j) => dots(['Reports ${j.str('reported-model')}', j.str('flags')]),
    create: const FormPlan(),
    createLabel: 'Add model',
    empty: 'No own models',
    deleteText: (_) => 'VMs that use this model no longer start',
  ),
];

Area _mapping(String title, IconData icon, String path) => Area(
  title,
  icon,
  path,
  line: (j) => dots([
    for (final m in j.strs('map')) RegExp('node=([^,]+)').firstMatch(m)?[1],
    first(j.str('description', j.str('comment'))),
  ]),
  create: const FormPlan(),
  createLabel: 'Add mapping',
  empty: 'Nothing mapped',
  deleteText: (_) => 'Guests that use it no longer start',
);

final datacenterGroups = <(String, List<Entry>)>[
  (
    'Overview',
    [
      PageEntry('Tasks', Ic.listChecks, (s, p) => TaskListScreen(system: s, path: '/cluster/tasks', canFilter: false)),
      PageEntry('Cluster log', Ic.scrollText, (s, p) => ClusterLogScreen(system: s), reads: '/cluster/log'),
      PageEntry(
        'Notes',
        Ic.notebookPen,
        (s, p) => NotesScreen(system: s, path: '/cluster/options'),
        reads: '/cluster/options',
      ),
      PageEntry(
        'Cluster',
        Ic.waypoints,
        (s, p) => ClusterScreen(system: s),
        reads: '/cluster/config',
        subtitle: 'Create or join a cluster, its nodes and links',
      ),
      datacenterOptions,
      PageEntry(
        'Bulk actions',
        Ic.layers,
        (s, p) => BulkScreen(system: s),
        subtitle: 'Start, shut down, suspend or migrate many guests',
      ),
    ],
  ),
  ('Storage and backup', [storageArea, backupJobs, notBackedUp, replication, _sanArea, _multipath]),
  (
    'Permissions',
    [
      permissions,
      users,
      Area(
        'Groups',
        Ic.usersRound,
        '/access/groups',
        line: (j) => dots([first(j.str('comment')), j.str('users').replaceAll(',', ', ')]),
        create: const FormPlan(),
        createLabel: 'Add group',
        empty: 'No groups',
        deleteText: (_) => 'Its members stay, and lose what the group allowed them',
      ),
      pools,
      roles(editable: true),
      realms,
      Area(
        'Realm sync jobs',
        Ic.calendarSync,
        '/cluster/jobs/realm-sync',
        createPath: '/cluster/jobs/realm-sync/{id}',
        item: '/cluster/jobs/realm-sync/{id}',
        name: (j) => 'Realm ${j.str('realm')}',
        line: (j) => dots([j.str('schedule'), if (j.intOrNull('next-run') != null) 'next ${next(j, 'next-run')}']),
        state: (j) => onOff(j, enable: 'enabled'),
        create: const FormPlan(),
        createLabel: 'Add job',
        empty: 'No jobs',
        placeOf: (j) => {'realm': j.str('realm')},
        steps: [
          AreaStep(
            'Run now',
            Ic.play,
            'POST',
            '/access/domains/{realm}/sync',
            values: (j) => {
              for (final k in const ['scope', 'enable-new', 'remove-vanished'])
                if (j.has(k)) k: j[k],
            },
            confirm: (_) => 'Users and groups are read from the realm and changed here as the job says',
          ),
        ],
      ),
    ],
  ),
  (
    'High availability',
    [
      haStatus,
      haResources,
      Area(
        'Rules',
        Ic.magnet,
        '/cluster/ha/rules',
        subtitle: 'Which guests stay together, apart or on which nodes',
        name: (j) => j.str('rule'),
        line: (j) => dots([j.str('type'), j.str('affinity'), j.str('resources'), j.str('nodes')]),
        state: (j) => j.obj('errors').raw.isNotEmpty ? ('Has an error', Tone.danger) : onOff(j, disable: 'disable'),
        types: const {'node-affinity': 'Guests and nodes', 'resource-affinity': 'Guests and guests'},
        create: const FormPlan(),
        createLabel: 'Add rule',
        empty: 'No rules',
      ),
      Area(
        'Groups',
        Ic.server,
        '/cluster/ha/groups',
        subtitle: 'From before version 9, which has rules instead',
        item: '/cluster/ha/groups/{group}',
        line: (j) => dots([j.str('nodes'), first(j.str('comment'))]),
        create: const FormPlan(),
        createLabel: 'Add group',
        empty: 'No groups',
      ),
    ],
  ),
  (
    'Firewall',
    [
      firewallRules('/cluster/firewall/rules'),
      Area(
        'Security groups',
        Ic.shieldHalf,
        '/cluster/firewall/groups',
        item: '/cluster/firewall/groups/{group}',
        subtitle: 'Rules to use on many guests',
        reads: false,
        edits: false,
        line: (j) => first(j.str('comment')),
        create: const FormPlan(hidden: {'rename'}),
        createLabel: 'Add group',
        empty: 'No groups',
        steps: [renameStep('/cluster/firewall/groups', 'group')],
        children: [firewallRules('/cluster/firewall/groups/{group}', item: '/cluster/firewall/groups/{group}/{pos}')],
        deleteText: (_) => 'Guests that use the group lose its rules',
      ),
      firewallAliases('/cluster/firewall'),
      firewallSets('/cluster/firewall'),
      const Area(
        'Firewall options',
        Ic.settings2,
        '/cluster/firewall/options',
        single: true,
        note:
            'Turning the firewall on blocks everything that no rule allows. Allow your own way in first, or you are locked out',
      ),
    ],
  ),
  ('Software-defined network', sdnGroup),
  ('Ceph', cephClusterEntries),
  ('Certificates', [acmeAccounts('/cluster/acme'), acmePlugins('/cluster/acme')]),
  ('Notifications', [notificationTargets('/cluster/notifications'), notificationMatchers('/cluster/notifications')]),
  ('Devices for guests', mappings),
  ('Figures', [metricServers]),
  (
    'Everything else',
    [
      PageEntry(
        'All functions',
        Ic.braces,
        (s, p) => ApiBrowserScreen(system: s, place: p),
        subtitle: 'Each function this server has, with its own form',
      ),
    ],
  ),
];

const _sanArea = Area(
  'SAN',
  Ic.databaseZap,
  '/cluster/san/status',
  single: true,
  subtitle: 'Shared drives over iSCSI, Fibre Channel or NVMe',
  edits: false,
);

final _multipath = Area(
  'Multipath',
  Ic.gitFork,
  '/cluster/multipath/wwid',
  create: const FormPlan(),
  createLabel: 'Add drive',
  empty: 'No multipath drives',
  line: (j) => dots([j.str('alias'), j.str('nodes')]),
  children: const [],
);
