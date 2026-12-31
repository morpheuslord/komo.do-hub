import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../forms/field_spec.dart';
import '../forms/form_model.dart';
import 'proxmox_client.dart';

/// What can be picked for a setting of a Proxmox product, found by what the
/// API says the setting names.
Picker? proxmoxPicker(ProxmoxProduct product, FieldSpec f) {
  final format = f.format.endsWith('-list') ? f.format.substring(0, f.format.length - 5) : f.format;
  final byFormat = switch (product) {
    ProxmoxProduct.pve => _pveFormats[format],
    _ => null,
  };
  if (byFormat != null) return byFormat;
  return switch (product) {
    ProxmoxProduct.pve => _pveNames[f.name],
    ProxmoxProduct.pbs => _pbsNames[f.name],
    ProxmoxProduct.pdm => _pdmNames[f.name],
  };
}

Future<List<Choice>> _list(
  PickScope s,
  String path,
  String key, {
  String Function(J j)? label,
  String Function(J j)? detail,
  Map<String, Object?> query = const {},
  bool Function(J j)? keep,
}) async {
  final got = jList(await s.client.get(path, query: query));
  return [
    for (final j in got)
      if (j.str(key).isNotEmpty && (keep?.call(j) ?? true))
        Choice(j.str(key), label: label?.call(j), detail: detail?.call(j)),
  ];
}

/// The node a form is about, or the one that answers.
String _node(PickScope s) => Uri.encodeComponent(s['node'] ?? 'localhost');

/// Common times for a job, next to typing one.
Future<List<Choice>> pickSchedule(PickScope _) async => const [
  Choice('*/15', label: 'Every 15 minutes'),
  Choice('*/30', label: 'Every 30 minutes'),
  Choice('hourly', label: 'Every hour'),
  Choice('*/2:00', label: 'Every two hours'),
  Choice('daily', label: 'Every day at midnight'),
  Choice('02:30', label: 'Every day at 02:30'),
  Choice('21:00', label: 'Every day at 21:00'),
  Choice('mon..fri 00:00', label: 'Monday to Friday at midnight'),
  Choice('mon..fri 7..18:00/15', label: 'Monday to Friday, 7 to 19, every 15 minutes'),
  Choice('sat 18:15', label: 'Saturday at 18:15'),
  Choice('sun 01:00', label: 'Sunday at 01:00'),
  Choice('monthly', label: 'First day of the month'),
  Choice('sat *-1..7 15:00', label: 'First Saturday of the month at 15:00'),
  Choice('yearly', label: 'First day of the year'),
];

Future<List<Choice>> _nodes(PickScope s) =>
    _list(s, '/nodes', 'node', detail: (j) => j.str('status') == 'online' ? 'Online' : 'Offline');

Future<List<Choice>> _guests(PickScope s) => _list(
  s,
  '/cluster/resources',
  'vmid',
  query: {'type': 'vm'},
  label: (j) => '${j.str('vmid')} ${j.str('name')}',
  detail: (j) => '${j.str('type') == 'lxc' ? 'Container' : 'VM'} on ${j.str('node')}, ${j.str('status')}',
);

Future<List<Choice>> _storages(PickScope s, {String? content}) async {
  final node = s['node'];
  if (node == null) {
    return _list(s, '/storage', 'storage', detail: (j) => '${j.str('type')}: ${j.str('content')}');
  }
  return _list(
    s,
    '/nodes/${Uri.encodeComponent(node)}/storage',
    'storage',
    query: {'content': ?content, 'enabled': 1},
    detail: (j) => '${j.str('type')}, ${Fmt.bytes(j.number('avail'))} free of ${Fmt.bytes(j.number('total'))}',
  );
}

/// Volumes on the storages of a node that hold [content], like ISO images.
Picker pickVolume(List<String> content) => (s) async {
  final node = _node(s), out = <Choice>[];
  for (final c in content) {
    final storages = jList(await s.client.get('/nodes/$node/storage', query: {'content': c, 'enabled': 1}));
    for (final st in storages) {
      if (st.integer('active', 1) == 0) continue;
      final volumes = jList(
        await s.client.get(
          '/nodes/$node/storage/${Uri.encodeComponent(st.str('storage'))}/content',
          query: {'content': c},
        ),
      );
      out.addAll([
        for (final v in volumes)
          Choice(
            v.str('volid'),
            label: v.str('volid').split('/').last,
            detail: '${st.str('storage')}, ${Fmt.bytes(v.number('size'))}',
          ),
      ]);
    }
  }
  return out;
};

Picker pickStorage(String content) =>
    (s) => _storages(s, content: content);

/// `storage:size` for a new disk, from the storages that can hold one.
Picker pickNewDisk(String content, {String size = '32'}) =>
    (s) async => [
      for (final c in await _storages(s, content: content))
        Choice('${c.value}:$size', label: c.label, detail: '$size GiB. ${c.detail}'),
    ];

Picker _bridges(String type) =>
    (s) => _list(
      s,
      '/nodes/${_node(s)}/network',
      'iface',
      query: {'type': type},
      detail: (j) => [j.str('type'), j.str('cidr'), j.str('comments').trim()].where((t) => t.isNotEmpty).join(', '),
    );

final _pveFormats = <String, Picker>{
  'pve-node': _nodes,
  'pve-ha-node': _nodes,
  'pve-vmid': _guests,
  'pve-ha-resource-or-vm-id': (s) async => [
    for (final j in jList(await s.client.get('/cluster/resources', query: {'type': 'vm'})))
      Choice(
        '${j.str('type') == 'lxc' ? 'ct' : 'vm'}:${j.str('vmid')}',
        label: '${j.str('vmid')} ${j.str('name')}',
        detail: 'On ${j.str('node')}',
      ),
  ],
  'pve-storage-id': _storages,
  'pve-bridge-id': _bridges('any_bridge'),
  'pve-iface': _bridges(''),
  'pve-poolid': (s) => _list(s, '/pools', 'poolid', detail: (j) => j.str('comment')),
  'pve-userid': (s) => _list(s, '/access/users', 'userid', detail: (j) => j.str('comment')),
  'pve-tokenid': (s) async => [
    for (final u in jList(await s.client.get('/access/users', query: {'full': 1})))
      for (final t in u.objs('tokens')) Choice('${u.str('userid')}!${t.str('tokenid')}', detail: t.str('comment')),
  ],
  'pve-groupid': (s) => _list(s, '/access/groups', 'groupid', detail: (j) => j.str('comment')),
  'pve-roleid': (s) => _list(s, '/access/roles', 'roleid', detail: (j) => j.str('privs').replaceAll(',', ', ')),
  'pve-realm': (s) => _list(s, '/access/domains', 'realm', detail: (j) => j.str('comment')),
  'pve-priv': (s) async => [
    for (final k in J.of(await s.client.get('/access/roles/Administrator')).raw.keys.toList()..sort()) Choice(k),
  ],
  'pve-calendar-event': pickSchedule,
  'pve-day-of-week': (_) async => const [
    Choice('mon'), Choice('tue'), Choice('wed'), Choice('thu'), Choice('fri'), Choice('sat'), Choice('sun'), //
  ],
  'pve-sdn-zone-id': (s) => _list(s, '/cluster/sdn/zones', 'zone', detail: (j) => j.str('type')),
  'pve-sdn-vnet-id': (s) => _list(s, '/cluster/sdn/vnets', 'vnet', detail: (j) => j.str('zone')),
  'pve-sdn-fabric-id': (s) => _list(s, '/cluster/sdn/fabrics/fabric', 'id', detail: (j) => j.str('protocol')),
  'pve-sdn-route-map-id': (s) async => [
    for (final id in {
      for (final j in jList(await s.client.get('/cluster/sdn/route-maps/entries'))) j.str('route-map-id'),
    })
      Choice(id),
  ],
  'pve-sdn-prefix-list-id': (s) => _list(s, '/cluster/sdn/prefix-lists', 'id'),
  'pve-hotplug-features': (_) async => const [
    Choice('disk', label: 'Disks'),
    Choice('network', label: 'Network cards'),
    Choice('usb', label: 'USB devices'),
    Choice('memory', label: 'Memory'),
    Choice('cpu', label: 'CPUs'),
    Choice('cloudinit', label: 'Cloud-init'),
  ],
  'pve-storage-content': (_) async => const [
    Choice('images', label: 'VM disks'),
    Choice('rootdir', label: 'Container disks'),
    Choice('iso', label: 'ISO images'),
    Choice('vztmpl', label: 'Container templates'),
    Choice('backup', label: 'Backups'),
    Choice('snippets', label: 'Snippets'),
    Choice('import', label: 'Images to import'),
  ],
  'pve-fw-addr-spec': (s) async {
    final node = s.place['node'], vmid = s.place['vmid'], kind = s.place['kind'] ?? 'qemu';
    final path = vmid != null && node != null ? '/nodes/$node/$kind/$vmid/firewall/refs' : '/cluster/firewall/refs';
    return [
      for (final j in jList(await s.client.get(path)))
        Choice(
          j.str('type') == 'ipset'
              ? '+${j.str('scope').isEmpty ? '' : '${j.str('scope')}/'}${j.str('name')}'
              : '${j.str('scope').isEmpty ? '' : '${j.str('scope')}/'}${j.str('name')}',
          label: j.str('name'),
          detail: '${j.str('type') == 'ipset' ? 'IP set' : 'Alias'} ${j.str('comment')}',
        ),
    ];
  },
  'pve-fw-protocol-spec': (_) async => const [
    Choice('tcp'), Choice('udp'), Choice('icmp'), Choice('ipv6-icmp'), Choice('igmp'), Choice('esp'), Choice('gre'), //
    Choice('sctp'), Choice('ospf'), Choice('vrrp'),
  ],
  'pve-ct-timezone': (_) async => const [Choice('host', label: 'The same as the host')],
};

/// What a rule for messages can look at, as the servers list it.
Picker _matchField(String base) =>
    (s) async => [
      for (final j in jList(await s.client.get('$base/matcher-field-values')))
        Choice(
          'exact:${j.str('field')}=${j.str('value')}',
          label: '${j.str('field')} is ${j.str('value')}',
          detail: j.str('comment'),
        ),
    ];

final _pveNames = <String, Picker>{
  'match-field': _matchField('/cluster/notifications'),
  'arch': (_) async => const [Choice('x86_64'), Choice('aarch64')],
  'macro': (s) => _list(s, '/cluster/firewall/macros', 'macro', detail: (j) => j.str('descr')),
  'cputype': (s) => _list(
    s,
    '/nodes/${_node(s)}/capabilities/qemu/cpu',
    'name',
    detail: (j) => j.integer('custom') == 1 ? 'Made here' : j.str('vendor'),
  ),
  'machine': (s) => _list(s, '/nodes/${_node(s)}/capabilities/qemu/machines', 'id', detail: (j) => j.str('type')),
  'type': (s) => _list(s, '/nodes/${_node(s)}/capabilities/qemu/machines', 'id', detail: (j) => j.str('type')),
  'ostemplate': pickVolume(const ['vztmpl', 'backup']),
  'archive': pickVolume(const ['backup']),
  'import-from': pickVolume(const ['import', 'images']),
  'disk': _disks,
  'device': _disks,
  'devices': _disks,
  'dev': _disks,
  'db_dev': _disks,
  'wal_dev': _disks,
  'account': (s) => _list(s, '/cluster/acme/account', 'name'),
  'plugin': (s) => _list(s, '/cluster/acme/plugins', 'plugin'),
  'timezone': _zones,
  'target': _nodes,
  'ipam': (s) => _list(s, '/cluster/sdn/ipams', 'ipam', detail: (j) => j.str('type')),
  'dns': (s) => _list(s, '/cluster/sdn/dns', 'dns', detail: (j) => j.str('type')),
  'reversedns': (s) => _list(s, '/cluster/sdn/dns', 'dns', detail: (j) => j.str('type')),
  'controller': (s) => _list(s, '/cluster/sdn/controllers', 'controller', detail: (j) => j.str('type')),
  'crush_rule': (s) => _list(s, '/nodes/${_node(s)}/ceph/rules', 'name'),
  'snapname': _snapshots,
  'mailto-user': (s) => _list(s, '/access/users', 'userid', detail: (j) => j.str('email')),
  'target-bridge': _bridges('any_bridge'),
};

/// Drives of a node that hold nothing yet.
Future<List<Choice>> _disks(PickScope s) => _list(
  s,
  '/nodes/${_node(s)}/disks/list',
  s.client.profile.type == 'pve' ? 'devpath' : 'name',
  query: s.client.profile.type == 'pve' ? {'type': 'unused'} : {'usage-type': 'unused'},
  detail: (j) => '${j.str('model')} ${j.str('serial')}, ${Fmt.bytes(j.number('size'))}',
);

Future<List<Choice>> _snapshots(PickScope s) async {
  final node = s.place['node'], vmid = s.place['vmid'], kind = s.place['kind'] ?? 'qemu';
  if (node == null || vmid == null) return const [];
  return _list(s, '/nodes/$node/$kind/$vmid/snapshot', 'name', keep: (j) => j.str('name') != 'current');
}

Future<List<Choice>> _zones(PickScope _) async => [
  for (final z in const [
    'UTC', 'Asia/Kolkata', 'Asia/Dubai', 'Asia/Singapore', 'Asia/Tokyo', 'Asia/Shanghai', 'Australia/Sydney', //
    'Europe/London', 'Europe/Paris', 'Europe/Berlin', 'Europe/Vienna', 'Europe/Madrid', 'Europe/Rome',
    'Europe/Amsterdam', 'Europe/Stockholm', 'Europe/Warsaw', 'Europe/Athens', 'Europe/Moscow', 'Africa/Johannesburg',
    'America/New_York', 'America/Chicago', 'America/Denver', 'America/Los_Angeles', 'America/Toronto',
    'America/Sao_Paulo', 'America/Mexico_City', 'Pacific/Auckland',
  ])
    Choice(z),
];

Future<List<Choice>> _datastores(PickScope s) => _list(s, '/admin/datastore', 'store', detail: (j) => j.str('comment'));

Future<List<Choice>> _namespaces(PickScope s) async {
  final store = s['store'];
  if (store == null) return const [];
  return _list(
    s,
    '/admin/datastore/${Uri.encodeComponent(store)}/namespace',
    'ns',
    label: (j) => j.str('ns').isEmpty ? 'Root' : j.str('ns'),
    detail: (j) => j.str('comment'),
  );
}

Future<List<Choice>> _pbsUsers(PickScope s) async => [
  for (final u in jList(await s.client.get('/access/users', query: {'include_tokens': 1}))) ...[
    Choice(u.str('userid'), detail: u.str('comment')),
    for (final t in u.objs('tokens')) Choice(t.str('tokenid'), detail: t.str('comment')),
  ],
];

Future<List<Choice>> _aclPathsPbs(PickScope s) async => [
  for (final p in const [
    '/', '/access', '/access/acl', '/access/users', '/access/domains', '/datastore', '/remote', '/system', //
    '/system/certificates', '/system/disks', '/system/log', '/system/network', '/system/notifications',
    '/system/services', '/system/status', '/system/tasks', '/system/time', '/tape', '/tape/device', '/tape/pool',
    '/tape/job',
  ])
    Choice(p),
  for (final d in await _datastores(s)) Choice('/datastore/${d.value}'),
  for (final r in jList(await s.client.get('/config/remote'))) Choice('/remote/${r.str('name')}'),
];

final _pbsNames = <String, Picker>{
  'store': _datastores,
  'ns': _namespaces,
  'remote': (s) => _list(s, '/config/remote', 'name', detail: (j) => j.str('host')),
  'remote-store': (s) async {
    final remote = s['remote'];
    if (remote == null) return const [];
    return _list(s, '/config/remote/${Uri.encodeComponent(remote)}/scan', 'store', detail: (j) => j.str('comment'));
  },
  'remote-ns': (s) async {
    final remote = s['remote'], store = s['remote-store'];
    if (remote == null || store == null) return const [];
    return _list(
      s,
      '/config/remote/${Uri.encodeComponent(remote)}/scan/${Uri.encodeComponent(store)}/namespaces',
      'ns',
      label: (j) => j.str('ns').isEmpty ? 'Root' : j.str('ns'),
    );
  },
  'schedule': pickSchedule,
  'gc-schedule': pickSchedule,
  'prune-schedule': pickSchedule,
  'counter-reset-schedule': pickSchedule,
  'auth-id': _pbsUsers,
  'owner': _pbsUsers,
  'new-owner': _pbsUsers,
  'notify-user': _pbsUsers,
  'mailto-user': (s) => _list(s, '/access/users', 'userid', detail: (j) => j.str('email')),
  'users': _pbsUsers,
  'role': (s) => _list(s, '/access/roles', 'roleid', detail: (j) => j.strs('privs').join(', ')),
  'realm': (s) => _list(s, '/access/domains', 'realm', detail: (j) => j.str('comment')),
  'path': _aclPathsPbs,
  'disk': _disks,
  'devices': _disks,
  'drive': (s) => _list(s, '/config/drive', 'name', detail: (j) => j.str('path')),
  'changer': (s) => _list(s, '/config/changer', 'name', detail: (j) => j.str('path')),
  'pool': (s) => _list(s, '/config/media-pool', 'name', detail: (j) => j.str('comment')),
  's3-endpoint-id': (s) => _list(s, '/config/s3', 'id', detail: (j) => j.str('endpoint')),
  'iface': (s) => _list(s, '/nodes/localhost/network', 'name', detail: (j) => j.str('type')),
  'bridge_ports': (s) => _list(s, '/nodes/localhost/network', 'name', detail: (j) => j.str('type')),
  'slaves': (s) => _list(s, '/nodes/localhost/network', 'name', detail: (j) => j.str('type')),
  'account': (s) => _list(s, '/config/acme/account', 'name'),
  'plugin': (s) => _list(s, '/config/acme/plugins', 'plugin'),
  'timezone': _zones,
  'target': (s) => _list(s, '/config/notifications/targets', 'name', detail: (j) => j.str('type')),
  'active-encryption-key': (s) => _list(s, '/config/encryption-keys', 'id'),
  'match-field': _matchField('/config/notifications'),
  'associated-key': (s) => _list(s, '/config/encryption-keys', 'id'),
  'encrypt': (s) => _list(s, '/config/tape-encryption-keys', 'fingerprint', detail: (j) => j.str('hint')),
};

Future<List<Choice>> _remotes(PickScope s) =>
    _list(s, '/remotes/remote', 'id', detail: (j) => j.str('type') == 'pbs' ? 'Backup Server' : 'Proxmox VE');

final _pdmNames = <String, Picker>{
  'remote': _remotes,
  'target': (s) async {
    final remote = s['remote'];
    if (remote == null) return _remotes(s);
    return [
      ...await _remotes(s),
      for (final n in jList(await s.client.get('/pve/remotes/${Uri.encodeComponent(remote)}/nodes')))
        Choice(n.str('node'), detail: 'Node'),
    ];
  },
  'node': (s) async {
    final remote = s['remote'];
    if (remote == null) return const [];
    return _list(s, '/pve/remotes/${Uri.encodeComponent(remote)}/nodes', 'node', detail: (j) => j.str('status'));
  },
  'auth-id': _pbsUsers,
  'role': (s) => _list(s, '/access/roles', 'roleid', detail: (j) => j.strs('privs').join(', ')),
  'realm': (s) => _list(s, '/access/domains', 'realm', detail: (j) => j.str('comment')),
  'path': (s) async => [
    for (final p in const [
      '/', '/access', '/access/acl', '/access/users', '/resource', '/system', '/system/certificates', //
      '/system/log', '/system/network', '/system/status', '/system/tasks', '/view',
    ])
      Choice(p),
    for (final r in await _remotes(s)) Choice('/resource/${r.value}'),
    for (final v in jList(await s.client.get('/config/views'))) Choice('/view/${v.str('id')}'),
  ],
  'iface': (s) => _list(s, '/nodes/localhost/network', 'name', detail: (j) => j.str('type')),
  'bridge_ports': (s) => _list(s, '/nodes/localhost/network', 'name', detail: (j) => j.str('type')),
  'slaves': (s) => _list(s, '/nodes/localhost/network', 'name', detail: (j) => j.str('type')),
  'account': (s) => _list(s, '/config/acme/account', 'name'),
  'plugin': (s) => _list(s, '/config/acme/plugins', 'plugin'),
  'timezone': _zones,
};
