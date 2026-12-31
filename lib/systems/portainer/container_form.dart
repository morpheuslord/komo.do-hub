import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../ui/widgets/feedback.dart';
import '../core/system_client.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../ui/work_screen.dart';
import 'access.dart';
import 'console.dart' show joinCommand, splitCommand;
import 'container_screen.dart' show looseVolumes, restartLabels;
import 'images.dart' show pullImage;
import 'logs.dart';
import 'models.dart';
import 'portainer_client.dart';

const portSpec = FieldSpec(
  'port',
  kind: FieldKind.props,
  parts: [
    FieldSpec('host', label: 'Port on the host', hint: '8080', help: 'Empty lets Docker choose one'),
    FieldSpec('container', label: 'Port inside', hint: '80', optional: false),
    FieldSpec('protocol', label: 'Protocol', kind: FieldKind.choice, options: ['tcp', 'udp', 'sctp'], fallback: 'tcp'),
    FieldSpec('ip', label: 'Only on this address', hint: '127.0.0.1'),
  ],
);

const bindSpec = FieldSpec(
  'mount',
  kind: FieldKind.props,
  parts: [
    FieldSpec('source', label: 'Volume or folder of the host', format: 'docker-volume', hint: 'data or /srv/data'),
    FieldSpec('target', label: 'Path inside', hint: '/data', optional: false),
    FieldSpec('readonly', label: 'Read only', kind: FieldKind.boolean),
    FieldSpec('options', label: 'More options', hint: 'z or rslave', help: 'As after the last colon in Compose'),
  ],
);

const _deviceSpec = FieldSpec(
  'device',
  kind: FieldKind.props,
  parts: [
    FieldSpec('host', label: 'Device on the host', hint: '/dev/dri', optional: false),
    FieldSpec('container', label: 'Path inside', help: 'The same when empty'),
    FieldSpec('rights', label: 'Rights', fallback: 'rwm', help: 'r read, w write, m make'),
  ],
);

const _fields = <FieldSpec>[
  FieldSpec('name', label: 'Name', hint: 'web'),
  FieldSpec('image', label: 'Image', hint: 'nginx:latest', optional: false, format: 'docker-image'),
  FieldSpec('registry', label: 'Registry', format: 'registry', help: 'Whose login to use for a private image'),
  FieldSpec('pull', label: 'Get the newest image first', kind: FieldKind.boolean, fallback: true),
  FieldSpec('start', label: 'Start it', kind: FieldKind.boolean, fallback: true),
  FieldSpec('node', label: 'Machine', format: 'docker-node', help: 'Which one of the swarm it runs on'),
  FieldSpec('ports', label: 'Ports', kind: FieldKind.list, item: portSpec),
  FieldSpec('publishAll', label: 'Publish every port the image names', kind: FieldKind.boolean),
  FieldSpec('mounts', label: 'Volumes and folders', kind: FieldKind.list, item: bindSpec),
  FieldSpec('env', label: 'Variables', multiline: true, secret: true, hint: 'KEY=value', help: 'One on each line'),
  FieldSpec(
    'restart',
    label: 'Restart by itself',
    kind: FieldKind.choice,
    options: ['no', 'always', 'unless-stopped', 'on-failure'],
    optionLabels: restartLabels,
    fallback: 'no',
  ),
  FieldSpec('retries', label: 'Give up after', kind: FieldKind.integer, min: 0, help: 'Only when it failed'),
  FieldSpec('network', label: 'Network', format: 'docker-network'),
  FieldSpec('hostname', label: 'Host name'),
  FieldSpec('domainname', label: 'Domain'),
  FieldSpec('mac', label: 'MAC address'),
  FieldSpec('ipv4', label: 'IPv4 address', help: 'Only in a network with a subnet you set'),
  FieldSpec('ipv6', label: 'IPv6 address'),
  FieldSpec('dns', label: 'DNS servers', kind: FieldKind.list, hint: '1.1.1.1, 9.9.9.9'),
  FieldSpec('hosts', label: 'More hosts', multiline: true, hint: 'nas:192.168.1.5', help: 'One on each line'),
  FieldSpec('command', label: 'Command', multiline: true, help: 'What to run instead of the image’s own'),
  FieldSpec('entrypoint', label: 'Entrypoint', multiline: true),
  FieldSpec('workdir', label: 'Working folder'),
  FieldSpec('user', label: 'User', hint: '1000:1000'),
  FieldSpec('tty', label: 'Terminal', kind: FieldKind.boolean, help: 'Like -t'),
  FieldSpec('stdin', label: 'Keep its input open', kind: FieldKind.boolean, help: 'Like -i'),
  FieldSpec('logDriver', label: 'Log driver', format: 'docker-log-driver', help: 'The engine’s own when empty'),
  FieldSpec('logOptions', label: 'Log options', multiline: true, hint: 'max-size=10m'),
  FieldSpec('labels', label: 'Labels', multiline: true, hint: 'key=value', help: 'One on each line'),
  FieldSpec('memory', label: 'Memory at most', hint: '512m', help: 'With k, m or g'),
  FieldSpec('reserve', label: 'Memory kept for it', hint: '256m'),
  FieldSpec('cpus', label: 'CPUs at most', kind: FieldKind.number, min: 0, hint: '1.5'),
  FieldSpec('shm', label: 'Shared memory', hint: '64m'),
  FieldSpec('init', label: 'Small init process', kind: FieldKind.boolean, help: 'Cleans up ended processes'),
  FieldSpec('gpus', label: 'NVIDIA GPUs', hint: 'all, or 0,1'),
  FieldSpec('runtime', label: 'Runtime', format: 'docker-runtime'),
  FieldSpec('devices', label: 'Devices', kind: FieldKind.list, item: _deviceSpec),
  FieldSpec('sysctls', label: 'Kernel settings', multiline: true, hint: 'net.ipv4.ip_forward=1'),
  FieldSpec(
    'privileged',
    label: 'Full rights on the host',
    kind: FieldKind.boolean,
    help: 'A program in it can take over the whole machine',
  ),
  FieldSpec('capAdd', label: 'More rights', kind: FieldKind.list, format: 'capability'),
  FieldSpec('capDrop', label: 'Rights taken away', kind: FieldKind.list, format: 'capability'),
  FieldSpec('security', label: 'Security options', multiline: true, hint: 'no-new-privileges:true'),
  FieldSpec('autoRemove', label: 'Remove it once it ends', kind: FieldKind.boolean),
];

const _plan = FormPlan(
  groups: [
    FormGroup('Container', ['name', 'image', 'registry', 'pull', 'start', 'node']),
    FormGroup('Ports', ['ports', 'publishAll']),
    FormGroup('Files', ['mounts']),
    FormGroup('Environment', ['env']),
    FormGroup('Restart', ['restart', 'retries', 'autoRemove']),
    FormGroup('Network', ['network', 'hostname', 'domainname', 'ipv4', 'ipv6', 'mac', 'dns', 'hosts'], open: false),
    FormGroup('Command and log', [
      'command',
      'entrypoint',
      'workdir',
      'user',
      'tty',
      'stdin',
      'logDriver',
      'logOptions',
    ], open: false),
    FormGroup('Labels', ['labels'], open: false),
    FormGroup('Limits and hardware', [
      'memory',
      'reserve',
      'cpus',
      'shm',
      'gpus',
      'runtime',
      'devices',
      'init',
      'sysctls',
    ], open: false),
    FormGroup('Rights', ['privileged', 'capAdd', 'capDrop', 'security'], open: false),
  ],
);

/// Makes a container, or makes one again with other settings.
class ContainerFormScreen extends StatelessWidget {
  const ContainerFormScreen({
    super.key,
    required this.system,
    required this.env,
    required this.info,
    this.from,
    this.inspect = const J({}),
    this.duplicate = false,
    this.preset = const {},
    this.onName,
  });

  final String system;
  final Env env;

  /// Told the name it has once it is saved.
  final ValueChanged<String>? onName;

  /// What the engine says about itself.
  final J info;

  /// The one to change or copy, with everything Docker knows about it.
  final Box? from;
  final J inspect;
  final bool duplicate;
  final Map<String, Object?> preset;

  bool get _edits => from != null && !duplicate;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: _edits
        ? 'Edit ${from!.name}'
        : duplicate
        ? 'Duplicate ${from!.name}'
        : 'New container',
    submit: _edits ? 'Save' : 'Create',
    fields: [
      for (final f in _fields)
        if (f.name == 'network')
          FieldSpec('network', label: 'Network', format: 'docker-network', fallback: env.bridge)
        else
          f,
      if (!_edits) ...accessFields(context, system),
    ],
    place: env.place,
    plan: FormPlan(
      groups: [..._plan.groups, if (!_edits) accessGroup],
      hidden: {
        if (!(env.isAgent && info.obj('Swarm').boolean('ControlAvailable'))) 'node',
        if (_edits) ...['node', 'start'],
      },
      note: _edits
          ? 'Docker can’t change a container, so it is stopped and made again. Volumes and folders stay, and if the new '
                'one doesn’t start, the old one comes back. What it wrote anywhere else is lost'
          : null,
    ),
    preset: from == null
        ? {'pull': true, 'start': true, ...preset}
        : {
            ...containerValues(from!, inspect, bridge: env.bridge),
            if (duplicate) ...{'name': '${from!.name}-copy', if (from!.node.isNotEmpty) 'node': from!.node},
            'start': true,
          },
    onSubmit: (context, v) async {
      final Map<String, Object?> body;
      try {
        body = containerBody(v, inspect, bridge: env.bridge);
      } on FormatException catch (e) {
        showMessage(context, e.message);
        return false;
      }
      if (_edits && inspect.obj('HostConfig').boolean('AutoRemove')) {
        showMessage(context, 'This container removes itself once it stops, so it can only be duplicated');
        return false;
      }
      final name = '${v['name'] ?? ''}'.trim();
      final saved = await showWork(
        context,
        system: system,
        title: _edits ? 'Edit ${from!.name}' : 'Create ${name.isEmpty ? 'container' : name}',
        done: _edits ? 'Changed' : 'Created',
        run: (client, log) => _edits
            ? replaceContainer(client, env, from!, inspect, name: name, values: v, body: body, log: log)
            : createContainer(client, env, name: name, values: v, body: body, log: log),
      );
      if (saved && name.isNotEmpty) onName?.call(name);
      return saved;
    },
  );
}

Map<String, Object?> _at(Box? box, Map<String, Object?> values) =>
    box?.at ?? {if ('${values['node'] ?? ''}'.isNotEmpty) '@node': values['node']};

/// Gets the image where that is wanted or it isn't there, and makes the
/// container. Returns its id.
Future<String> createContainer(
  SystemClient client,
  Env env, {
  required String name,
  required Map<String, Object?> values,
  required Map<String, Object?> body,
  required WorkLog log,
  Map<String, Object?>? at,
  bool? start,
}) async {
  final image = '${values['image']}'.trim(), where = at ?? _at(null, values);
  Future<void> pull() => pullImage(client, env, image, registry: '${values['registry'] ?? ''}', at: where, log: log);
  Future<J> make() async => J.of(
    await client.post(
      env.docker('/containers/create'),
      query: {if (name.isNotEmpty) 'name': name, ...where},
      body: body,
    ),
  );
  if (values['pull'] == true) await pull();
  log.say('Making the container');
  J made;
  try {
    made = await make();
  } on ServerException catch (e) {
    if (e.status != 404 || !e.message.toLowerCase().contains('image') || values['pull'] == true) rethrow;
    await pull();
    made = await make();
  }
  for (final w in made.strs('Warnings')) {
    log.say(w);
  }
  final id = made.str('Id'), access = accessOf(values);
  if (access != null && client is PortainerClient) await applyAccess(client, made.raw, access);
  if (start ?? values['start'] == true) {
    log.say('Starting it');
    try {
      await client.post(env.docker('/containers/$id/start'), query: where);
    } on SystemException {
      // One that can't start isn't left behind.
      await client.delete(env.docker('/containers/$id'), query: {'force': true, 'v': 0, ...where});
      rethrow;
    }
  }
  return id;
}

/// Makes [old] again from [body]. The old one is kept aside until the new
/// one runs, and comes back when it doesn't.
Future<void> replaceContainer(
  SystemClient client,
  Env env,
  Box old,
  J inspect, {
  required String name,
  required Map<String, Object?> values,
  required Map<String, Object?> body,
  required WorkLog log,
}) async {
  final at = old.at;
  final aside = '${old.name}-old-${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
  final wanted = name.isEmpty ? old.name : name;
  if (values['pull'] == true) {
    // Before anything stops, so that a wrong image name costs nothing.
    await pullImage(
      client,
      env,
      '${values['image']}'.trim(),
      registry: '${values['registry'] ?? ''}',
      at: at,
      log: log,
    );
  }
  await _dropImageDefaults(client, env, inspect, body, at);
  final wasOn = old.running || old.paused;
  if (wasOn) {
    log.say('Stopping ${old.name}');
    await client.send(
      'POST',
      env.docker('/containers/${old.id}/stop'),
      query: at,
      timeout: const Duration(seconds: 90),
    );
  }
  String? made;
  await client.post(env.docker('/containers/${old.id}/rename'), query: {'name': aside, ...at});
  try {
    final networks = inspect.obj('NetworkSettings').obj('Networks');
    final main = _hostNetwork(body);
    // An address can only be used once, so the old one lets go of its own.
    for (final e in networks.raw.entries) {
      if (J.of(J.of(e.value)['IPAMConfig']).raw.isNotEmpty) {
        await client.post(
          env.docker('/networks/${e.key}/disconnect'),
          query: at,
          body: {'Container': old.id, 'Force': true},
        );
      }
    }
    made = await createContainer(
      client,
      env,
      name: wanted,
      values: {...values, 'pull': false},
      body: body,
      log: log,
      at: at,
      start: false,
    );
    for (final e in networks.raw.entries) {
      if (e.key == main || const {'host', 'none'}.contains(e.key)) continue;
      if (main.startsWith('container:') || main == 'host' || main == 'none') continue;
      log.say('Joining ${e.key}');
      await client.post(
        env.docker('/networks/${e.key}/connect'),
        query: at,
        body: {'Container': made, 'EndpointConfig': _endpoint(J.of(e.value), old.id)},
      );
    }
    if (wasOn) {
      log.say('Starting $wanted');
      await client.post(env.docker('/containers/$made/start'), query: at);
      await _staysUp(client, env, made, at);
    }
  } catch (_) {
    log.say('That didn’t work, so ${old.name} comes back');
    if (made != null) await client.delete(env.docker('/containers/$made'), query: {'force': true, 'v': 0, ...at});
    await client.post(env.docker('/containers/${old.id}/rename'), query: {'name': old.name, ...at});
    for (final e in inspect.obj('NetworkSettings').obj('Networks').raw.entries) {
      if (J.of(J.of(e.value)['IPAMConfig']).raw.isEmpty) continue;
      await client.post(
        env.docker('/networks/${e.key}/connect'),
        query: at,
        body: {'Container': old.id, 'EndpointConfig': _endpoint(J.of(e.value), old.id)},
      );
    }
    if (wasOn) await client.post(env.docker('/containers/${old.id}/start'), query: at);
    rethrow;
  }
  await _moveAccess(client, env, inspect.obj('Portainer').obj('ResourceControl'), old.id, made, at);
  log.say('Removing the old one');
  await client.delete(env.docker('/containers/${old.id}'), query: {'v': 0, 'force': true, ...at});
}

/// Throws when a container ends with an error right after its start, with the
/// last lines it wrote.
Future<void> _staysUp(SystemClient client, Env env, String id, Map<String, Object?> at) async {
  await Future<void>.delayed(const Duration(seconds: 3));
  final now = J.of(await client.get(env.docker('/containers/$id/json'), query: at)), state = now.obj('State');
  final failing = state.boolean('Restarting') || now.integer('RestartCount') > 0;
  if (!failing && (state.boolean('Running') || state.integer('ExitCode') == 0)) return;
  var said = '';
  try {
    final bytes = await client.getBytes(
      env.docker('/containers/$id/logs'),
      query: {'stdout': true, 'stderr': true, 'tail': 5, ...at},
    );
    said = [
      for (final (text, _)
          in looksPacked(bytes) ? unpackLog(bytes) : [(utf8.decode(bytes, allowMalformed: true), false)])
        text,
    ].join().trim();
  } on SystemException {
    // Without its words then.
  }
  throw ClientException(
    'The new container ended by itself with code ${state.integer('ExitCode')}${said.isEmpty ? '' : ':\n$said'}',
  );
}

/// Who may use the old container may use the new one.
Future<void> _moveAccess(
  SystemClient client,
  Env env,
  J control,
  String from,
  String to,
  Map<String, Object?> at,
) async {
  if (control.integer('Type') != 1 || control.str('ResourceId') != from) return;
  final access = {
    'AdministratorsOnly': control.boolean('AdministratorsOnly'),
    'Public': control.boolean('Public'),
    'Users': [for (final u in control.objs('UserAccesses')) u.integer('UserId')],
    'Teams': [for (final t in control.objs('TeamAccesses')) t.integer('TeamId')],
  };
  try {
    // Portainer gives a new container to the account that made it.
    final made = J.of(await client.get(env.docker('/containers/$to/json'), query: at));
    final id = made.obj('Portainer').obj('ResourceControl').integer('Id');
    id == 0
        ? await client.post('/resource_controls', body: {'ResourceID': to, 'Type': 1, ...access})
        : await client.put('/resource_controls/$id', body: access);
  } on AuthException {
    // Only an administrator can: then it belongs to the signed-in account.
  }
}

String _hostNetwork(Map<String, Object?> body) => J.of(body['HostConfig']).str('NetworkMode', 'bridge');

Map<String, Object?> _endpoint(J network, String oldId) => {
  if (J.of(network['IPAMConfig']).raw.isNotEmpty) 'IPAMConfig': network['IPAMConfig'],
  if (network.strs('Aliases').isNotEmpty)
    'Aliases': [
      for (final a in network.strs('Aliases'))
        if (!oldId.startsWith(a)) a,
    ],
  if (network['DriverOpts'] != null) 'DriverOpts': network['DriverOpts'],
};

/// Leaves out what only came from the old image, so that a newer image can
/// bring its own.
Future<void> _dropImageDefaults(
  SystemClient client,
  Env env,
  J inspect,
  Map<String, Object?> body,
  Map<String, Object?> at,
) async {
  final J image;
  try {
    image = J.of(J.of(await client.get(env.docker('/images/${inspect.str('Image')}/json'), query: at))['Config']);
  } on SystemException {
    return;
  }
  bool same(Object? a, Object? b) => '$a' == '$b';
  final own = image.strs('Env').toSet();
  body['Env'] = [
    for (final e in body['Env'] is List ? body['Env']! as List : const <Object?>[])
      if (!own.contains('$e')) e,
  ];
  for (final k in const ['Cmd', 'Entrypoint', 'WorkingDir', 'User', 'Healthcheck', 'StopSignal', 'Shell']) {
    if (body[k] != null && same(body[k], image[k])) body.remove(k);
  }
  final labels = image.strMap('Labels');
  body['Labels'] = {
    for (final e in J.of(body['Labels']).raw.entries)
      if (labels[e.key] != '${e.value}') e.key: e.value,
  };
}

/// The settings of a container as the form shows them.
Map<String, Object?> containerValues(Box box, J inspect, {String bridge = 'bridge'}) {
  final c = inspect.obj('Config'), h = inspect.obj('HostConfig');
  final mode = h.str('NetworkMode');
  final network = J.of(inspect.obj('NetworkSettings').obj('Networks')[mode]);
  final fixed = J.of(network['IPAMConfig']);
  final id = inspect.str('Id');
  final gpu = h.objs('DeviceRequests').where((d) => d.str('Driver') == 'nvidia').firstOrNull;
  return {
    'name': box.name,
    'image': c.str('Image'),
    'pull': false,
    'ports': [
      for (final e in h.obj('PortBindings').raw.entries)
        for (final b in e.value is List ? e.value as List : const <Object?>[])
          printProps({
            'host': J.of(b).str('HostPort'),
            'container': e.key.split('/').first,
            'protocol': e.key.split('/').last,
            'ip': J.of(b).str('HostIp'),
          }, portSpec.parts),
    ],
    'publishAll': h.boolean('PublishAllPorts'),
    'mounts': [
      for (final b in h.strs('Binds')) _bindProps(b),
      // By its name, so that the new container has the same data.
      for (final m in inspect.objs('Mounts'))
        if (looseVolumes(inspect).contains(m.str('Destination')))
          printProps({'source': m.str('Name'), 'target': m.str('Destination')}, bindSpec.parts),
    ],
    'env': c.strs('Env').join('\n'),
    'restart': h.obj('RestartPolicy').str('Name').isEmpty ? 'no' : h.obj('RestartPolicy').str('Name'),
    if (h.obj('RestartPolicy').integer('MaximumRetryCount') > 0)
      'retries': '${h.obj('RestartPolicy').integer('MaximumRetryCount')}',
    'autoRemove': h.boolean('AutoRemove'),
    'network': mode == 'default' ? bridge : mode,
    // Docker makes one up from the ID, and that isn't a setting.
    if (!id.startsWith(c.str('Hostname'))) 'hostname': c.str('Hostname'),
    'domainname': c.str('Domainname'),
    'ipv4': fixed.str('IPv4Address'),
    'ipv6': fixed.str('IPv6Address'),
    'dns': h.strs('Dns'),
    'hosts': h.strs('ExtraHosts').join('\n'),
    'command': joinCommand(c.strs('Cmd')),
    'entrypoint': joinCommand(c.strs('Entrypoint')),
    'workdir': c.str('WorkingDir'),
    'user': c.str('User'),
    'tty': c.boolean('Tty'),
    'stdin': c.boolean('OpenStdin'),
    'logDriver': h.obj('LogConfig').str('Type'),
    'logOptions': writePairs(h.obj('LogConfig').strMap('Config')),
    'labels': writePairs(c.strMap('Labels')),
    'memory': writeBytes(h.number('Memory')),
    'reserve': writeBytes(h.number('MemoryReservation')),
    if (h.number('NanoCpus') > 0) 'cpus': '${h.number('NanoCpus') / 1e9}',
    'shm': writeBytes(h.number('ShmSize')),
    'init': h.boolean('Init'),
    if (gpu != null) 'gpus': gpu.integer('Count') == -1 ? 'all' : gpu.strs('DeviceIDs').join(','),
    'runtime': h.str('Runtime'),
    'devices': [
      for (final d in h.objs('Devices'))
        printProps({
          'host': d.str('PathOnHost'),
          'container': d.str('PathInContainer'),
          'rights': d.str('CgroupPermissions'),
        }, _deviceSpec.parts),
    ],
    'sysctls': writePairs(h.strMap('Sysctls')),
    'privileged': h.boolean('Privileged'),
    'capAdd': h.strs('CapAdd').map((s) => s.replaceFirst('CAP_', '')).toList(),
    'capDrop': h.strs('CapDrop').map((s) => s.replaceFirst('CAP_', '')).toList(),
    'security': h.strs('SecurityOpt').join('\n'),
  };
}

String _bindProps(String bind) {
  final parts = bind.split(':');
  final options = parts.length > 2 ? parts[2].split(',') : const <String>[];
  return printProps({
    'source': parts.first,
    'target': parts.length > 1 ? parts[1] : parts.first,
    if (options.contains('ro')) 'readonly': '1',
    'options': options.where((o) => o != 'ro' && o != 'rw').join(','),
  }, bindSpec.parts);
}

/// The API's shape of what the form holds, over everything the form doesn't
/// show from [inspect].
Map<String, Object?> containerBody(Map<String, Object?> v, J inspect, {String bridge = 'bridge'}) {
  String text(String k) => '${v[k] ?? ''}'.trim();
  bool on(String k) => v[k] == true || v[k] == 'true';
  List<String> lines(String k) => [
    for (final l in '${v[k] ?? ''}'.split('\n'))
      if (l.trim().isNotEmpty) l.trim(),
  ];
  List<String> list(String k) => v[k] is List ? [for (final e in v[k]! as List) '$e'] : const [];
  int size(String k) {
    if (text(k).isEmpty) return 0;
    return readBytes(text(k)) ?? (throw FormatException('“${text(k)}” isn’t a size. Write it like 512m or 2g'));
  }

  final config = {...inspect.obj('Config').raw}, host = {...inspect.obj('HostConfig').raw};
  final exposed = {...J.of(config['ExposedPorts']).raw}, bindings = <String, List<Object?>>{};
  for (final k in J.of(host['PortBindings']).raw.keys) {
    exposed.remove(k);
  }
  for (final raw in list('ports')) {
    final p = parseProps(raw, portSpec.parts), kind = p['protocol'] ?? 'tcp';
    final inner = _range(p['container'] ?? '', 'inside'), outer = _range(p['host'] ?? '', 'on the host');
    if (inner == null) throw const FormatException('A port needs its number inside');
    if (outer != null && outer.length > 1 && inner.length > 1 && outer.length != inner.length) {
      throw const FormatException('Both port ranges need the same length');
    }
    for (final (i, port) in inner.indexed) {
      final key = '$port/$kind';
      exposed[key] = const <String, Object?>{};
      bindings.putIfAbsent(key, () => []).add({
        'HostIp': p['ip'] ?? '',
        'HostPort': outer == null
            ? ''
            : inner.length == 1 && outer.length > 1
            ? '${outer.first}-${outer.last}'
            : '${outer[inner.length == 1 ? 0 : i]}',
      });
    }
  }
  final binds = <String>[], volumes = <String, Object?>{};
  for (final raw in list('mounts')) {
    final m = parseProps(raw, bindSpec.parts), target = m['target'] ?? '';
    if (target.isEmpty) throw const FormatException('A volume needs its path inside');
    if ((m['source'] ?? '').isEmpty) {
      volumes[target] = const <String, Object?>{};
      continue;
    }
    final options = [
      if (const {'1', 'true'}.contains(m['readonly'])) 'ro',
      if ((m['options'] ?? '').isNotEmpty) m['options']!,
    ];
    binds.add([m['source'], target, if (options.isNotEmpty) options.join(',')].join(':'));
  }
  final network = text('network').isEmpty ? bridge : text('network');
  final shares = network.startsWith('container:') || network == 'host';
  final gpus = text('gpus'), cpus = double.tryParse(text('cpus')) ?? 0;
  final policy = text('restart').isEmpty ? 'no' : text('restart');
  if (on('autoRemove') && policy != 'no') {
    throw const FormatException('Something that is removed once it ends can’t restart by itself');
  }
  final old = J.of(inspect.obj('NetworkSettings').obj('Networks')[network]);
  final fixed = {
    if (text('ipv4').isNotEmpty) 'IPv4Address': text('ipv4'),
    if (text('ipv6').isNotEmpty) 'IPv6Address': text('ipv6'),
  };
  final memory = size('memory');
  config
    ..addAll({
      'Image': text('image'),
      'ExposedPorts': exposed,
      'Volumes': volumes,
      'Env': lines('env'),
      'Labels': readPairs('${v['labels'] ?? ''}'),
      'Hostname': shares ? '' : text('hostname'),
      'Domainname': text('domainname'),
      'User': text('user'),
      'WorkingDir': text('workdir'),
      'Tty': on('tty'),
      'OpenStdin': on('stdin'),
      'AttachStdin': false,
      'AttachStdout': true,
      'AttachStderr': true,
      'Cmd': text('command').isEmpty ? null : splitCommand(text('command')),
      'Entrypoint': text('entrypoint').isEmpty ? null : splitCommand(text('entrypoint')),
      if (text('mac').isNotEmpty) 'MacAddress': text('mac'),
    })
    ..removeWhere((k, e) => e == null);
  host.addAll({
    'PortBindings': bindings,
    'PublishAllPorts': on('publishAll'),
    'Binds': binds,
    'RestartPolicy': {
      'Name': policy,
      if (policy == 'on-failure') 'MaximumRetryCount': int.tryParse(text('retries')) ?? 0,
    },
    'AutoRemove': on('autoRemove'),
    'NetworkMode': network,
    'Dns': list('dns'),
    'ExtraHosts': lines('hosts'),
    'LogConfig': {'Type': text('logDriver'), 'Config': readPairs('${v['logOptions'] ?? ''}')},
    'Memory': memory,
    'MemoryReservation': size('reserve'),
    // Twice the memory is what Docker sets itself when it isn't given.
    if (memory == 0 || memory != J.of(host).integer('Memory')) 'MemorySwap': 0,
    'NanoCpus': (cpus * 1e9).round(),
    if (text('shm').isNotEmpty) 'ShmSize': size('shm'),
    'Init': on('init') ? true : null,
    'Devices': [
      for (final raw in list('devices'))
        if (parseProps(raw, _deviceSpec.parts) case final d)
          {
            'PathOnHost': d['host'] ?? '',
            'PathInContainer': (d['container'] ?? '').isEmpty ? d['host'] : d['container'],
            'CgroupPermissions': d['rights'] ?? 'rwm',
          },
    ],
    'DeviceRequests': [
      for (final d in J.of(host).objs('DeviceRequests'))
        if (d.str('Driver') != 'nvidia') d.raw,
      if (gpus.isNotEmpty)
        {
          'Driver': 'nvidia',
          'Count': gpus == 'all' ? -1 : 0,
          'DeviceIDs': gpus == 'all' ? const <String>[] : [for (final g in gpus.split(',')) g.trim()],
          'Capabilities': [
            ['compute', 'utility'],
          ],
        },
    ],
    'Runtime': text('runtime').isEmpty ? null : text('runtime'),
    'Sysctls': readPairs('${v['sysctls'] ?? ''}'),
    'Privileged': on('privileged'),
    'CapAdd': list('capAdd'),
    'CapDrop': list('capDrop'),
    'SecurityOpt': lines('security'),
  });
  // What is hidden from it follows from its rights.
  final rights = on('privileged') != inspect.obj('HostConfig').boolean('Privileged');
  host.removeWhere(
    (k, e) => e == null || k == 'ContainerIDFile' || (rights && (k == 'MaskedPaths' || k == 'ReadonlyPaths')),
  );
  return {
    ...config,
    'HostConfig': host,
    if (!shares && network != 'none' && (fixed.isNotEmpty || old.raw.isNotEmpty))
      'NetworkingConfig': {
        'EndpointsConfig': {
          network: {
            ..._endpoint(old, inspect.str('Id')),
            if (fixed.isNotEmpty) 'IPAMConfig': fixed else 'IPAMConfig': null,
          }..removeWhere((_, e) => e == null),
        },
      },
  };
}

List<int>? _range(String text, String where) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final m = RegExp(r'^(\d+)(?:-(\d+))?$').firstMatch(t);
  final a = m == null ? 0 : int.parse(m[1]!), b = m?[2] == null ? a : int.parse(m![2]!);
  if (a < 1 || b > 65535 || b < a) throw FormatException('“$t” isn’t a port $where');
  return [for (var i = a; i <= b; i++) i];
}
