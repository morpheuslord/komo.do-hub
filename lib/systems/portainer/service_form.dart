import 'package:flutter/material.dart';

import '../../core/util/json.dart';
import '../../ui/widgets/feedback.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../state/system_actions.dart';
import 'access.dart';
import 'console.dart' show joinCommand, splitCommand;
import 'images.dart' show registryHeader;
import 'models.dart';
import 'portainer_client.dart';
import 'swarm.dart' show imageName, updateService;

const _port = FieldSpec(
  'port',
  kind: FieldKind.props,
  parts: [
    FieldSpec('host', label: 'Port outside', hint: '8080', help: 'Docker picks one when empty'),
    FieldSpec('container', label: 'Port inside', hint: '80', optional: false),
    FieldSpec('protocol', label: 'Protocol', kind: FieldKind.choice, options: ['tcp', 'udp', 'sctp'], fallback: 'tcp'),
    FieldSpec(
      'mode',
      label: 'Reached at',
      kind: FieldKind.choice,
      options: ['ingress', 'host'],
      optionLabels: {'ingress': 'Every machine of the swarm', 'host': 'Only the machine a copy runs on'},
      fallback: 'ingress',
    ),
  ],
);

const _mount = FieldSpec(
  'mount',
  kind: FieldKind.props,
  parts: [
    FieldSpec('source', label: 'Volume or folder of the machine', format: 'docker-volume', hint: 'data or /srv/data'),
    FieldSpec('target', label: 'Path inside', hint: '/data', optional: false),
    FieldSpec('readonly', label: 'Read only', kind: FieldKind.boolean),
  ],
);

FieldSpec _kept(String kind) => FieldSpec(
  kind,
  kind: FieldKind.props,
  parts: [
    FieldSpec('name', label: 'Which', format: 'docker-$kind', optional: false),
    FieldSpec(
      'target',
      label: kind == 'secret' ? 'File name in /run/secrets' : 'Path inside',
      help: 'Its name when empty',
    ),
    const FieldSpec('mode', label: 'Rights of the file', hint: '0444'),
    const FieldSpec('uid', label: 'User number', hint: '0'),
    const FieldSpec('gid', label: 'Group number', hint: '0'),
  ],
);

final _fields = <FieldSpec>[
  const FieldSpec('Name', label: 'Name', optional: false),
  const FieldSpec('image', label: 'Image', hint: 'nginx:latest', optional: false, format: 'docker-image'),
  const FieldSpec('registry', label: 'Registry', format: 'registry', help: 'Whose login to use for a private image'),
  const FieldSpec(
    'mode',
    label: 'How many',
    kind: FieldKind.choice,
    optional: false,
    options: ['replicated', 'global'],
    optionLabels: {'replicated': 'A number of copies', 'global': 'One on each machine'},
  ),
  const FieldSpec('replicas', label: 'Copies', kind: FieldKind.integer, min: 0, fallback: 1, types: ['replicated']),
  const FieldSpec('ports', label: 'Ports', kind: FieldKind.list, item: _port),
  const FieldSpec('networks', label: 'Networks', kind: FieldKind.list, format: 'docker-network'),
  const FieldSpec('hosts', label: 'More hosts', multiline: true, hint: '192.168.1.5 nas', help: 'Address, then name'),
  const FieldSpec('mounts', label: 'Volumes and folders', kind: FieldKind.list, item: _mount),
  FieldSpec('configs', label: 'Configs', kind: FieldKind.list, item: _kept('config')),
  FieldSpec('secrets', label: 'Secrets', kind: FieldKind.list, item: _kept('secret')),
  const FieldSpec(
    'env',
    label: 'Variables',
    multiline: true,
    secret: true,
    hint: 'KEY=value',
    help: 'One on each line',
  ),
  const FieldSpec('command', label: 'Command', multiline: true),
  const FieldSpec('entrypoint', label: 'Entrypoint', multiline: true),
  const FieldSpec('workdir', label: 'Working folder'),
  const FieldSpec('user', label: 'User', hint: '1000:1000'),
  const FieldSpec('logDriver', label: 'Log driver', format: 'docker-log-driver'),
  const FieldSpec('logOptions', label: 'Log options', multiline: true, hint: 'max-size=10m'),
  const FieldSpec('labels', label: 'Labels of the service', multiline: true, hint: 'key=value'),
  const FieldSpec('boxLabels', label: 'Labels of its containers', multiline: true, hint: 'key=value'),
  const FieldSpec('cpus', label: 'CPUs at most', kind: FieldKind.number, min: 0),
  const FieldSpec('memory', label: 'Memory at most', hint: '512m'),
  const FieldSpec('cpusKept', label: 'CPUs kept for it', kind: FieldKind.number, min: 0),
  const FieldSpec('memoryKept', label: 'Memory kept for it', hint: '256m'),
  const FieldSpec(
    'constraints',
    label: 'Only machines where',
    multiline: true,
    hint: 'node.labels.disk==ssd',
    help: 'One on each line. All of them have to fit',
  ),
  const FieldSpec('spread', label: 'Spread over', hint: 'node.labels.room', help: 'Shares copies out over its values'),
  const FieldSpec(
    'restart',
    label: 'Start again',
    kind: FieldKind.choice,
    options: ['any', 'on-failure', 'none'],
    optionLabels: {'any': 'Always', 'on-failure': 'When it failed', 'none': 'Never'},
    fallback: 'any',
  ),
  const FieldSpec('restartDelay', label: 'Wait before that', hint: '5s'),
  const FieldSpec('restartMax', label: 'Give up after', kind: FieldKind.integer, min: 0),
  const FieldSpec('restartWindow', label: 'Counted within', hint: '2m'),
  const FieldSpec('parallelism', label: 'Update this many at once', kind: FieldKind.integer, min: 0, fallback: 1),
  const FieldSpec('delay', label: 'Wait between them', hint: '10s'),
  const FieldSpec(
    'onFailure',
    label: 'When an update fails',
    kind: FieldKind.choice,
    options: ['pause', 'continue', 'rollback'],
    optionLabels: {'pause': 'Stop updating', 'continue': 'Go on', 'rollback': 'Go back'},
    fallback: 'pause',
  ),
  const FieldSpec(
    'order',
    label: 'Order',
    kind: FieldKind.choice,
    options: ['stop-first', 'start-first'],
    optionLabels: {'stop-first': 'Stop the old one first', 'start-first': 'Start the new one first'},
    fallback: 'stop-first',
  ),
];

const _plan = FormPlan(
  groups: [
    FormGroup('Service', ['Name', 'image', 'registry', 'mode', 'replicas']),
    FormGroup('Network', ['ports', 'networks', 'hosts']),
    FormGroup('Files', ['mounts', 'configs', 'secrets']),
    FormGroup('Environment', ['env']),
    FormGroup('Command and log', ['command', 'entrypoint', 'workdir', 'user', 'logDriver', 'logOptions'], open: false),
    FormGroup('Limits and machines', [
      'cpus',
      'memory',
      'cpusKept',
      'memoryKept',
      'constraints',
      'spread',
    ], open: false),
    FormGroup('Restarts and updates', [
      'restart',
      'restartDelay',
      'restartMax',
      'restartWindow',
      'parallelism',
      'delay',
      'onFailure',
      'order',
    ], open: false),
    FormGroup('Labels', ['labels', 'boxLabels'], open: false),
  ],
);

/// `5s`, `2m` or `1h30m` as nanoseconds.
int? readSpan(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  if (!RegExp(r'^(\d+(ms|s|m|h))+$').hasMatch(t)) {
    throw FormatException('“$t” isn’t a time. Write it like 10s, 2m or 1h30m');
  }
  const units = {'ms': 1000000, 's': 1000000000, 'm': 60000000000, 'h': 3600000000000};
  return RegExp(r'(\d+)(ms|s|m|h)').allMatches(t).fold<int>(0, (a, m) => a + int.parse(m[1]!) * units[m[2]]!);
}

String writeSpan(num ns) {
  if (ns <= 0) return '';
  var s = ns ~/ 1000000000;
  if (s == 0) return '${ns ~/ 1000000}ms';
  final out = StringBuffer();
  for (final (unit, size) in [('h', 3600), ('m', 60), ('s', 1)]) {
    if (s >= size) out.write('${s ~/ size}$unit');
    s %= size;
  }
  return '$out';
}

/// Makes a service or changes one.
class ServiceFormScreen extends StatelessWidget {
  const ServiceFormScreen({super.key, required this.system, required this.env, this.service, this.networks = const {}});

  final String system;
  final Env env;
  final J? service;

  /// The names of networks by their IDs.
  final Map<String, String> networks;

  @override
  Widget build(BuildContext context) {
    final s = service, spec = s?.obj('Spec') ?? const J({});
    final name = spec.str('Name');
    return FieldsFormScreen(
      system: system,
      title: s == null ? 'New service' : 'Edit $name',
      submit: s == null ? 'Create' : 'Save',
      typeKey: 'mode',
      place: env.place,
      fields: [..._fields, if (s == null) ...accessFields(context, system)],
      plan: FormPlan(
        groups: [..._plan.groups, if (s == null) accessGroup],
        hidden: {if (s != null) 'Name'},
        note: s == null ? null : 'Copies whose settings change are made again, one after the other',
      ),
      preset: s == null ? const {'mode': 'replicated', 'replicas': '1'} : serviceValues(spec, networks),
      onSubmit: (context, v) async {
        // What can go wrong with the text is said before anything is sent.
        try {
          applyService({...spec.raw}, v, const {}, const {}, const {});
        } on FormatException catch (e) {
          showMessage(context, e.message);
          return false;
        }
        final title = s == null ? '${v['Name']}' : name;
        return runSystemAction(
          context,
          SystemAction(
            system: system,
            id: 'service:$title',
            label: s == null ? 'Create $title' : 'Change $title',
            done: s == null ? '$title is made' : '$title is being updated',
            run: (client) async {
              Future<Map<String, String>> ids(String path, String Function(J j) of, String key) async => {
                for (final j in jList(await client.get(env.docker(path)))) of(j): j.str(key),
              };
              final nets = await ids('/networks', (j) => j.str('Name'), 'Id');
              final configs = await ids('/configs', (j) => j.obj('Spec').str('Name'), 'ID');
              final secrets = await ids('/secrets', (j) => j.obj('Spec').str('Name'), 'ID');
              final registry = '${v['registry'] ?? ''}';
              if (s != null) {
                await updateService(
                  client,
                  env,
                  s.str('ID'),
                  (spec) => applyService(spec, v, nets, configs, secrets),
                  registry: registry,
                );
                return null;
              }
              final body = <String, dynamic>{};
              applyService(body, v, nets, configs, secrets);
              final made = await client.send(
                'POST',
                env.docker('/services/create'),
                body: body,
                headers: registryHeader(registry),
              );
              final access = accessOf(v);
              if (access != null && client is PortainerClient) await applyAccess(client, made, access);
              return null;
            },
          ),
        );
      },
    );
  }
}

/// The settings of a service as the form shows them.
Map<String, Object?> serviceValues(J spec, Map<String, String> networks) {
  final t = spec.obj('TaskTemplate'), c = t.obj('ContainerSpec'), r = t.obj('Resources');
  final update = spec.obj('UpdateConfig'), policy = t.obj('RestartPolicy');
  String cpus(J j) => j.number('NanoCPUs') > 0 ? '${j.number('NanoCPUs') / 1e9}' : '';
  List<String> kept(String key, String id) => [
    for (final e in c.objs(key))
      printProps({
        'name': e.str(id),
        'target': e.obj('File').str('Name') == e.str(id) ? '' : e.obj('File').str('Name'),
        if (e.obj('File').has('Mode')) 'mode': '0${e.obj('File').integer('Mode').toRadixString(8)}',
        'uid': e.obj('File').str('UID') == '0' ? '' : e.obj('File').str('UID'),
        'gid': e.obj('File').str('GID') == '0' ? '' : e.obj('File').str('GID'),
      }, _kept('x').parts),
  ];
  return {
    'Name': spec.str('Name'),
    'image': imageName(c.str('Image')),
    'mode': spec.obj('Mode').has('Global') ? 'global' : 'replicated',
    'replicas': '${spec.obj('Mode').obj('Replicated').integer('Replicas', 1)}',
    'ports': [
      for (final p in spec.obj('EndpointSpec').objs('Ports'))
        printProps({
          'host': p.integer('PublishedPort') > 0 ? '${p.integer('PublishedPort')}' : '',
          'container': '${p.integer('TargetPort')}',
          'protocol': p.str('Protocol', 'tcp'),
          'mode': p.str('PublishMode', 'ingress'),
        }, _port.parts),
    ],
    'networks': [for (final n in t.objs('Networks')) networks[n.str('Target')] ?? n.str('Target')],
    'hosts': c.strs('Hosts').join('\n'),
    'mounts': [
      for (final m in c.objs('Mounts'))
        if (const {'volume', 'bind', ''}.contains(m.str('Type')))
          printProps({
            'source': m.str('Source'),
            'target': m.str('Target'),
            if (m.boolean('ReadOnly')) 'readonly': '1',
          }, _mount.parts),
    ],
    'configs': kept('Configs', 'ConfigName'),
    'secrets': kept('Secrets', 'SecretName'),
    'env': c.strs('Env').join('\n'),
    'command': joinCommand(c.strs('Args')),
    'entrypoint': joinCommand(c.strs('Command')),
    'workdir': c.str('Dir'),
    'user': c.str('User'),
    'logDriver': t.obj('LogDriver').str('Name'),
    'logOptions': writePairs(t.obj('LogDriver').strMap('Options')),
    'labels': writePairs(spec.strMap('Labels')),
    'boxLabels': writePairs(c.strMap('Labels')),
    'cpus': cpus(r.obj('Limits')),
    'memory': writeBytes(r.obj('Limits').number('MemoryBytes')),
    'cpusKept': cpus(r.obj('Reservations')),
    'memoryKept': writeBytes(r.obj('Reservations').number('MemoryBytes')),
    'constraints': t.obj('Placement').strs('Constraints').join('\n'),
    'spread': t.obj('Placement').objs('Preferences').map((p) => p.obj('Spread').str('SpreadDescriptor')).join(', '),
    if (policy.has('Condition')) 'restart': policy.str('Condition'),
    'restartDelay': writeSpan(policy.number('Delay')),
    if (policy.integer('MaxAttempts') > 0) 'restartMax': '${policy.integer('MaxAttempts')}',
    'restartWindow': writeSpan(policy.number('Window')),
    if (update.has('Parallelism')) 'parallelism': '${update.integer('Parallelism')}',
    'delay': writeSpan(update.number('Delay')),
    if (update.has('FailureAction')) 'onFailure': update.str('FailureAction'),
    if (update.has('Order')) 'order': update.str('Order'),
  };
}

/// Puts what the form holds into [spec] and keeps what it doesn't show.
/// [networks], [configs] and [secrets] are IDs by name.
void applyService(
  Map<String, dynamic> spec,
  Map<String, Object?> v,
  Map<String, String> networks,
  Map<String, String> configs,
  Map<String, String> secrets,
) {
  String t(String k) => '${v[k] ?? ''}'.trim();
  List<String> lines(String k) => [
    for (final l in '${v[k] ?? ''}'.split('\n'))
      if (l.trim().isNotEmpty) l.trim(),
  ];
  List<String> list(String k) => v[k] is List ? [for (final e in v[k]! as List) '$e'] : const [];
  int size(String k) =>
      t(k).isEmpty ? 0 : readBytes(t(k)) ?? (throw FormatException('“${t(k)}” isn’t a size. Write it like 512m or 2g'));
  Map<String, dynamic> part(Map<String, dynamic> of, String key) => of[key] = {...J.of(of[key]).raw};

  if (t('Name').isNotEmpty) spec['Name'] = t('Name');
  spec['Labels'] = readPairs('${v['labels'] ?? ''}');
  final mode = J.of(spec['Mode']);
  if (!mode.has('ReplicatedJob') && !mode.has('GlobalJob')) {
    spec['Mode'] = t('mode') == 'global'
        ? {'Global': <String, dynamic>{}}
        : {
            'Replicated': {'Replicas': int.tryParse(t('replicas')) ?? 1},
          };
  }
  final task = part(spec, 'TaskTemplate'), box = part(task, 'ContainerSpec');
  final image = t('image');
  // The digest stays as long as the image does, so that nothing is pulled
  // only because a label changed.
  if (imageName('${box['Image'] ?? ''}') != image) box['Image'] = image;
  box.addAll({
    'Env': lines('env'),
    'Hosts': lines('hosts'),
    'Labels': readPairs('${v['boxLabels'] ?? ''}'),
    'Dir': t('workdir'),
    'User': t('user'),
    'Args': t('command').isEmpty ? null : splitCommand(t('command')),
    'Command': t('entrypoint').isEmpty ? null : splitCommand(t('entrypoint')),
  });
  final oldMounts = J(box).objs('Mounts');
  box['Mounts'] = [
    for (final m in oldMounts)
      if (!const {'volume', 'bind', ''}.contains(m.str('Type'))) m.raw,
    for (final raw in list('mounts'))
      if (parseProps(raw, _mount.parts) case final m)
        {
          // Options of a volume that the form doesn't show.
          ...?oldMounts.where((o) => o.str('Target') == m['target'] && o.str('Source') == m['source']).firstOrNull?.raw,
          'Type': (m['source'] ?? '').startsWith('/') ? 'bind' : 'volume',
          'Source': m['source'] ?? '',
          'Target': m['target'] ?? '',
          'ReadOnly': const {'1', 'true'}.contains(m['readonly']),
        },
  ];
  List<Map<String, Object?>> kept(String field, String key, Map<String, String> ids, bool secret) => [
    for (final raw in list(field))
      if (parseProps(raw, _kept('x').parts) case final m)
        {
          '${key}Name': m['name'],
          '${key}ID': ids[m['name']] ?? '',
          'File': {
            'Name': (m['target'] ?? '').isNotEmpty ? m['target'] : (secret ? m['name'] : '/${m['name']}'),
            'UID': (m['uid'] ?? '').isEmpty ? '0' : m['uid'],
            'GID': (m['gid'] ?? '').isEmpty ? '0' : m['gid'],
            'Mode':
                int.tryParse((m['mode'] ?? '').isEmpty ? '444' : m['mode']!, radix: 8) ??
                (throw FormatException('“${m['mode']}” aren’t rights. Write them like 0444')),
          },
        },
  ];
  box['Configs'] = kept('configs', 'Config', configs, false);
  box['Secrets'] = kept('secrets', 'Secret', secrets, true);

  final limits = {
    if ((double.tryParse(t('cpus')) ?? 0) > 0) 'NanoCPUs': (double.parse(t('cpus')) * 1e9).round(),
    if (size('memory') > 0) 'MemoryBytes': size('memory'),
  };
  final reserved = {
    if ((double.tryParse(t('cpusKept')) ?? 0) > 0) 'NanoCPUs': (double.parse(t('cpusKept')) * 1e9).round(),
    if (size('memoryKept') > 0) 'MemoryBytes': size('memoryKept'),
  };
  Map<String, dynamic> without(Object? old) => {...J.of(old).raw}
    ..remove('NanoCPUs')
    ..remove('MemoryBytes');
  final resources = part(task, 'Resources');
  resources['Limits'] = {...without(resources['Limits']), ...limits};
  resources['Reservations'] = {...without(resources['Reservations']), ...reserved};
  final placement = part(task, 'Placement');
  placement['Constraints'] = lines('constraints');
  placement['Preferences'] = [
    for (final s in t('spread').split(','))
      if (s.trim().isNotEmpty)
        {
          'Spread': {'SpreadDescriptor': s.trim()},
        },
  ];
  final restart = part(task, 'RestartPolicy');
  restart['Condition'] = t('restart').isEmpty ? 'any' : t('restart');
  restart['Delay'] = readSpan(t('restartDelay')) ?? 5000000000;
  restart['MaxAttempts'] = int.tryParse(t('restartMax')) ?? 0;
  restart['Window'] = readSpan(t('restartWindow')) ?? 0;
  final oldNetworks = J(task).objs('Networks');
  task['Networks'] = [
    for (final n in list('networks'))
      {
        ...?oldNetworks.where((o) => o.str('Target') == (networks[n] ?? n)).firstOrNull?.raw,
        'Target': networks[n] ?? n,
      },
  ];
  if (t('logDriver').isEmpty) {
    task.remove('LogDriver');
  } else {
    task['LogDriver'] = {'Name': t('logDriver'), 'Options': readPairs('${v['logOptions'] ?? ''}')};
  }
  final update = part(spec, 'UpdateConfig');
  update['Parallelism'] = int.tryParse(t('parallelism')) ?? 1;
  update['Delay'] = readSpan(t('delay')) ?? 0;
  update['FailureAction'] = t('onFailure').isEmpty ? 'pause' : t('onFailure');
  update['Order'] = t('order').isEmpty ? 'stop-first' : t('order');
  int port(String? text) {
    final n = int.tryParse(text ?? '');
    if (n == null || n < 1 || n > 65535) throw FormatException('“${text ?? ''}” isn’t a port');
    return n;
  }

  final endpoint = part(spec, 'EndpointSpec');
  endpoint['Ports'] = [
    for (final raw in list('ports'))
      if (parseProps(raw, _port.parts) case final p)
        {
          'Protocol': p['protocol'] ?? 'tcp',
          'PublishMode': p['mode'] ?? 'ingress',
          'TargetPort': port(p['container']),
          if ((p['host'] ?? '').isNotEmpty) 'PublishedPort': port(p['host']),
        },
  ];
}
