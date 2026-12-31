import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/format.dart';
import '../../../core/util/json.dart';
import '../../../ui/drawings/drawing.dart';
import '../../../ui/drawings/servers.dart';
import '../../../ui/icons.dart';
import '../../../ui/theme/tokens.dart';
import '../../../ui/widgets/feedback.dart';
import '../../../ui/widgets/status.dart';
import '../../../ui/widgets/surfaces.dart';
import '../../forms/field_spec.dart';
import '../../forms/fields_form_screen.dart';
import '../../forms/form_model.dart';
import '../../proxmox/words.dart';
import '../../state/system_api.dart';
import '../../ui/json_screen.dart';
import '../../ui/pages.dart';
import '../models.dart';
import 'apps.dart' show openApp;
import 'kube.dart';
import 'object_screen.dart';

/// One machine of the cluster.
class NodeInfo {
  const NodeInfo(this.j, [this.usage = const J({})]);

  final J j;

  /// From the metrics server.
  final J usage;

  J get meta => j.obj('metadata');
  J get status => j.obj('status');
  String get name => meta.str('name');
  Map<String, String> get labels => meta.strMap('labels');
  bool get paused => j.obj('spec').boolean('unschedulable');
  bool get drained => labels.containsKey(drainLabel);
  bool get isMain =>
      labels.containsKey('node-role.kubernetes.io/control-plane') ||
      labels.containsKey('node-role.kubernetes.io/master');

  double get cores => cpus(status.obj('allocatable').str('cpu', '0'));
  double get memory => quantity(status.obj('allocatable').str('memory', '0'));
  double? get cpuPercent =>
      !usage.has('cpu') || cores <= 0 ? null : (cpus(usage.str('cpu')) / cores * 100).clamp(0, 100).toDouble();
  double? get memoryPercent => !usage.has('memory') || memory <= 0
      ? null
      : (quantity(usage.str('memory')) / memory * 100).clamp(0, 100).toDouble();

  String address(String type) =>
      status.objs('addresses').where((a) => a.str('type') == type).map((a) => a.str('address')).firstOrNull ?? '';

  (String, Tone, Link) get state {
    J condition(String t) => status.objs('conditions').where((c) => c.str('type') == t).firstOrNull ?? const J({});
    final ready = condition('Ready').str('status');
    if (ready == 'Unknown') return ('Doesn’t answer', Tone.danger, Link.lost);
    if (ready != 'True') return ('Not ready', Tone.danger, Link.lost);
    for (final (t, w) in [
      ('MemoryPressure', 'Memory runs out'),
      ('DiskPressure', 'Disk runs out'),
      ('PIDPressure', 'Too many processes'),
      ('NetworkUnavailable', 'No network'),
    ]) {
      if (condition(t).str('status') == 'True') return (w, Tone.warning, Link.ok);
    }
    if (drained) return ('Emptied', Tone.idle, Link.disabled);
    if (paused) return ('Paused', Tone.idle, Link.disabled);
    return ('Ready', Tone.success, Link.ok);
  }

  ServerFigures get figures => ServerFigures(
    name: name,
    link: state.$3,
    cpu: cpuPercent ?? 0,
    memory: memoryPercent ?? 0,
    traffic: state.$3 == Link.ok,
  );
}

/// The nodes with what they use, where the cluster measures it.
List<NodeInfo> watchNodes(WidgetRef ref, String system, Env env) {
  final use = {
    for (final m in J.of(watchGet(ref, system, env.kubeInfo('/metrics/nodes')).value).objs('items'))
      m.obj('metadata').str('name'): m.obj('usage'),
  };
  return [
    for (final n in jList(watchGet(ref, system, env.kubeInfo('/nodes')).value))
      NodeInfo(n, use[n.obj('metadata').str('name')] ?? const J({})),
  ]..sort((a, b) => a.name.compareTo(b.name));
}

LinkRow nodeRow(BuildContext context, String system, Env env, NodeInfo n) {
  final (words, tone, _) = n.state;
  return LinkRow(
    Ic.server,
    n.name,
    () => openPage<void>(context, NodeScreen(system: system, env: env, first: n)),
    subtitle: dots([
      words,
      if (n.isMain) 'control plane',
      if (n.cpuPercent != null) 'CPU ${Fmt.percent(n.cpuPercent)}',
      if (n.memoryPercent != null) 'memory ${Fmt.percent(n.memoryPercent)}',
      n.status.obj('nodeInfo').str('kubeletVersion'),
    ]),
    tone: tone == Tone.danger ? tone : null,
  );
}

class NodesScreen extends ConsumerWidget {
  const NodesScreen({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.kubeInfo('/nodes');
    final value = watchGet(ref, system, path);
    final all = watchNodes(ref, system, env);
    return Scaffold(
      appBar: AppBar(title: const Text('Nodes')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, _) => RefreshIndicator(
          onRefresh: () => refreshGet(ref, system, path),
          child: ListView(
            padding: pagePadding,
            children: [
              Center(child: DrawingView(RackDrawing([for (final n in all) n.figures]), maxHeight: 260)),
              if (all.isEmpty)
                const NothingHere('No nodes')
              else
                LinkPanel([for (final n in all) nodeRow(context, system, env, n)]),
            ],
          ),
        ),
      ),
    );
  }
}

const _effects = {
  'NoSchedule': 'New pods stay away',
  'PreferNoSchedule': 'New pods stay away when they can',
  'NoExecute': 'All pods leave, at once',
};

/// Labels the cluster sets itself.
bool isSystemLabel(String key) => key == drainLabel || RegExp(r'^(?:[\w.-]+\.)?(?:kubernetes|k8s)\.io/').hasMatch(key);

/// One node: what it does and which pods it takes.
class NodeScreen extends ConsumerWidget {
  const NodeScreen({super.key, required this.system, required this.env, required this.first});

  final String system;
  final Env env;
  final NodeInfo first;

  String get path => env.kube(Kind.node.path('', first.name));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, path);
    final list = watchNodes(ref, system, env);
    final usage = list.where((n) => n.name == first.name).firstOrNull?.usage ?? first.usage;
    final n = value.hasValue ? NodeInfo(J.of(value.value), usage) : first;
    final (words, tone, _) = n.state;
    final reserved = J.of(
      watchGet(ref, system, env.kubeInfo('/metrics/applications_resources'), {'node': n.name}).value,
    );
    final appsQuery = {'nodeName': n.name};
    final apps = jList(watchGet(ref, system, env.kubeInfo('/applications'), appsQuery).value).map(AppRow.new).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final info = n.status.obj('nodeInfo');
    final images = [...n.status.objs('images')]..sort((a, b) => b.number('sizeBytes').compareTo(a.number('sizeBytes')));
    final taints = n.j.obj('spec').objs('taints');
    double part(String key, double whole) =>
        whole <= 0 ? 0 : (reserved.number(key) / whole * 100).clamp(0, 100).toDouble();
    return Scaffold(
      appBar: AppBar(title: Text(n.name, overflow: TextOverflow.ellipsis)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, _) => RefreshIndicator(
          onRefresh: () => refreshGet(ref, system, path),
          child: ListView(
            padding: pagePadding,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: StatusLabel('', text: words, tone: tone),
              ),
              Center(child: DrawingView(ServerDrawing(n.figures), maxWidth: 260)),
              Panel(
                child: Column(
                  spacing: Space.x3,
                  children: [
                    if (n.cpuPercent != null)
                      MetricBar(label: 'CPU used', percent: n.cpuPercent!, detail: 'of ${_n(n.cores)} cores'),
                    if (n.memoryPercent != null)
                      MetricBar(
                        label: 'Memory used',
                        percent: n.memoryPercent!,
                        detail: '${Fmt.bytes(quantity(n.usage.str('memory')))} of ${Fmt.bytes(n.memory)}',
                      ),
                    MetricBar(
                      label: 'CPU promised to apps',
                      percent: part('CpuRequest', n.cores),
                      detail: '${_n(reserved.number('CpuRequest'))} of ${_n(n.cores)}',
                    ),
                    MetricBar(
                      label: 'Memory promised to apps',
                      percent: part('MemoryRequest', n.memory),
                      detail: '${Fmt.bytes(reserved.number('MemoryRequest'))} of ${Fmt.bytes(n.memory)}',
                    ),
                  ],
                ),
              ),
              const PageHeader('Pods on it'),
              LinkPanel([
                if (n.paused || n.drained)
                  LinkRow(
                    Ic.play,
                    'Take new pods again',
                    () => _pause(context, n, off: true),
                    subtitle: 'It is $words now'.toLowerCase().replaceFirst('i', 'I'),
                  )
                else
                  LinkRow(
                    Ic.pause,
                    'Take no new pods',
                    () => _pause(context, n, off: false),
                    subtitle: 'The ones on it stay',
                  ),
                if (!n.drained)
                  LinkRow(
                    Ic.logOut,
                    'Empty it',
                    list.length < 2 ? null : () => _drain(context, n, list),
                    subtitle: list.length < 2
                        ? 'Not with a single node: its pods have nowhere to go'
                        : 'Its pods move to other nodes, before maintenance',
                  ),
                LinkRow(
                  Ic.tag,
                  'Labels',
                  () => _labels(context, n),
                  subtitle: many(
                    n.labels.keys.where((k) => !isSystemLabel(k)).length,
                    'label of your own',
                    'labels of your own',
                  ),
                ),
                LinkRow(
                  Ic.shieldCheck,
                  'Keep pods away',
                  () => _taints(context, n),
                  subtitle: taints.isEmpty
                      ? 'It takes every pod'
                      : taints.map((t) => '${t.str('key')}: ${t.str('effect')}').join(', '),
                ),
                ...objectLinks(context, system, env, Kind.node, '', n.name, uid: n.meta.str('uid')),
              ]),
              PageHeader('Apps (${apps.length})'),
              if (apps.isEmpty)
                const NothingHere('No apps')
              else
                LinkPanel([
                  for (final a in apps)
                    LinkRow(Ic.layers, a.name, () => openApp(context, system, env, a), subtitle: a.namespace),
                ]),
              const PageHeader('Machine'),
              FactsPanel(
                [
                  ('Address', n.address('InternalIP')),
                  ('Address outside', n.address('ExternalIP')),
                  ('Host name', n.address('Hostname')),
                  ('Role', n.isMain ? 'Control plane' : 'Worker'),
                  ('Kubernetes', info.str('kubeletVersion')),
                  ('System', info.str('osImage')),
                  ('Kernel', info.str('kernelVersion')),
                  ('Runs containers with', info.str('containerRuntimeVersion')),
                  ('Architecture', info.str('architecture')),
                  ('Pods at most', n.status.obj('allocatable').str('pods')),
                  ('Joined', moment(n.meta.str('creationTimestamp'))),
                ],
                mono: const {'Address', 'Address outside'},
              ),
              const PageHeader('Checks'),
              FactsPanel([for (final c in n.status.objs('conditions')) (Fmt.state(c.str('type')), conditionWords(c))]),
              if (images.isNotEmpty) ...[
                PageHeader('Images on it (${images.length})'),
                FactsPanel([
                  for (final i in images.take(50)) (Fmt.bytes(i.number('sizeBytes')), i.strs('names').lastOrNull ?? ''),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String conditionWords(J c) => dots([
    switch (c.str('status')) {
      'True' => 'Yes',
      'False' => 'No',
      _ => 'Unknown',
    },
    c.str('message'),
  ]);

  static String _n(double v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(2);

  Future<void> _pause(BuildContext context, NodeInfo n, {required bool off}) => kubeAction(
    context,
    system: system,
    env: env,
    id: 'pause:${n.name}',
    label: off ? 'Let ${n.name} take pods' : 'Pause ${n.name}',
    done: off ? '${n.name} takes new pods again' : '${n.name} takes no new pods',
    run: (client) async {
      await kubePatch(client, path, {
        'spec': {'unschedulable': off ? null : true},
        'metadata': {
          'labels': {drainLabel: null},
        },
      }, type: mergePatch);
      return null;
    },
  );

  Future<void> _drain(BuildContext context, NodeInfo n, List<NodeInfo> all) async {
    if (all.any((o) => o.drained)) {
      return showMessage(context, 'Another node is empty already. Let it take pods again first');
    }
    await openPage<void>(
      context,
      FieldsFormScreen(
        system: system,
        title: 'Empty ${n.name}',
        submit: 'Empty it',
        fields: const [
          FieldSpec('timeout', label: 'Wait at most so many seconds', kind: FieldKind.integer, min: 0),
          FieldSpec(
            'grace',
            label: 'Seconds a pod gets to stop',
            kind: FieldKind.integer,
            help: '-1 takes what each pod says',
            min: -1,
          ),
          FieldSpec('daemon', label: 'Leave pods that belong to every node', kind: FieldKind.boolean),
          FieldSpec('empty', label: 'Also pods with files that only last as long as they do', kind: FieldKind.boolean),
          FieldSpec(
            'force',
            label: 'Also pods that nothing makes again',
            kind: FieldKind.boolean,
            help: 'They are gone for good',
          ),
          FieldSpec(
            'evict',
            label: 'Ignore how many pods an app must keep',
            kind: FieldKind.boolean,
            help: 'Apps can go down with it',
          ),
        ],
        preset: const {'timeout': '60', 'grace': '-1', 'daemon': true, 'empty': true, 'force': false, 'evict': false},
        onSubmit: (context, v) {
          final wait = int.tryParse('${v['timeout'] ?? ''}') ?? 60;
          return kubeAction(
            context,
            system: system,
            env: env,
            id: 'drain:${n.name}',
            label: 'Empty ${n.name}',
            confirm:
                'It takes no new pods, and its pods in ${env.name} are stopped and made again on other nodes'
                '${v['force'] == true ? '. Pods that nothing makes again are gone for good' : ''}',
            confirmLabel: 'Empty it',
            destructive: true,
            typeToConfirm: n.name,
            done: '${n.name} is empty',
            run: (client) async {
              await kubePatch(client, path, {
                'spec': {'unschedulable': true},
                'metadata': {
                  'labels': {drainLabel: ''},
                },
              }, type: mergePatch);
              await client.send(
                'POST',
                env.kubeInfo('/nodes/${Uri.encodeComponent(n.name)}/drain'),
                body: {
                  'ignoreDaemonSets': v['daemon'] == true,
                  'timeoutSeconds': wait,
                  'gracePeriodSeconds': int.tryParse('${v['grace'] ?? ''}') ?? -1,
                  'force': v['force'] == true,
                  'deleteEmptyDirData': v['empty'] == true,
                  'disableEviction': v['evict'] == true,
                },
                timeout: Duration(seconds: (wait <= 0 ? 1800 : wait) + 30),
              );
              return null;
            },
          );
        },
      ),
    );
  }

  Future<void> _labels(BuildContext context, NodeInfo n) {
    final own = {
      for (final e in n.labels.entries)
        if (!isSystemLabel(e.key)) e.key: e.value,
    };
    return openPage<void>(
      context,
      FieldsFormScreen(
        system: system,
        title: 'Labels of ${n.name}',
        submit: 'Save',
        fields: const [FieldSpec('labels', label: 'Labels', multiline: true, hint: 'disk=ssd')],
        preset: {'labels': writePairs(own)},
        plan: FormPlan(
          note:
              'Apps can ask for nodes with a label. The cluster’s own stay: '
              '${n.labels.keys.where(isSystemLabel).join(', ')}',
        ),
        onSubmit: (context, v) {
          final next = readPairs('${v['labels'] ?? ''}');
          return kubeAction(
            context,
            system: system,
            env: env,
            id: 'labels:${n.name}',
            label: 'Change the labels',
            done: 'Saved',
            run: (client) async {
              await kubePatch(client, path, {
                'metadata': {
                  'labels': {for (final k in own.keys) k: null, ...next},
                },
              }, type: mergePatch);
              return null;
            },
          );
        },
      ),
    );
  }

  static const _taint = FieldSpec(
    'taint',
    kind: FieldKind.props,
    parts: [
      FieldSpec('key', label: 'Name', hint: 'gpu', optional: false),
      FieldSpec('value', label: 'Value'),
      FieldSpec(
        'effect',
        label: 'What it does',
        kind: FieldKind.choice,
        options: ['NoSchedule', 'PreferNoSchedule', 'NoExecute'],
        optionLabels: _effects,
        optional: false,
      ),
    ],
  );

  Future<void> _taints(BuildContext context, NodeInfo n) {
    final now = n.j.obj('spec').objs('taints');
    return openPage<void>(
      context,
      FieldsFormScreen(
        system: system,
        title: 'Keep pods away from ${n.name}',
        submit: 'Save',
        fields: const [FieldSpec('taints', label: 'Marks that keep pods away', kind: FieldKind.list, item: _taint)],
        preset: {
          'taints': [
            for (final t in now)
              printProps({'key': t.str('key'), 'value': t.str('value'), 'effect': t.str('effect')}, _taint.parts),
          ],
        },
        plan: const FormPlan(note: 'Only apps that tolerate a mark run on the node'),
        onSubmit: (context, v) {
          final next = [
            for (final raw in v['taints'] is List ? v['taints']! as List : const <Object?>[])
              if (parseProps('$raw', _taint.parts) case final p)
                {
                  'key': p['key'],
                  if ((p['value'] ?? '').isNotEmpty) 'value': p['value'],
                  'effect': p['effect'] ?? 'NoSchedule',
                },
          ];
          final harsh = next.any((t) => t['effect'] == 'NoExecute');
          return kubeAction(
            context,
            system: system,
            env: env,
            id: 'taints:${n.name}',
            label: 'Change ${n.name}',
            confirm: harsh ? 'Pods in ${env.name} that don’t tolerate it stop on this node at once' : null,
            confirmLabel: 'Save',
            destructive: true,
            done: 'Saved',
            run: (client) async {
              await kubePatch(client, path, {
                'spec': {'taints': next.isEmpty ? null : next},
              }, type: mergePatch);
              return null;
            },
          );
        },
      ),
    );
  }
}
