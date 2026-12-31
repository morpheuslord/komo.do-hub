import 'package:flutter/material.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/util/json.dart';
import '../../core/system_client.dart';
import '../../forms/field_spec.dart';
import '../../forms/fields_form_screen.dart';
import '../../forms/form_model.dart';
import '../console.dart' show joinCommand, splitCommand;
import '../models.dart';
import 'kube.dart';
import 'network.dart' show pathSpec, rulesOf;

/// A rule that adds pods while they are busy.
Map<String, Object?> scalerOf({
  required String kind,
  required String app,
  required String namespace,
  required int min,
  required int max,
  required int cpu,
}) => {
  'apiVersion': 'autoscaling/v2',
  'kind': 'HorizontalPodAutoscaler',
  'metadata': {'name': app, 'namespace': namespace},
  'spec': {
    'minReplicas': min,
    'maxReplicas': max < min ? min : max,
    'scaleTargetRef': {'apiVersion': 'apps/v1', 'kind': kind, 'name': app},
    'metrics': [
      {
        'type': 'Resource',
        'resource': {
          'name': 'cpu',
          'target': {'type': 'Utilization', 'averageUtilization': cpu},
        },
      },
    ],
  },
};

const _portSpec = FieldSpec(
  'port',
  kind: FieldKind.props,
  parts: [
    FieldSpec('container', label: 'Port inside', kind: FieldKind.integer, optional: false),
    FieldSpec('service', label: 'Port of the service', kind: FieldKind.integer, help: 'The same when empty'),
    FieldSpec('node', label: 'Port on every node', kind: FieldKind.integer, help: '30000 to 32767, or picked for you'),
    FieldSpec('protocol', label: 'Protocol', kind: FieldKind.choice, options: ['TCP', 'UDP', 'SCTP'], fallback: 'TCP'),
  ],
);

const _volumeSpec = FieldSpec(
  'volume',
  kind: FieldKind.props,
  parts: [
    FieldSpec('path', label: 'Folder inside', hint: '/data', optional: false),
    FieldSpec('claim', label: 'Volume claim that is there', help: 'Or give a size for a new one'),
    FieldSpec('size', label: 'Size of a new one', hint: '5Gi'),
    FieldSpec('class', label: 'Storage class', help: 'The usual one when empty'),
  ],
);

/// Where on the web an app answers.
const _addressSpec = FieldSpec(
  'address',
  kind: FieldKind.props,
  parts: [
    FieldSpec('host', label: 'Host', hint: 'shop.example.com', help: 'Every host when empty'),
    FieldSpec('path', label: 'Path', fallback: '/'),
    FieldSpec('port', label: 'Port of the service', kind: FieldKind.integer, help: 'Its first one when empty'),
  ],
);

const _nodeFields = [
  FieldSpec('nodes', label: 'Nodes with these labels', multiline: true, hint: 'disk=ssd'),
  FieldSpec(
    'nodesRule',
    label: 'It runs',
    kind: FieldKind.choice,
    options: ['must', 'prefer'],
    optionLabels: {'must': 'Only on those', 'prefer': 'There when there is room'},
    fallback: 'must',
  ),
];

const _addressFields = [
  FieldSpec(
    'hosts',
    label: 'Web addresses',
    kind: FieldKind.list,
    item: _addressSpec,
    help: 'An ingress sends them to the ports above',
  ),
  FieldSpec('ingressClass', label: 'Ingress class', format: 'kube-ingress-class'),
  FieldSpec('tls', label: 'Secret with their certificate', format: 'kube-tls-secret'),
];

/// Where pods may run, by the labels of nodes.
Map<String, Object?> placementOf(Map<String, Object?> v) {
  final nodes = readPairs(_t(v, 'nodes').replaceAll(',', '\n'));
  if (nodes.isEmpty) return const {};
  if (_t(v, 'nodesRule') != 'prefer') return {'nodeSelector': nodes};
  return {
    'affinity': {
      'nodeAffinity': {
        'preferredDuringSchedulingIgnoredDuringExecution': [
          for (final e in nodes.entries)
            {
              'weight': 1,
              'preference': {
                'matchExpressions': [
                  {
                    'key': e.key,
                    'operator': 'In',
                    'values': [e.value],
                  },
                ],
              },
            },
        ],
      },
    },
  };
}

String _t(Map<String, Object?> v, String k) => '${v[k] ?? ''}'.trim();
List<String> _list(Object? v) => [for (final e in v is List ? v : const <Object?>[]) '$e'];

/// Lines of a form as Kubernetes wants its variables.
List<Map<String, Object?>> envOf(String text) => [
  for (final e in readPairs(text).entries) {'name': e.key, 'value': e.value},
];

Map<String, Object?> _limits(Map<String, Object?> v) {
  final ask = {
    if (_t(v, 'cpuRequest').isNotEmpty) 'cpu': _t(v, 'cpuRequest'),
    if (_t(v, 'memoryRequest').isNotEmpty) 'memory': _t(v, 'memoryRequest'),
  };
  final most = {
    if (_t(v, 'cpuLimit').isNotEmpty) 'cpu': _t(v, 'cpuLimit'),
    if (_t(v, 'memoryLimit').isNotEmpty) 'memory': _t(v, 'memoryLimit'),
  };
  return {if (ask.isNotEmpty) 'requests': ask, if (most.isNotEmpty) 'limits': most};
}

const _resourceFields = [
  FieldSpec('cpuRequest', label: 'CPU it is promised', hint: '100m', help: '1000m is one core'),
  FieldSpec('memoryRequest', label: 'Memory it is promised', hint: '128Mi'),
  FieldSpec('cpuLimit', label: 'CPU at most', hint: '500m'),
  FieldSpec('memoryLimit', label: 'Memory at most', hint: '512Mi', help: 'Above it, the container is ended'),
];

/// Every object a new app is made of, in the order they are sent.
List<(Kind, Map<String, Object?>)> manifestsOf(Map<String, Object?> v, {required String owner}) {
  final name = _t(v, 'name'), ns = _t(v, 'namespace'), kind = _t(v, 'kind').isEmpty ? 'Deployment' : _t(v, 'kind');
  final labels = {'app': name};
  final marks = {
    'app': name,
    'io.portainer.kubernetes.application.name': name,
    'io.portainer.kubernetes.application.stack': _t(v, 'stack').isEmpty ? name : _t(v, 'stack'),
    if (owner.isNotEmpty) ownerLabel: owner,
  };
  Map<String, Object?> meta(String n) => {'name': n, 'namespace': ns, 'labels': marks};
  final out = <(Kind, Map<String, Object?>)>[];

  final ports = [
    for (final raw in _list(v['ports']))
      if (parseProps(raw, _portSpec.parts) case final p when int.tryParse(p['container'] ?? '') != null)
        (
          int.parse(p['container']!),
          int.tryParse(p['service'] ?? '') ?? int.parse(p['container']!),
          int.tryParse(p['node'] ?? ''),
          p['protocol'] ?? 'TCP',
        ),
  ];
  final publish = _t(v, 'publish').isEmpty ? 'ClusterIP' : _t(v, 'publish');
  if (ports.isNotEmpty) out.add((Kind.service, serviceOf(name, meta(name), labels, publish, ports)));

  final mounts = <Map<String, Object?>>[], volumes = <Map<String, Object?>>[], claims = <Map<String, Object?>>[];
  for (final (i, raw) in _list(v['volumes']).indexed) {
    final p = parseProps(raw, _volumeSpec.parts);
    if ((p['path'] ?? '').isEmpty) continue;
    final had = p['claim'] ?? '', volume = had.isEmpty ? '$name-data-$i' : 'claim-$i';
    mounts.add({'name': volume, 'mountPath': p['path']});
    final spec = {
      'accessModes': ['ReadWriteOnce'],
      if ((p['class'] ?? '').isNotEmpty) 'storageClassName': p['class'],
      'resources': {
        'requests': {'storage': (p['size'] ?? '').isEmpty ? '1Gi' : p['size']},
      },
    };
    if (had.isNotEmpty || kind != 'StatefulSet') {
      if (had.isEmpty) {
        out.add((
          Kind.claim,
          {'apiVersion': 'v1', 'kind': 'PersistentVolumeClaim', 'metadata': meta(volume), 'spec': spec},
        ));
      }
      volumes.add({
        'name': volume,
        'persistentVolumeClaim': {'claimName': had.isEmpty ? volume : had},
      });
    } else {
      // Each pod of a stateful set gets one of its own.
      claims.add({
        'metadata': {'name': volume, 'labels': marks},
        'spec': spec,
      });
    }
  }

  final resources = _limits(v);
  final container = {
    'name': name,
    'image': _t(v, 'image'),
    if (splitCommand(_t(v, 'command')).isNotEmpty) 'command': splitCommand(_t(v, 'command')),
    if (splitCommand(_t(v, 'args')).isNotEmpty) 'args': splitCommand(_t(v, 'args')),
    if (envOf(_t(v, 'env')).isNotEmpty) 'env': envOf('${v['env'] ?? ''}'),
    if (_list(v['configMaps']).isNotEmpty || _list(v['secrets']).isNotEmpty)
      'envFrom': [
        for (final c in _list(v['configMaps']))
          {
            'configMapRef': {'name': c},
          },
        for (final s in _list(v['secrets']))
          {
            'secretRef': {'name': s},
          },
      ],
    if (ports.isNotEmpty)
      'ports': [
        for (final p in ports) {'containerPort': p.$1, 'protocol': p.$4},
      ],
    if (resources.isNotEmpty) 'resources': resources,
    if (mounts.isNotEmpty) 'volumeMounts': mounts,
  };
  if (kind == 'StatefulSet' && ports.isEmpty) {
    // It needs one so that its pods have names.
    out.add((
      Kind.service,
      {
        'apiVersion': 'v1',
        'kind': 'Service',
        'metadata': meta(name),
        'spec': {'clusterIP': 'None', 'selector': labels},
      },
    ));
  }
  out.add((
    Kind.named(kind)!,
    {
      'apiVersion': 'apps/v1',
      'kind': kind,
      'metadata': {
        ...meta(name),
        if (_t(v, 'note').isNotEmpty) 'annotations': {noteAnnotation: _t(v, 'note')},
      },
      'spec': {
        if (kind != 'DaemonSet') 'replicas': int.tryParse(_t(v, 'replicas')) ?? 1,
        if (kind == 'StatefulSet') 'serviceName': name,
        'selector': {'matchLabels': labels},
        // Portainer stops every pod for an update. This keeps it reachable.
        if (kind == 'Deployment')
          'strategy': {
            'type': 'RollingUpdate',
            'rollingUpdate': {'maxUnavailable': '25%', 'maxSurge': '25%'},
          },
        'template': {
          'metadata': {'labels': marks},
          'spec': {
            'containers': [container],
            if (volumes.isNotEmpty) 'volumes': volumes,
            if (_t(v, 'registry').isNotEmpty)
              'imagePullSecrets': [
                {'name': 'registry-${_t(v, 'registry')}'},
              ],
            ...placementOf(v),
          },
        },
        if (claims.isNotEmpty) 'volumeClaimTemplates': claims,
      },
    },
  ));
  if (ingressOf(name, meta(name), v, ports) case final ingress?) out.add((Kind.ingress, ingress));
  final max = int.tryParse(_t(v, 'maxPods')) ?? 0;
  if (max > 0 && kind != 'DaemonSet') {
    out.add((
      Kind.scaler,
      scalerOf(
        kind: kind,
        app: name,
        namespace: ns,
        min: int.tryParse(_t(v, 'replicas')) ?? 1,
        max: max,
        cpu: int.tryParse(_t(v, 'busyCpu')) ?? 50,
      ),
    ));
  }
  return out;
}

Map<String, Object?> serviceOf(
  String name,
  Map<String, Object?> meta,
  Map<String, String> selector,
  String type,
  List<(int, int, int?, String)> ports,
) => {
  'apiVersion': 'v1',
  'kind': 'Service',
  'metadata': meta,
  'spec': {
    'type': type,
    'selector': selector,
    'ports': [
      for (final (i, p) in ports.indexed)
        {
          'name': 'port-$i',
          'port': p.$2,
          'targetPort': p.$1,
          'protocol': p.$4,
          if (type != 'ClusterIP' && p.$3 != null) 'nodePort': p.$3,
        },
    ],
  },
};

/// The ingress for the addresses in [v], or null without any.
Map<String, Object?>? ingressOf(
  String service,
  Map<String, Object?> meta,
  Map<String, Object?> v,
  List<(int, int, int?, String)> ports,
) {
  final className = _t(v, 'ingressClass'), tls = _t(v, 'tls');
  if (ports.isEmpty) return null;
  final rules = rulesOf([
    for (final raw in _list(v['hosts']))
      if (parseProps(raw, _addressSpec.parts) case final p)
        printProps({
          'host': p['host'] ?? '',
          'path': (p['path'] ?? '').isEmpty ? '/' : p['path']!,
          'service': service,
          'port': (p['port'] ?? '').isEmpty ? '${ports.first.$2}' : p['port']!,
        }, pathSpec.parts),
  ]);
  if (rules.isEmpty) return null;
  final hosts = [for (final r in rules) ?r['host']];
  return {
    'apiVersion': 'networking.k8s.io/v1',
    'kind': 'Ingress',
    'metadata': meta,
    'spec': {
      if (className.isNotEmpty) 'ingressClassName': className,
      if (tls.isNotEmpty)
        'tls': [
          {if (hosts.isNotEmpty) 'hosts': hosts, 'secretName': tls},
        ],
      'rules': rules,
    },
  };
}

/// Sends [parts] in their order. When one is refused, those already made are
/// taken away again, so nothing half made stays.
Future<void> createAll(SystemClient client, Env env, String ns, List<(Kind, Map<String, Object?>)> parts) async {
  for (final (k, body) in parts) {
    await client.send('POST', env.kube(k.list(ns)), query: const {'dryRun': 'All'}, body: body);
  }
  final made = <(Kind, String)>[];
  try {
    for (final (k, body) in parts) {
      await client.post(env.kube(k.list(ns)), body: body);
      made.add((k, J.of(body['metadata']).str('name')));
    }
  } on Object {
    for (final (k, n) in made.reversed) {
      try {
        await client.delete(env.kube(k.path(ns, n)));
      } on Object {
        // The first problem is what the person has to know.
      }
    }
    rethrow;
  }
}

final kubeName = RegExp(r'^[a-z]([a-z0-9-]{0,61}[a-z0-9])?$');

/// Makes an app from a form.
class AppFormScreen extends StatelessWidget {
  const AppFormScreen({super.key, required this.system, required this.env, this.namespace = ''});

  final String system;
  final Env env;
  final String namespace;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'New app',
    submit: 'Create',
    typeKey: 'kind',
    place: env.place,
    preset: {
      'kind': 'Deployment',
      'namespace': namespace.isEmpty ? 'default' : namespace,
      'replicas': '1',
      'publish': 'ClusterIP',
    },
    fields: const [
      FieldSpec('name', label: 'Name', hint: 'shop', optional: false),
      FieldSpec('namespace', label: 'Namespace', format: 'kube-namespace', optional: false),
      FieldSpec('image', label: 'Image', hint: 'nginx:latest', optional: false),
      FieldSpec(
        'registry',
        label: 'Registry with its login',
        format: 'registry',
        help: 'It must be open to the namespace',
      ),
      FieldSpec(
        'kind',
        label: 'How it runs',
        kind: FieldKind.choice,
        optional: false,
        options: ['Deployment', 'StatefulSet', 'DaemonSet'],
        optionLabels: {
          'Deployment': 'Equal pods that share their data',
          'StatefulSet': 'Pods with a name and data of their own',
          'DaemonSet': 'One pod on every node',
        },
      ),
      FieldSpec(
        'replicas',
        label: 'How many pods',
        kind: FieldKind.integer,
        min: 0,
        types: ['Deployment', 'StatefulSet'],
      ),
      FieldSpec('env', label: 'Variables', multiline: true, secret: true, hint: 'KEY=value'),
      FieldSpec(
        'configMaps',
        label: 'All entries of these config maps',
        kind: FieldKind.list,
        format: 'kube-configmap',
      ),
      FieldSpec('secrets', label: 'All entries of these secrets', kind: FieldKind.list, format: 'kube-secret'),
      FieldSpec('command', label: 'Command', multiline: true, help: 'In place of the one of the image'),
      FieldSpec('args', label: 'Its arguments', multiline: true),
      FieldSpec('volumes', label: 'Folders that are kept', kind: FieldKind.list, item: _volumeSpec),
      ..._resourceFields,
      FieldSpec('ports', label: 'Ports', kind: FieldKind.list, item: _portSpec),
      FieldSpec(
        'publish',
        label: 'Who reaches them',
        kind: FieldKind.choice,
        options: ['ClusterIP', 'NodePort', 'LoadBalancer'],
        optionLabels: {
          'ClusterIP': 'Only the cluster',
          'NodePort': 'Everyone, on a port of every node',
          'LoadBalancer': 'Everyone, through a load balancer',
        },
      ),
      ..._addressFields,
      FieldSpec(
        'maxPods',
        label: 'Up to so many pods when busy',
        kind: FieldKind.integer,
        types: ['Deployment', 'StatefulSet'],
      ),
      FieldSpec(
        'busyCpu',
        label: 'Busy above so many percent CPU',
        kind: FieldKind.integer,
        fallback: 50,
        types: ['Deployment', 'StatefulSet'],
      ),
      ..._nodeFields,
      FieldSpec('stack', label: 'Stack', help: 'Groups apps in Portainer. The name of the app when empty'),
      FieldSpec('note', label: 'Note', multiline: true),
    ],
    plan: const FormPlan(
      groups: [
        FormGroup('App', ['name', 'namespace', 'image', 'registry', 'kind', 'replicas']),
        FormGroup('Reached at', ['ports', 'publish', 'hosts', 'ingressClass', 'tls']),
        FormGroup('Settings and data', ['env', 'configMaps', 'secrets', 'volumes']),
        FormGroup('Limits', [
          'cpuRequest',
          'memoryRequest',
          'cpuLimit',
          'memoryLimit',
          'maxPods',
          'busyCpu',
        ], open: false),
        FormGroup('Where it runs', ['nodes', 'nodesRule'], open: false),
      ],
    ),
    onSubmit: (context, v) async {
      if (!kubeName.hasMatch(_t(v, 'name'))) {
        throw const ClientException('A name starts with a small letter and has only small letters, digits and -');
      }
      return kubeAction(
        context,
        system: system,
        env: env,
        id: 'create:${_t(v, 'namespace')}/${_t(v, 'name')}',
        label: 'Create ${_t(v, 'name')}',
        done: '${_t(v, 'name')} is made and starts',
        run: (client) async {
          final me = J.of(await client.get('/users/me')).str('Username');
          await createAll(client, env, _t(v, 'namespace'), manifestsOf(v, owner: ownerOf(me)));
          return null;
        },
      );
    },
  );
}

/// A user name as a label takes it.
String ownerOf(String user) {
  final s = user.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '.');
  return (s.length > 63 ? s.substring(0, 63) : s).replaceAll(RegExp(r'^[^A-Za-z0-9]+|[^A-Za-z0-9]+$'), '');
}

/// Changes the image, variables and limits of one container.
class EditContainerScreen extends StatelessWidget {
  const EditContainerScreen({
    super.key,
    required this.system,
    required this.env,
    required this.kind,
    required this.namespace,
    required this.app,
    required this.container,
  });

  final String system;
  final Env env;
  final Kind kind;
  final String namespace;
  final String app;
  final J container;

  @override
  Widget build(BuildContext context) {
    final c = container, name = c.str('name'), res = c.obj('resources');
    final all = c.objs('env');
    final plain = {
      for (final e in all)
        if (!e.has('valueFrom')) e.str('name'): e.str('value'),
    };
    final linked = [
      for (final e in all)
        if (e.has('valueFrom')) e.str('name'),
    ];
    return FieldsFormScreen(
      system: system,
      title: name,
      submit: 'Save',
      place: {...env.place, 'namespace': namespace},
      fields: [
        const FieldSpec('image', label: 'Image', optional: false),
        const FieldSpec(
          'pull',
          label: 'Get the image',
          kind: FieldKind.choice,
          options: ['Always', 'IfNotPresent', 'Never'],
          optionLabels: {'Always': 'At every start', 'IfNotPresent': 'When the node lacks it', 'Never': 'Never'},
        ),
        const FieldSpec('env', label: 'Variables', multiline: true, hint: 'KEY=value', secret: true),
        const FieldSpec(
          'configMaps',
          label: 'All entries of these config maps',
          kind: FieldKind.list,
          format: 'kube-configmap',
        ),
        const FieldSpec('secrets', label: 'All entries of these secrets', kind: FieldKind.list, format: 'kube-secret'),
        const FieldSpec('command', label: 'Command', multiline: true, help: 'In place of the one of the image'),
        const FieldSpec('args', label: 'Arguments', multiline: true),
        ..._resourceFields,
      ],
      preset: {
        'image': c.str('image'),
        'pull': c.str('imagePullPolicy'),
        'env': writePairs(plain),
        'configMaps': [
          for (final e in c.objs('envFrom'))
            if (e.obj('configMapRef').str('name').isNotEmpty) e.obj('configMapRef').str('name'),
        ],
        'secrets': [
          for (final e in c.objs('envFrom'))
            if (e.obj('secretRef').str('name').isNotEmpty) e.obj('secretRef').str('name'),
        ],
        'command': joinCommand(c.strs('command')),
        'args': joinCommand(c.strs('args')),
        'cpuRequest': res.obj('requests').str('cpu'),
        'memoryRequest': res.obj('requests').str('memory'),
        'cpuLimit': res.obj('limits').str('cpu'),
        'memoryLimit': res.obj('limits').str('memory'),
      },
      plan: FormPlan(
        groups: const [
          FormGroup('Container', ['image', 'pull', 'env', 'configMaps', 'secrets']),
          FormGroup('Limits', ['cpuRequest', 'memoryRequest', 'cpuLimit', 'memoryLimit']),
          FormGroup('Command', ['command', 'args'], open: false),
        ],
        note: linked.isEmpty
            ? 'Probes, volumes and the rest are in the YAML of the app'
            : '${linked.join(', ')} come from a config map or secret and stay as they are. Probes, volumes and the '
                  'rest are in the YAML of the app',
      ),
      onSubmit: (context, v) => kubeAction(
        context,
        system: system,
        env: env,
        id: 'edit:$namespace/$app',
        label: 'Change $app',
        confirm: 'New pods with these settings replace the ones that run now',
        confirmLabel: 'Change',
        done: '$app changes',
        run: (client) async {
          final path = env.kube(kind.path(namespace, app));
          final now = J.of(await client.get(path));
          final list = now.obj('spec').obj('template').obj('spec').objs('containers');
          final i = list.indexWhere((e) => e.str('name') == name);
          if (i < 0) throw StateError('no container $name');
          final next = editedContainer(list[i], v, keep: linked.toSet());
          // The whole container, so that what was cleared goes too. The test
          // makes the cluster refuse when someone changed it meanwhile.
          final at = '/spec/template/spec/containers/$i';
          await kubePatch(client, path, [
            {'op': 'test', 'path': at, 'value': list[i].raw},
            {'op': 'replace', 'path': at, 'value': next},
          ], type: jsonPatch);
          return null;
        },
      ),
    );
  }
}

/// A container with the values of the form in it, and everything the form
/// doesn't show as it was.
Map<String, Object?> editedContainer(J now, Map<String, Object?> v, {Set<String> keep = const {}}) {
  final next = {...now.raw};
  void put(String key, Object? value, bool empty) => empty ? next.remove(key) : next[key] = value;
  next['image'] = _t(v, 'image');
  put('imagePullPolicy', _t(v, 'pull'), _t(v, 'pull').isEmpty);
  final env = [
    ...envOf('${v['env'] ?? ''}'),
    for (final e in now.objs('env'))
      if (keep.contains(e.str('name'))) e.raw,
  ];
  put('env', env, env.isEmpty);
  if (v.containsKey('configMaps') || v.containsKey('secrets') || now.has('envFrom')) {
    final maps = _list(v['configMaps']), secrets = _list(v['secrets']);
    J? had(String ref, String name) => now.objs('envFrom').where((e) => e.obj(ref).str('name') == name).firstOrNull;
    final from = [
      for (final (ref, names) in [('configMapRef', maps), ('secretRef', secrets)])
        for (final n in names)
          // One that was there keeps its prefix.
          had(ref, n)?.raw ??
              {
                ref: {'name': n},
              },
    ];
    put('envFrom', from, from.isEmpty);
  }
  put('command', splitCommand(_t(v, 'command')), splitCommand(_t(v, 'command')).isEmpty);
  put('args', splitCommand(_t(v, 'args')), splitCommand(_t(v, 'args')).isEmpty);
  final had = now.obj('resources'), limits = _limits(v);
  final resources = {...had.raw};
  for (final k in ['requests', 'limits']) {
    // Others than CPU and memory, like a GPU, aren't in the form.
    final m = {...had.obj(k).raw}
      ..remove('cpu')
      ..remove('memory')
      ..addAll(J.of(limits[k]).raw);
    m.isEmpty ? resources.remove(k) : resources[k] = m;
  }
  put('resources', resources, resources.isEmpty);
  return next;
}

/// Gives an app a service, or an address on the web.
class PublishScreen extends StatelessWidget {
  const PublishScreen({
    super.key,
    required this.system,
    required this.env,
    required this.namespace,
    required this.app,
    required this.labels,
    required this.containers,
  });

  final String system;
  final Env env;
  final String namespace;
  final String app;
  final Map<String, String> labels;
  final List<J> containers;

  @override
  Widget build(BuildContext context) {
    final ports = [
      for (final c in containers)
        for (final p in c.objs('ports')) 'container=${p.integer('containerPort')}',
    ];
    // Labels that change with each version would lose the pods.
    final selector = {...labels}..remove('pod-template-hash');
    return FieldsFormScreen(
      system: system,
      title: 'Publish $app',
      submit: 'Publish',
      place: {...env.place, 'namespace': namespace},
      fields: const [
        FieldSpec('name', label: 'Name of the service', optional: false),
        FieldSpec('ports', label: 'Ports', kind: FieldKind.list, item: _portSpec, optional: false),
        FieldSpec(
          'publish',
          label: 'Who reaches it',
          kind: FieldKind.choice,
          optional: false,
          options: ['ClusterIP', 'NodePort', 'LoadBalancer'],
          optionLabels: {
            'ClusterIP': 'Only the cluster',
            'NodePort': 'Everyone, on a port of every node',
            'LoadBalancer': 'Everyone, through a load balancer',
          },
        ),
        ..._addressFields,
      ],
      preset: {'name': app, 'ports': ports, 'publish': 'ClusterIP'},
      onSubmit: (context, v) {
        final name = _t(v, 'name');
        final list = [
          for (final raw in _list(v['ports']))
            if (parseProps(raw, _portSpec.parts) case final p when int.tryParse(p['container'] ?? '') != null)
              (
                int.parse(p['container']!),
                int.tryParse(p['service'] ?? '') ?? int.parse(p['container']!),
                int.tryParse(p['node'] ?? ''),
                p['protocol'] ?? 'TCP',
              ),
        ];
        if (list.isEmpty) throw const ClientException('Give at least one port');
        final meta = {'name': name, 'namespace': namespace};
        return kubeAction(
          context,
          system: system,
          env: env,
          id: 'publish:$namespace/$name',
          label: 'Publish $app',
          done: '$app can be reached',
          run: (client) async {
            await createAll(client, env, namespace, [
              (Kind.service, serviceOf(name, meta, selector, _t(v, 'publish'), list)),
              if (ingressOf(name, meta, v, list) case final ingress?) (Kind.ingress, ingress),
            ]);
            return null;
          },
        );
      },
    );
  }
}

/// What to pick among for the settings of a cluster.
final kubePickers = <String, Picker>{
  'kube-namespace': (s) async => [
    for (final n in jList(await s.client.get('/kubernetes/${s.place['env']}/namespaces')))
      if (!n.boolean('IsSystem')) Choice(n.str('Name')),
  ],
  'kube-configmap': (s) => _names(s, Kind.configMap),
  'kube-secret': (s) => _names(s, Kind.secret),
  'kube-tls-secret': (s) => _names(s, Kind.secret, type: 'kubernetes.io/tls'),
  'kube-service': (s) => _names(s, Kind.service),
  'kube-ingress-class': (s) async => [
    for (final j
        in J
            .of(await s.client.get('/endpoints/${s.place['env']}/kubernetes/apis/networking.k8s.io/v1/ingressclasses'))
            .objs('items'))
      Choice(j.obj('metadata').str('name'), detail: j.obj('spec').str('controller')),
  ],
  'kube-storage-class': (s) async => [
    for (final j in jList(await s.client.get('/kubernetes/${s.place['env']}/storage_classes')))
      Choice(j.str('name'), detail: j.str('provisioner')),
  ],
};

Future<List<Choice>> _names(PickScope s, Kind kind, {String? type}) async {
  final ns = s['namespace'] ?? '';
  if (ns.isEmpty) return const [];
  return [
    for (final j in J.of(await s.client.get('/endpoints/${s.place['env']}/kubernetes${kind.list(ns)}')).objs('items'))
      if (type == null || j.str('type') == type) Choice(j.obj('metadata').str('name'), detail: j.str('type')),
  ];
}
