import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../forms/field_spec.dart';
import '../forms/form_model.dart';
import 'kube/app_form.dart' show kubePickers;
import 'models.dart';

/// What can be picked for a setting, by what its format or name says it
/// names.
Picker? portainerPicker(FieldSpec f) {
  final format = f.format.endsWith('-list') ? f.format.substring(0, f.format.length - 5) : f.format;
  return _formats[format] ?? kubePickers[format] ?? _names[f.name];
}

final _formats = <String, Picker>{
  'user': _users,
  'team': _teams,
  'registry': _registries,
  'environment': _environments,
  'environment-group': (s) => _byId(s, '/endpoint_groups'),
  'tag': (s) => _byId(s, '/tags', id: 'ID'),
  'edge-group': (s) => _byId(s, '/edge_groups'),
  'source': (s) async => [
    for (final j in _rows(await s.client.get('/gitops/sources')))
      Choice('${j['id'] ?? j['Id']}', label: j.str('name'), detail: j.str('url')),
  ],
  'docker-image': (s) async => {
    for (final j in jList(await s.client.get('/docker/${s.place['env']}/images')))
      for (final t in j.strs('tags'))
        if (!t.contains('<none>')) t,
  }.map(Choice.new).toList()..sort(_order),
  'docker-network': (s) => _docker(s, '/networks', detail: (j) => j.str('Driver')),
  'docker-volume': (s) async =>
      [for (final j in J.of(await _get(s, '/volumes')).objs('Volumes')) Choice(j.str('Name'), detail: j.str('Driver'))]
        ..sort(_order),
  'docker-container': (s) async => [
    for (final j in jList(await _get(s, '/containers/json', {'all': true}))) Choice(Box(j).name, detail: Box(j).image),
  ]..sort(_order),
  'docker-node': (s) async => [
    for (final j in jList(await _get(s, '/nodes')))
      Choice(j.obj('Description').str('Hostname'), detail: j.obj('Spec').str('Role')),
  ],
  'docker-secret': (s) => _docker(s, '/secrets', name: (j) => j.obj('Spec').str('Name')),
  'docker-config': (s) => _docker(s, '/configs', name: (j) => j.obj('Spec').str('Name')),
  'docker-log-driver': (s) => _plugins(s, 'Log'),
  'docker-volume-driver': (s) => _plugins(s, 'Volume'),
  'docker-network-driver': (s) => _plugins(s, 'Network'),
  'docker-runtime': (s) async => [for (final r in J.of(await _get(s, '/info')).obj('Runtimes').raw.keys) Choice(r)],
  'capability': (_) async => [for (final e in capabilities.entries) Choice(e.key, detail: e.value)],
  'restart': (_) async => const [
    Choice('no', label: 'Never'),
    Choice('always', label: 'Always'),
    Choice('unless-stopped', label: 'Unless I stop it'),
    Choice('on-failure', label: 'After a failure'),
  ],
};

final _names = <String, Picker>{
  'RegistryId': _registries,
  'RegistryID': _registries,
  'UserID': _users,
  'TeamID': _teams,
  'TeamLeaders': _teams,
  'EndpointID': _environments,
  'GroupID': (s) => _byId(s, '/endpoint_groups'),
};

int _order(Choice a, Choice b) => a.label.toLowerCase().compareTo(b.label.toLowerCase());

List<J> _rows(Object? answer) => answer is Map ? jList(answer['data'] ?? answer['items']) : jList(answer);

Future<dynamic> _get(PickScope s, String path, [Map<String, Object?> query = const {}]) =>
    s.client.get('/endpoints/${s.place['env']}/docker$path', query: query);

Future<List<Choice>> _docker(
  PickScope s,
  String path, {
  String Function(J j)? name,
  String Function(J j)? detail,
}) async =>
    [for (final j in jList(await _get(s, path))) Choice(name?.call(j) ?? j.str('Name'), detail: detail?.call(j))]
      ..sort(_order);

Future<List<Choice>> _plugins(PickScope s, String kind) async => [
  for (final p in J.of(await _get(s, '/info')).obj('Plugins').strs(kind)) Choice(p),
];

Future<List<Choice>> _byId(PickScope s, String path, {String id = 'Id'}) async =>
    [for (final j in jList(await s.client.get(path))) Choice(j.str(id), label: j.str('Name'))]..sort(_order);

Future<List<Choice>> _environments(PickScope s) async => [
  for (final j in jList(await s.client.get('/endpoints', query: {'excludeSnapshots': true})))
    Choice('${j.integer('Id')}', label: j.str('Name'), detail: Env(j).kind),
]..sort(_order);

Future<List<Choice>> _registries(PickScope s) async => [
  for (final j in jList(
    await s.client.get(s.place['env'] == null ? '/registries' : '/endpoints/${s.place['env']}/registries'),
  ))
    Choice('${j.integer('Id')}', label: j.str('Name'), detail: j.str('URL')),
];

Future<List<Choice>> _users(PickScope s) async => [
  for (final j in jList(await s.client.get('/users')))
    Choice('${j.integer('Id')}', label: j.str('Username'), detail: j.integer('Role') == 1 ? 'Administrator' : null),
]..sort(_order);

Future<List<Choice>> _teams(PickScope s) => _byId(s, '/teams');

/// What Linux lets a container do beyond an ordinary program.
const capabilities = <String, String>{
  'AUDIT_CONTROL': 'Change the kernel’s audit log',
  'AUDIT_READ': 'Read the audit log',
  'AUDIT_WRITE': 'Write to the audit log (on by default)',
  'BLOCK_SUSPEND': 'Keep the machine awake',
  'CHOWN': 'Change who owns files (on by default)',
  'DAC_OVERRIDE': 'Ignore file permissions (on by default)',
  'DAC_READ_SEARCH': 'Read any file',
  'FOWNER': 'Act as the owner of any file (on by default)',
  'FSETID': 'Keep set-ID bits (on by default)',
  'IPC_LOCK': 'Lock memory',
  'IPC_OWNER': 'Ignore the permissions of shared memory',
  'KILL': 'Signal any process (on by default)',
  'LEASE': 'Take leases on files',
  'LINUX_IMMUTABLE': 'Change immutable files',
  'MAC_ADMIN': 'Change mandatory access rules',
  'MAC_OVERRIDE': 'Ignore mandatory access rules',
  'MKNOD': 'Make device files (on by default)',
  'NET_ADMIN': 'Change network settings, as VPNs need',
  'NET_BIND_SERVICE': 'Listen on ports below 1024 (on by default)',
  'NET_BROADCAST': 'Broadcast on the network',
  'NET_RAW': 'Send raw packets, like ping (on by default)',
  'SETFCAP': 'Give files capabilities (on by default)',
  'SETGID': 'Change its group (on by default)',
  'SETPCAP': 'Pass on capabilities (on by default)',
  'SETUID': 'Change its user (on by default)',
  'SYSLOG': 'Read the kernel log',
  'SYS_ADMIN': 'Nearly everything an administrator can',
  'SYS_BOOT': 'Restart the machine',
  'SYS_CHROOT': 'Change the root folder (on by default)',
  'SYS_MODULE': 'Load kernel modules',
  'SYS_NICE': 'Raise priorities',
  'SYS_PACCT': 'Turn process accounting on',
  'SYS_PTRACE': 'Look into other processes',
  'SYS_RAWIO': 'Reach hardware ports',
  'SYS_RESOURCE': 'Go past resource limits',
  'SYS_TIME': 'Set the clock',
  'SYS_TTY_CONFIG': 'Change terminals',
  'WAKE_ALARM': 'Wake the machine',
};

/// How large something is, or nothing when unknown.
String sizeOf(num bytes) => bytes <= 0 ? '' : Fmt.bytes(bytes);
