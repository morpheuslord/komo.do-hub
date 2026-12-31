import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/util/format.dart';
import '../../../core/util/json.dart';
import '../../../core/util/redact.dart';
import '../../../features/logs/log_screen.dart';
import '../../../state/data.dart' show foregroundProvider;
import '../../../ui/drawings/containers.dart';
import '../../../ui/drawings/drawing.dart';
import '../../../ui/drawings/looks.dart';
import '../../../ui/icons.dart';
import '../../../ui/terminal/live_terminal.dart';
import '../../../ui/theme/tokens.dart';
import '../../../ui/widgets/feedback.dart';
import '../../../ui/widgets/status.dart';
import '../../../ui/widgets/surfaces.dart';
import '../../core/system_client.dart';
import '../../proxmox/charts.dart';
import '../../proxmox/words.dart';
import '../../state/system_api.dart';
import '../../state/systems.dart';
import '../../ui/json_screen.dart';
import '../../ui/pages.dart';
import '../console.dart' show PortainerPipe;
import '../models.dart';
import 'kube.dart';
import 'lists.dart';
import 'object_screen.dart';

/// The log of one or more pods.
class KubeLog extends LogSource {
  const KubeLog({
    required this.system,
    required this.env,
    required this.title,
    required this.from,
    this.previous = false,
  });

  final String system;
  final Env env;
  @override
  final String title;

  /// Namespace, pod and container of each.
  final List<(String, String, String)> from;

  /// The run before the last restart.
  final bool previous;

  @override
  bool get dates => true;

  @override
  Future<LogText> read(
    WidgetRef ref,
    int tail, {
    bool timestamps = false,
    List<String> terms = const [],
    Duration? since,
  }) async {
    final client = await ref.read(systemClientProvider(system).future);
    Future<String> one((String, String, String) f, bool stamps) => client.getText(
      env.kube('/api/v1/namespaces/${f.$1}/pods/${f.$2}/log'),
      accept: '*/*',
      query: {
        'container': f.$3,
        'tailLines': tail,
        if (stamps) 'timestamps': true,
        if (previous) 'previous': true,
        if (since != null) 'sinceSeconds': since.inSeconds,
      },
    );
    if (from.length == 1) return [(await one(from.single, timestamps), false)];
    // Several are put together by their times.
    final lines = <(String, String)>[];
    final several = {for (final f in from) f.$2}.length > 1;
    for (final f in from) {
      final String text;
      try {
        text = await one(f, true);
      } on ServerException {
        // One that hasn't started has no log yet.
        continue;
      }
      final who = several ? f.$2 : f.$3;
      for (final l in text.split('\n')) {
        final cut = l.indexOf(' ');
        if (cut < 0) continue;
        lines.add((
          l.substring(0, cut),
          '${timestamps ? '${l.substring(0, cut)} ' : ''}$who | ${l.substring(cut + 1)}',
        ));
      }
    }
    lines.sort((a, b) => a.$1.compareTo(b.$1));
    final last = lines.length > tail ? lines.sublist(lines.length - tail) : lines;
    return [(last.map((l) => l.$2).join('\n'), false)];
  }
}

/// A shell in a container of a pod.
Future<void> openPodShell(
  BuildContext context,
  String system,
  Env env,
  PodInfo pod,
  String container, {
  String? command,
}) {
  final c = ProviderScope.containerOf(context, listen: false);
  return openPage<void>(
    context,
    LiveTerminalScreen(
      title: pod.name,
      subtitle: container,
      quiet: 'Nothing came yet. An image without a shell can’t open a terminal',
      connect: () async {
        final client = await c.read(systemClientProvider(system).future);
        return openKubePipe(client, env, '/websocket/pod', {
          'endpointId': env.id,
          'namespace': pod.namespace,
          'podName': pod.name,
          'containerName': container,
          // Portainer splits this at its spaces and minds single quotes.
          'command': command ?? "sh -c 'command -v bash >/dev/null 2>&1 && exec bash || exec sh'",
        });
      },
    ),
  );
}

Future<TerminalPipe> openKubePipe(SystemClient client, Env env, String path, Map<String, Object?> query) async =>
    PortainerPipe(await client.webSocket(path, query: query), (socket, cols, rows) {
      // Agents up to 2.40.0 would type this into the shell.
      if (!_resizes(env)) return;
      socket.add(
        jsonEncode({
          'type': 'resize',
          'data': {'width': cols, 'height': rows},
        }),
      );
    });

bool _resizes(Env env) {
  if (!env.isAgent) return true;
  final v = [for (final p in env.j.obj('Agent').str('Version').split('.')) int.tryParse(p) ?? 0];
  if (v.length < 2) return false;
  return v[0] > 2 || (v[0] == 2 && (v[1] > 40 || (v[1] == 40 && v.length > 2 && v[2] > 0)));
}

LinkRow podRow(BuildContext context, String system, Env env, PodInfo pod) {
  final (words, tone, _) = pod.state;
  return LinkRow(
    Ic.container,
    pod.name,
    () => openPage<void>(context, PodScreen(system: system, env: env, first: pod)),
    subtitle: dots([words, pod.node, if (pod.restarts > 0) many(pod.restarts, 'restart')]),
    tone: tone == Tone.danger ? tone : null,
  );
}

class PodsView extends StatelessWidget {
  const PodsView({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => KubeRows(
    system: system,
    env: env,
    path: env.kube('/api/v1/pods'),
    each: (ns) => (env.kube(Kind.pod.list(ns)), const {}),
    what: 'pods',
    nameKey: 'name',
    namespaceKey: 'namespace',
    kind: Kind.pod,
    // The name stands inside an object of its own.
    rows: (a) => [
      for (final j in J.of(a).objs('items'))
        J({'name': j.obj('metadata').str('name'), 'namespace': j.obj('metadata').str('namespace'), 'pod': j.raw}),
    ],
    glyph: (j) => RowGlyph.container(PodInfo(j.obj('pod')).state.$3),
    row: (context, j) => podRow(context, system, env, PodInfo(j.obj('pod'))),
  );
}

/// One pod with its containers.
class PodScreen extends ConsumerStatefulWidget {
  const PodScreen({super.key, required this.system, required this.env, required this.first});

  final String system;
  final Env env;
  final PodInfo first;

  @override
  ConsumerState<PodScreen> createState() => _PodScreenState();
}

class _PodScreenState extends ConsumerState<PodScreen> {
  final _samples = <J>[];
  Map<String, (double, double)> _use = const {};
  Timer? _timer;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    unawaited(_measure());
    // The cluster measures every fifteen seconds itself.
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _measure());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _measure() async {
    if (_reading || !mounted || !ref.read(foregroundProvider)) return;
    _reading = true;
    final f = widget.first;
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final got = J.of(await client.get(widget.env.kubeInfo('/metrics/pods/namespace/${f.namespace}/${f.name}')));
      if (!mounted) return;
      final use = {
        for (final c in got.objs('containers'))
          c.str('name'): (cpus(c.obj('usage').str('cpu')), quantity(c.obj('usage').str('memory'))),
      };
      setState(() {
        _use = use;
        _samples.add(
          J({
            'time': DateTime.now().millisecondsSinceEpoch / 1000,
            'cpu': use.values.fold<double>(0, (a, u) => a + u.$1 * 100),
            'memory': use.values.fold<double>(0, (a, u) => a + u.$2),
          }),
        );
        if (_samples.length > 200) _samples.removeAt(0);
      });
    } on SystemException {
      // Without a metrics server, or for a pod that just started, there are
      // no figures.
    } finally {
      _reading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final system = widget.system, env = widget.env, f = widget.first;
    final path = env.kube(Kind.pod.path(f.namespace, f.name));
    final value = watchGet(ref, system, path);
    final gone = value.error is ServerException && (value.error! as ServerException).status == 404;
    final pod = value.hasValue ? PodInfo(J.of(value.value)) : f;
    final (words, tone, look) = pod.state;
    final events = eventsAbout(jList(watchGet(ref, system, env.kubeInfo('/namespaces/${f.namespace}/events')).value), {
      f.name,
    });
    final version = J.of(watchGet(ref, system, env.kubeInfo('/version')).value);
    final cpu = _use.values.fold<double>(0, (a, u) => a + u.$1),
        memory = _use.values.fold<double>(0, (a, u) => a + u.$2);
    final limit = pod.containers.fold<double>(
      0,
      (a, c) => a + quantity(c.obj('resources').obj('limits').str('memory', '0')),
    );
    final volumes = pod.j.obj('spec').objs('volumes');
    return Scaffold(
      appBar: AppBar(
        title: Text(pod.name, overflow: TextOverflow.ellipsis),
        actions: [
          PopupMenuButton<VoidCallback>(
            icon: const Icon(Ic.ellipsisVertical, size: 20),
            tooltip: 'More steps',
            onSelected: (f) => f(),
            itemBuilder: (_) => [
              if (version.boolean('supportsPodRestart'))
                PopupMenuItem(
                  value: () => runCall(
                    context,
                    system: system,
                    verb: 'POST',
                    path: env.kubeInfo('/namespaces/${f.namespace}/pods/${f.name}/restart'),
                    label: 'Restart ${f.name}',
                    done: '${f.name} restarts',
                  ),
                  child: const Text('Restart'),
                ),
              PopupMenuItem(value: () => _remove(pod), child: const Text('Remove')),
            ],
          ),
        ],
      ),
      body: gone
          ? const EmptyState(
              icon: Ic.container,
              title: 'Not there any more',
              message: 'A pod is made new instead of repaired. Its app has the new one',
            )
          : SystemBody(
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
                    Center(
                      child: DrawingView(
                        DeploymentDrawing(
                          name: pod.name,
                          look: look,
                          cpu: _use.isEmpty ? null : (cpu * 100).clamp(0, 100).toDouble(),
                          memory: _use.isEmpty || limit <= 0 ? null : (memory / limit * 100).clamp(0, 100).toDouble(),
                          ports: pod.containers.fold(0, (a, c) => a + c.objs('ports').length),
                          volumes: volumes.where((v) => v.has('persistentVolumeClaim')).length,
                        ),
                        maxHeight: 200,
                      ),
                    ),
                    for (final c in pod.containers)
                      if (_problem(pod, c.str('name')) case final p?)
                        InlineNotice(
                          p,
                          tone: NoticeTone.danger,
                          margin: const EdgeInsets.only(bottom: Space.x3),
                        ),
                    for (final c in pod.starters) _container(pod, c, first: true),
                    for (final c in pod.containers) _container(pod, c),
                    for (final chart in _charts)
                      if (chartPanel(context, chart, _samples) case final w?)
                        Padding(
                          padding: const EdgeInsets.only(top: Space.x2),
                          child: w,
                        ),
                    const PageHeader('Pod'),
                    FactsPanel(
                      [
                        ('Namespace', pod.namespace),
                        ('Node', pod.node),
                        ('Address', pod.status.str('podIP')),
                        ('Started', moment(pod.status.str('startTime'))),
                        ('Restarts', '${pod.restarts}'),
                        ('Service account', pod.j.obj('spec').str('serviceAccountName')),
                        ('Priority', pod.status.str('qosClass')),
                      ],
                      mono: const {'Address'},
                    ),
                    const SizedBox(height: Space.x4),
                    LinkPanel(
                      objectLinks(
                        context,
                        system,
                        env,
                        Kind.pod,
                        pod.namespace,
                        pod.name,
                        uid: pod.j.obj('metadata').str('uid'),
                      ),
                    ),
                    if (volumes.isNotEmpty) ...[
                      const PageHeader('Volumes'),
                      LinkPanel([for (final v in volumes) volumeRow(context, system, env, pod.namespace, v)]),
                    ],
                    if (events.isNotEmpty) ...[
                      const PageHeader('Lately'),
                      EventsPanel(events.take(5).toList(), names: false),
                    ],
                    ...metaPanels(pod.j.obj('metadata')),
                  ],
                ),
              ),
            ),
    );
  }

  static final _charts = [
    RrdChart('CPU, of one core', [RrdLine('CPU', (s) => s.numberOrNull('cpu'), metric: Metric.cpu, primary: true)]),
    RrdChart('Memory', [
      RrdLine('Memory', (s) => s.numberOrNull('memory'), metric: Metric.memory, primary: true),
    ], unit: RrdUnit.bytes),
  ];

  /// Why a container can't run, in the cluster's own words.
  String? _problem(PodInfo pod, String name) {
    if (pod.container(name).$2 != Tone.danger) return null;
    final s = pod.stateOf(name);
    final said = s.obj('state').obj('waiting').str('message', s.obj('state').obj('terminated').str('message'));
    final last = s.obj('lastState').obj('terminated');
    return dots([
      '$name: ${pod.container(name).$1}',
      first(said),
      if (last.raw.isNotEmpty) 'it ended with code ${last.integer('exitCode')} ${age(last.str('finishedAt'))}',
    ]);
  }

  Widget _container(PodInfo pod, J c, {bool first = false}) {
    final system = widget.system, env = widget.env, name = c.str('name');
    final (words, tone, _) = pod.container(name);
    final s = pod.stateOf(name), use = _use[name];
    final running = s.obj('state').has('running');
    final env_ = {
      for (final e in c.objs('env')) e.str('name'): e.has('valueFrom') ? _from(e.obj('valueFrom')) : e.str('value'),
      for (final e in c.objs('envFrom'))
        'All of ${e.has('secretRef') ? 'the secret' : 'the config map'} ${e.obj('secretRef').str('name', e.obj('configMapRef').str('name'))}':
            e.str('prefix').isEmpty ? 'as they are' : 'with ${e.str('prefix')} in front',
    };
    void log({bool previous = false}) => openPage<void>(
      context,
      LogScreen(
        source: KubeLog(
          system: system,
          env: env,
          title: '$name${previous ? ', the run before' : ''}',
          from: [(pod.namespace, pod.name, name)],
          previous: previous,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          first ? '$name, runs first' : name,
          trailing: StatusLabel('', text: words, tone: tone, dense: true),
        ),
        FactsPanel([
          ('Image', c.str('image')),
          if (use != null) ('Uses', '${(use.$1 * 1000).round()}m CPU, ${Fmt.bytes(use.$2)}'),
          ('Asks for', _resources(c.obj('resources').obj('requests'))),
          ('At most', _resources(c.obj('resources').obj('limits'))),
          ('Ports', c.objs('ports').map((p) => '${p.integer('containerPort')}/${p.str('protocol', 'TCP')}').join(', ')),
          ('Command', redactCommand([...c.strs('command'), ...c.strs('args')]).join(' ')),
          ('Kept outside', c.objs('volumeMounts').map((m) => '${m.str('mountPath')} from ${m.str('name')}').join('\n')),
        ]),
        const SizedBox(height: Space.x2),
        LinkPanel([
          LinkRow(Ic.scrollText, 'Log', s.raw.isEmpty ? null : log),
          if (s.integer('restartCount') > 0) LinkRow(Ic.history, 'Log of the run before', () => log(previous: true)),
          if (running && !first) ...[
            LinkRow(Ic.squareTerminal, 'Terminal', () => openPodShell(context, system, env, pod, name)),
            LinkRow(Ic.squareChevronRight, 'Run a command', () async {
              final command = await askText(
                context,
                title: 'Run in $name',
                hint: '/bin/sh',
                help: 'Single quotes keep words together',
                action: 'Run',
              );
              if (command == null || command.isEmpty || !mounted) return;
              await openPodShell(context, system, env, pod, name, command: command);
            }),
          ],
        ]),
        if (env_.isNotEmpty) ...[const SizedBox(height: Space.x2), PairsPanel(env_)],
      ],
    );
  }

  String _from(J v) {
    for (final (k, w) in [('secretKeyRef', 'the secret'), ('configMapKeyRef', 'the config map')]) {
      if (v.has(k)) return 'from ${v.obj(k).str('key')} of $w ${v.obj(k).str('name')}';
    }
    if (v.has('fieldRef')) return 'from the pod’s ${v.obj('fieldRef').str('fieldPath')}';
    return 'from the pod';
  }

  static String _resources(J r) => dots([
    if (r.has('cpu')) '${r.str('cpu')} CPU',
    if (r.has('memory')) r.str('memory'),
    for (final k in r.raw.keys)
      if (k != 'cpu' && k != 'memory') '$k ${r.str(k)}',
  ]);

  Future<void> _remove(PodInfo pod) async {
    final owned = pod.j.obj('metadata').objs('ownerReferences').isNotEmpty;
    final ok = await removeObject(
      context,
      widget.system,
      widget.env,
      Kind.pod,
      pod.namespace,
      pod.name,
      lost: owned ? null : 'Nothing makes it again: it is gone for good, with everything it wrote inside',
    );
    if (ok && mounted) Navigator.of(context).pop();
  }
}

/// Where a volume of a pod comes from.
LinkRow volumeRow(BuildContext context, String system, Env env, String ns, J v) {
  final name = v.str('name');
  if (v.has('persistentVolumeClaim')) {
    final claim = v.obj('persistentVolumeClaim').str('claimName');
    return LinkRow(
      Ic.hardDrive,
      name,
      () => openObject(context, system, env, Kind.claim, ns, claim),
      subtitle: 'Volume claim $claim',
    );
  }
  if (v.has('configMap')) {
    return LinkRow(Ic.fileCog, name, null, subtitle: 'Config map ${v.obj('configMap').str('name')}');
  }
  if (v.has('secret')) return LinkRow(Ic.keyRound, name, null, subtitle: 'Secret ${v.obj('secret').str('secretName')}');
  if (v.has('hostPath')) {
    return LinkRow(Ic.server, name, null, subtitle: 'Folder of the node: ${v.obj('hostPath').str('path')}');
  }
  if (v.has('emptyDir')) return LinkRow(Ic.folder, name, null, subtitle: 'Empty at every start');
  return LinkRow(Ic.folder, name, null, subtitle: v.raw.keys.where((k) => k != 'name').join(', '));
}
