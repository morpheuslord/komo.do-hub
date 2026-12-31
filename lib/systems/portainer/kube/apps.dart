import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/util/format.dart';
import '../../../core/util/json.dart';
import '../../../features/logs/log_screen.dart';
import '../../../ui/drawings/containers.dart';
import '../../../ui/drawings/drawing.dart';
import '../../../ui/drawings/looks.dart';
import '../../../ui/icons.dart';
import '../../../ui/theme/tokens.dart';
import '../../../ui/widgets/feedback.dart';
import '../../../ui/widgets/status.dart';
import '../../core/system_client.dart';
import '../../forms/field_spec.dart';
import '../../forms/fields_form_screen.dart';
import '../../proxmox/words.dart';
import '../../state/system_api.dart';
import '../../state/systems.dart';
import '../../ui/json_screen.dart';
import '../../ui/pages.dart';
import '../../ui/text_editor_screen.dart';
import '../models.dart';
import '../stack_editor.dart' show GitRedeployScreen, GitSettingsScreen;
import '../templates.dart' show TemplateEditorScreen;
import 'app_form.dart';
import 'deploy.dart';
import 'helm.dart';
import 'kube.dart';
import 'lists.dart';
import 'object_screen.dart';
import 'pods.dart';
import 'yaml.dart';

class AppsView extends StatelessWidget {
  const AppsView({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => KubeRows(
    system: system,
    env: env,
    path: env.kubeInfo('/applications'),
    what: 'apps',
    namespaceKey: 'ResourcePool',
    kind: Kind.deployment,
    lost: 'Their pods stop, and their services, scaling rules and addresses go with them. Volume claims stay',
    remove: (client, j) => removeApp(client, env, AppRow(j)),
    addLabel: 'New app',
    add: (context) => openPage<void>(context, NewAppScreen(system: system, env: env)),
    glyph: (j) => RowGlyph.container(AppRow(j).state.$3),
    row: (context, j) {
      final a = AppRow(j);
      final (words, tone, _) = a.state;
      return LinkRow(
        Ic.layers,
        a.name,
        () => openApp(context, system, env, a),
        subtitle: dots([
          words,
          j.str('Image'),
          if (a.release.isNotEmpty) 'Helm: ${a.release}' else if (a.stack.isNotEmpty) a.stack,
        ]),
        trailing: a.type == 'Pod' ? 'pod' : '${a.running}/${a.wanted}',
        tone: tone == Tone.danger ? tone : null,
      );
    },
  );
}

Future<void> openApp(BuildContext context, String system, Env env, AppRow a) => openPage<void>(
  context,
  a.type == 'Pod'
      ? PodScreen(
          system: system,
          env: env,
          first: PodInfo(
            J({
              'metadata': {'name': a.name, 'namespace': a.namespace},
            }),
          ),
        )
      : AppScreen(system: system, env: env, first: a),
);

/// Whether [labels] has everything [selector] asks for.
bool matches(Map<String, String> selector, Map<String, String> labels) =>
    selector.isNotEmpty && selector.entries.every((e) => labels[e.key] == e.value);

/// Removes an app with what belongs only to it, in the order Portainer does.
Future<void> removeApp(SystemClient client, Env env, AppRow a) async {
  final ns = a.namespace;
  if (a.release.isNotEmpty) {
    await client.send(
      'DELETE',
      env.kube('/helm/${Uri.encodeComponent(a.release)}'),
      query: {'namespace': ns},
      timeout: const Duration(minutes: 15),
    );
    return;
  }
  final labels = a.type == 'Pod'
      ? const <String, String>{}
      : (await readObject(
          client,
          env,
          a.kind,
          ns,
          a.name,
        )).obj('spec').obj('template').obj('metadata').strMap('labels');
  final services = [
    for (final s in J.of(await client.get(env.kube(Kind.service.list(ns)))).objs('items'))
      if (matches(s.obj('spec').strMap('selector'), labels)) s.obj('metadata').str('name'),
  ];
  // Another app can answer to the same service.
  final others = [
    for (final o in jList(await client.get(env.kubeInfo('/applications'), query: {'namespace': ns})).map(AppRow.new))
      if (o.name != a.name || o.type != a.type) o,
  ];
  await client.delete(env.kube(a.kind.path(ns, a.name)));
  final left = [
    for (final s in services)
      if (!others.any((o) => o.j.objs('Services').any((x) => x.obj('metadata').str('name') == s))) s,
  ];
  if (left.isNotEmpty) {
    await client.post(env.kubeInfo('/services/delete'), body: {ns: left});
  }
  for (final h in J.of(await client.get(env.kube(Kind.scaler.list(ns)))).objs('items')) {
    final to = h.obj('spec').obj('scaleTargetRef');
    if (to.str('kind') == a.type && to.str('name') == a.name) {
      await client.delete(env.kube(Kind.scaler.path(ns, h.obj('metadata').str('name'))));
    }
  }
  // Addresses that led only to its services lead nowhere now.
  for (final i in J.of(await client.get(env.kube(Kind.ingress.list(ns)))).objs('items')) {
    final next = ingressWithout(i, left.toSet());
    if (next == null) continue;
    final name = i.obj('metadata').str('name');
    next.isEmpty && !i.obj('spec').has('defaultBackend')
        ? await client.delete(env.kube(Kind.ingress.path(ns, name)))
        : await kubePatch(client, env.kube(Kind.ingress.path(ns, name)), {
            'spec': {'rules': next.isEmpty ? null : next},
          }, type: mergePatch);
  }
  // Portainer keeps the file of an app it deployed: it goes with the last
  // app from it.
  if (a.stackId > 0 && !others.any((o) => o.stackId == a.stackId)) {
    try {
      await client.delete('/stacks/${a.stackId}', query: {'endpointId': env.id, 'external': false});
    } on ServerException catch (e) {
      if (e.status != 404) rethrow;
    }
  }
}

/// The rules of an ingress without those that lead to [services], or null
/// when none does.
List<Object?>? ingressWithout(J ingress, Set<String> services) {
  var changed = false;
  final rules = <Object?>[];
  for (final r in ingress.obj('spec').objs('rules')) {
    final paths = r.obj('http').objs('paths');
    final keep = [
      for (final p in paths)
        if (!services.contains(p.obj('backend').obj('service').str('name'))) p.raw,
    ];
    if (keep.length != paths.length) changed = true;
    if (keep.isNotEmpty || paths.isEmpty) {
      rules.add({
        ...r.raw,
        if (paths.isNotEmpty) 'http': {'paths': keep},
      });
    }
  }
  return changed ? rules : null;
}

/// One app: its pods, how it can be reached and every step on it.
class AppScreen extends ConsumerWidget {
  const AppScreen({super.key, required this.system, required this.env, required this.first});

  final String system;
  final Env env;
  final AppRow first;

  Kind get kind => first.kind;
  String get ns => first.namespace;
  String get name => first.name;
  String get path => env.kube(kind.path(ns, name));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, path);
    final app = J.of(value.value), meta = app.obj('metadata'), spec = app.obj('spec');
    final template = spec.obj('template'), labels = template.obj('metadata').strMap('labels');
    final podsPath = env.kube(Kind.pod.list(ns));
    final selector = spec.obj('selector').strMap('matchLabels');
    final pods = [
      for (final j in J.of(watchGet(ref, system, podsPath).value).objs('items'))
        if (matches(selector, j.obj('metadata').strMap('labels'))) PodInfo(j),
    ]..sort((a, b) => a.name.compareTo(b.name));
    final services = [
      for (final s in J.of(watchGet(ref, system, env.kube(Kind.service.list(ns))).value).objs('items'))
        if (matches(s.obj('spec').strMap('selector'), labels)) s,
    ];
    final ingressQuery = {'withServices': true};
    final hosts = [
      for (final i in jList(watchGet(ref, system, env.kubeInfo('/ingresses'), ingressQuery).value))
        if (i.str('Namespace') == ns)
          for (final p in i.objs('Paths'))
            if (services.any((s) => s.obj('metadata').str('name') == p.str('ServiceName'))) (i, p),
    ];
    final scalers = [
      for (final h in J.of(watchGet(ref, system, env.kube(Kind.scaler.list(ns))).value).objs('items'))
        if (h.obj('spec').obj('scaleTargetRef').str('name') == name &&
            h.obj('spec').obj('scaleTargetRef').str('kind') == kind.name)
          h,
    ];
    final events = eventsAbout(jList(watchGet(ref, system, env.kubeInfo('/namespaces/$ns/events')).value), {
      name,
      for (final p in pods) p.name,
    });
    final status = app.obj('status');
    final wanted = kind.name == 'DaemonSet'
        ? status.integer('desiredNumberScheduled')
        : value.hasValue
        ? spec.integer('replicas', 1)
        : first.wanted;
    final ready = kind.name == 'DaemonSet' ? status.integer('numberReady') : status.integer('readyReplicas');
    final (words, tone, _) = value.hasValue
        ? AppRow(J({'ApplicationType': kind.name, 'TotalPodsCount': wanted, 'RunningPodsCount': ready})).state
        : first.state;
    final containers = template.obj('spec').objs('containers');
    final note = meta.strMap('annotations')[noteAnnotation] ?? '';
    final git = first.stackId > 0 ? J.of(watchGet(ref, system, '/stacks/${first.stackId}').value) : const J({});
    Future<void> refresh() => Future.wait([
      refreshGet(ref, system, path),
      refreshGet(ref, system, podsPath),
      refreshGet(ref, system, env.kubeInfo('/namespaces/$ns/events')),
    ]);
    return Scaffold(
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          PopupMenuButton<VoidCallback>(
            icon: const Icon(Ic.ellipsisVertical, size: 20),
            tooltip: 'More steps',
            onSelected: (f) => f(),
            itemBuilder: (_) => [
              PopupMenuItem(value: () => _redeploy(context, pods), child: const Text('Start all pods again at once')),
              if (kind.name == 'Deployment')
                PopupMenuItem(value: () => _undo(context), child: const Text('Go back to the settings before')),
              PopupMenuItem(value: () => _note(context, note), child: const Text('Write a note')),
              PopupMenuItem(value: () => _template(context, app), child: const Text('Make a template from it')),
              PopupMenuItem(value: () => _remove(context), child: const Text('Remove')),
            ],
          ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: refresh,
        builder: (context, _) => RefreshIndicator(
          onRefresh: refresh,
          child: ListView(
            padding: pagePadding,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: StatusLabel('', text: words, tone: tone),
              ),
              Center(
                child: DrawingView(
                  pods.isEmpty
                      ? DeploymentDrawing(name: name, look: wanted == 0 ? Look.stopped : Look.lost)
                      : StackDrawing(name, [for (final p in pods) p.unit]),
                  maxHeight: 220,
                ),
              ),
              if (note.isNotEmpty)
                InlineNotice(
                  note,
                  tone: NoticeTone.info,
                  margin: const EdgeInsets.only(bottom: Space.x3),
                ),
              for (final c in status.objs('conditions'))
                if (c.str('status') == 'False' && c.str('type') != 'Available' ||
                    c.str('type') == 'ReplicaFailure' && c.str('status') == 'True')
                  InlineNotice(
                    c.str('message', c.str('reason')),
                    tone: NoticeTone.danger,
                    margin: const EdgeInsets.only(bottom: Space.x3),
                  ),
              Wrap(
                spacing: Space.x2,
                runSpacing: Space.x2,
                children: [
                  if (kind.name != 'DaemonSet')
                    OutlinedButton.icon(
                      onPressed: () => _scale(context, wanted),
                      icon: const Icon(Ic.scaling, size: 16),
                      label: const Text('Scale'),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => _restart(context),
                    icon: const Icon(Ic.rotateCw, size: 16),
                    label: const Text('Restart'),
                  ),
                  if (pods.where((p) => p.state.$2 == Tone.success).firstOrNull case final p?)
                    OutlinedButton.icon(
                      onPressed: () => openPodShell(context, system, env, p, p.containers.first.str('name')),
                      icon: const Icon(Ic.squareTerminal, size: 16),
                      label: const Text('Terminal'),
                    ),
                  if (pods.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => openPage<void>(
                        context,
                        LogScreen(
                          source: KubeLog(
                            system: system,
                            env: env,
                            title: name,
                            from: [
                              for (final p in pods)
                                for (final c in p.containers) (ns, p.name, c.str('name')),
                            ],
                          ),
                        ),
                      ),
                      icon: const Icon(Ic.scrollText, size: 16),
                      label: const Text('Logs'),
                    ),
                ],
              ),
              PageHeader('Pods ($ready of $wanted ready)'),
              if (pods.isEmpty)
                NothingHere(wanted == 0 ? 'Scaled to none' : 'No pods yet')
              else
                LinkPanel([for (final p in pods) podRow(context, system, env, p)]),
              const PageHeader('Settings'),
              LinkPanel([
                for (final c in containers)
                  LinkRow(
                    Ic.pencil,
                    containers.length == 1 ? 'Image, variables and limits' : 'Edit ${c.str('name')}',
                    () => openPage<void>(
                      context,
                      EditContainerScreen(system: system, env: env, kind: kind, namespace: ns, app: name, container: c),
                    ),
                    subtitle: c.str('image'),
                  ),
                if (kind.name != 'DaemonSet')
                  LinkRow(
                    Ic.gauge,
                    'Scale by itself',
                    () => _autoscale(context, scalers.firstOrNull),
                    subtitle: scalers.isEmpty
                        ? 'More pods when they are busy. Needs the metrics server'
                        : '${scalers.first.obj('spec').integer('minReplicas', 1)} to '
                              '${scalers.first.obj('spec').integer('maxReplicas')} pods, now '
                              '${scalers.first.obj('status').integer('currentReplicas')}',
                  ),
                LinkRow(
                  Ic.mapPin,
                  'Where it may run',
                  () => openPage<void>(
                    context,
                    PlacementScreen(system: system, env: env, name: name, spec: template.obj('spec')),
                  ),
                  subtitle: 'Which nodes take it, and why others don’t',
                ),
                if (kind.name == 'Deployment')
                  LinkRow(
                    Ic.history,
                    'Versions',
                    () => openPage<void>(
                      context,
                      RevisionsScreen(system: system, env: env, namespace: ns, name: name, selector: selector),
                    ),
                    subtitle: 'What it was before, and the way back',
                  ),
                if (first.release.isNotEmpty)
                  LinkRow(
                    Ic.shipWheel,
                    'Helm release',
                    () => openPage<void>(
                      context,
                      ReleaseScreen(system: system, env: env, namespace: ns, name: first.release),
                    ),
                    trailing: first.release,
                  ),
                if (first.stackId > 0 && git.raw.isNotEmpty)
                  if (git.has('GitConfig')) ...[
                    LinkRow(
                      Ic.gitPullRequest,
                      'Pull and redeploy',
                      () => openPage<void>(
                        context,
                        GitRedeployScreen(
                          system: system,
                          env: env,
                          stack: AppStack(first.stack, j: git),
                        ),
                      ),
                    ),
                    LinkRow(
                      Ic.gitBranch,
                      'Git settings',
                      () => openPage<void>(
                        context,
                        GitSettingsScreen(
                          system: system,
                          env: env,
                          stack: AppStack(first.stack, j: git),
                        ),
                      ),
                    ),
                  ] else
                    LinkRow(
                      Ic.fileCode,
                      'Its manifest',
                      () => _manifest(context, git),
                      subtitle: 'The file Portainer deployed it from',
                    ),
                ...objectLinks(context, system, env, kind, ns, name, uid: meta.str('uid')),
              ]),
              PageHeader(
                'Reached at',
                trailing: TextButton(
                  onPressed: () => openPage<void>(
                    context,
                    PublishScreen(
                      system: system,
                      env: env,
                      namespace: ns,
                      app: name,
                      labels: selector,
                      containers: containers,
                    ),
                  ),
                  child: const Text('Publish'),
                ),
              ),
              if (services.isEmpty && hosts.isEmpty)
                const NothingHere('Only from inside its pods')
              else
                LinkPanel([
                  for (final s in services)
                    LinkRow(
                      Kind.service.icon,
                      s.obj('metadata').str('name'),
                      () => openObject(context, system, env, Kind.service, ns, s.obj('metadata').str('name')),
                      subtitle: serviceWords(s.obj('spec'), s.obj('status')),
                    ),
                  for (final (i, p) in hosts)
                    LinkRow(
                      Ic.globe,
                      '${p.str('Host', 'any host')}${p.str('Path')}',
                      () => openObject(context, system, env, Kind.ingress, ns, i.str('Name')),
                      subtitle: 'Ingress ${i.str('Name')}, to ${p.str('ServiceName')}:${p.integer('Port')}',
                    ),
                ]),
              if (events.isNotEmpty) ...[const PageHeader('Lately'), EventsPanel(events.take(5).toList())],
              const PageHeader('App'),
              FactsPanel([
                ('Kind', '${kind.one[0].toUpperCase()}${kind.one.substring(1)}'),
                ('Namespace', ns),
                ('Stack', first.stack),
                ('Made', moment(meta.str('creationTimestamp'))),
                ('Made by', meta.strMap('labels')[ownerLabel] ?? 'Not made with Portainer'),
                (
                  'CPU it asks for',
                  first.j.obj('Resource').number('CpuRequest') > 0
                      ? '${first.j.obj('Resource').number('CpuRequest')}'
                      : '',
                ),
                (
                  'Memory it asks for',
                  first.j.obj('Resource').number('MemoryRequest') > 0
                      ? Fmt.bytes(first.j.obj('Resource').number('MemoryRequest'))
                      : '',
                ),
              ]),
              ...metaPanels(meta),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _scale(BuildContext context, int now) async {
    final text = await askText(context, title: 'How many pods?', initial: '$now', action: 'Scale', help: '0 stops it');
    final n = int.tryParse(text ?? '');
    if (n == null || n < 0 || n == now || !context.mounted) return;
    await kubeAction(
      context,
      system: system,
      env: env,
      id: 'scale:$ns/$name',
      label: 'Scale $name to $n',
      confirm: n == 0 ? '$name stops: no pod of it runs any more in ${env.name}' : null,
      confirmLabel: 'Stop it',
      done: '$name goes to ${many(n, 'pod')}',
      run: (client) async {
        await kubePatch(client, '$path/scale', {
          'spec': {'replicas': n},
        }, type: mergePatch);
        return null;
      },
    );
  }

  Future<void> _restart(BuildContext context) => kubeAction(
    context,
    system: system,
    env: env,
    id: 'restart:$ns/$name',
    label: 'Restart $name',
    confirm: 'New pods start one after the other in ${env.name}, and the old ones stop as they are ready',
    confirmLabel: 'Restart',
    done: '$name restarts',
    run: (client) async {
      await kubePatch(client, path, {
        'spec': {
          'template': {
            'metadata': {
              'annotations': {'kubectl.kubernetes.io/restartedAt': DateTime.now().toUtc().toIso8601String()},
            },
          },
        },
      });
      return null;
    },
  );

  Future<void> _template(BuildContext context, J app) => openPage<void>(
    context,
    TemplateEditorScreen(
      system: system,
      swarm: false,
      kube: true,
      title: name,
      // Without its own state, so that it can be made anywhere.
      content: toYaml(tidy(app)),
    ),
  );

  Future<void> _redeploy(BuildContext context, List<PodInfo> pods) => kubeAction(
    context,
    system: system,
    env: env,
    id: 'redeploy:$ns/$name',
    label: 'Start $name again',
    confirm: 'All ${pods.length} pods in ${env.name} stop at once, so it can’t be reached until new ones run',
    confirmLabel: 'Start again',
    destructive: true,
    done: 'New pods of $name start',
    run: (client) async {
      for (final p in pods) {
        await client.delete(env.kube(Kind.pod.path(ns, p.name)));
      }
      return null;
    },
  );

  Future<void> _undo(BuildContext context) => runCall(
    context,
    system: system,
    verb: 'POST',
    path: env.kubeInfo('/namespaces/$ns/deployments/$name/rollback'),
    values: const {'revision': 0},
    label: 'Take $name back',
    confirm: 'Its pods are made again with the settings from before the last change',
    confirmLabel: 'Go back',
    done: '$name goes back',
  );

  Future<void> _note(BuildContext context, String now) => openPage<void>(
    context,
    FieldsFormScreen(
      system: system,
      title: 'Note on $name',
      submit: 'Save',
      fields: const [FieldSpec('note', label: 'Note', multiline: true)],
      preset: {'note': now},
      onSubmit: (context, v) => kubeAction(
        context,
        system: system,
        env: env,
        id: 'note:$ns/$name',
        label: 'Save the note',
        done: 'Saved',
        run: (client) async {
          final text = '${v['note'] ?? ''}'.trim();
          await kubePatch(client, path, {
            'metadata': {
              'annotations': {noteAnnotation: text.isEmpty ? null : text},
            },
          }, type: mergePatch);
          return null;
        },
      ),
    ),
  );

  Future<void> _remove(BuildContext context) async {
    final ok = await kubeAction(
      context,
      system: system,
      env: env,
      id: 'remove:$ns/$name',
      label: 'Remove $name',
      confirm: first.release.isNotEmpty
          ? 'It came with the Helm release ${first.release}: the whole release is removed from ${env.name}, with '
                'everything it made. Most volume claims stay'
          : 'Its pods stop in ${env.name}, namespace $ns, and its services, scaling rules and addresses go with it. '
                'Volume claims stay',
      confirmLabel: 'Remove',
      destructive: true,
      typeToConfirm: name,
      done: '$name removed',
      run: (client) async {
        await removeApp(client, env, first);
        return null;
      },
    );
    if (ok && context.mounted) Navigator.of(context).pop();
  }

  Future<void> _autoscale(BuildContext context, J? now) => openPage<void>(
    context,
    FieldsFormScreen(
      system: system,
      title: 'Scale $name by itself',
      submit: 'Save',
      fields: const [
        FieldSpec('on', label: 'Scale by itself', kind: FieldKind.boolean),
        FieldSpec('min', label: 'At least so many pods', kind: FieldKind.integer, min: 1, fallback: 1),
        FieldSpec('max', label: 'At most so many pods', kind: FieldKind.integer, min: 1, fallback: 3),
        FieldSpec(
          'cpu',
          label: 'Busy above so many percent CPU',
          kind: FieldKind.integer,
          min: 1,
          help: 'Of what a pod asks for',
          fallback: 50,
        ),
      ],
      preset: now == null
          ? const {'on': true}
          : {
              'on': true,
              'min': '${now.obj('spec').integer('minReplicas', 1)}',
              'max': '${now.obj('spec').integer('maxReplicas')}',
              'cpu':
                  '${now.obj('spec').objs('metrics').where((m) => m.obj('resource').str('name') == 'cpu').map((m) => m.obj('resource').obj('target').integer('averageUtilization')).firstOrNull ?? 50}',
            },
      onSubmit: (context, v) => kubeAction(
        context,
        system: system,
        env: env,
        id: 'hpa:$ns/$name',
        label: v['on'] == true ? 'Scale $name by itself' : 'Stop scaling $name',
        done: 'Saved',
        run: (client) async {
          final had = now?.obj('metadata').str('name');
          if (v['on'] != true) {
            if (had != null) await client.delete(env.kube(Kind.scaler.path(ns, had)));
            return null;
          }
          final body = scalerOf(
            kind: kind.name,
            app: name,
            namespace: ns,
            min: int.tryParse('${v['min'] ?? ''}') ?? 1,
            max: int.tryParse('${v['max'] ?? ''}') ?? 3,
            cpu: int.tryParse('${v['cpu'] ?? ''}') ?? 50,
          );
          had == null
              ? await client.post(env.kube(Kind.scaler.list(ns)), body: body)
              : await kubePatch(client, env.kube(Kind.scaler.path(ns, had)), {'spec': body['spec']}, type: mergePatch);
          return null;
        },
      ),
    ),
  );

  Future<void> _manifest(BuildContext context, J stack) => openPage<void>(
    context,
    TextEditorScreen(
      system: system,
      title: stack.str('Name', name),
      action: 'Update',
      note: 'What you take out of the file stays in the cluster. Remove it there too',
      load: (client) async => J.of(await client.get('/stacks/${stack.integer('Id')}/file')).str('StackFileContent'),
      onSave: (context, text) => runCall(
        context,
        system: system,
        verb: 'PUT',
        path: '/stacks/${stack.integer('Id')}',
        values: {'endpointId': env.id, 'StackFileContent': text, 'StackName': stack.str('Name')},
        label: 'Update $name',
        confirm: 'The file is applied to ${env.name}. What changed starts again',
        confirmLabel: 'Update',
        done: '$name is updated',
      ),
    ),
  );
}

/// How a service can be reached, in words.
String serviceWords(J spec, J status) {
  final ports = spec.objs('ports');
  final out = [
    for (final i in status.obj('loadBalancer').objs('ingress')) i.str('ip', i.str('hostname')),
  ].where((s) => s.isNotEmpty);
  return dots([
    switch (spec.str('type')) {
      'NodePort' => 'On every node',
      'LoadBalancer' => out.isEmpty ? 'Load balancer, no address yet' : 'Load balancer ${out.join(', ')}',
      'ExternalName' => 'Name for ${spec.str('externalName')}',
      _ => spec.str('clusterIP') == 'None' ? 'Inside the cluster, each pod by name' : 'Inside the cluster',
    },
    ports
        .map(
          (p) =>
              p.integer('nodePort') > 0 ? '${p.integer('nodePort')} to ${p.integer('port')}' : '${p.integer('port')}',
        )
        .join(', '),
  ]);
}

/// The versions a deployment had, newest first.
class RevisionsScreen extends ConsumerWidget {
  const RevisionsScreen({
    super.key,
    required this.system,
    required this.env,
    required this.namespace,
    required this.name,
    required this.selector,
  });

  final String system;
  final Env env;
  final String namespace;
  final String name;
  final Map<String, String> selector;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.kube(Kind.replicaSet.list(namespace));
    final value = watchGet(ref, system, path);
    int number(J r) =>
        int.tryParse(r.obj('metadata').strMap('annotations')['deployment.kubernetes.io/revision'] ?? '') ?? 0;
    return Scaffold(
      appBar: AppBar(title: Text('Versions of $name', overflow: TextOverflow.ellipsis)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final all = [
            for (final r in J.of(data).objs('items'))
              if (r
                  .obj('metadata')
                  .objs('ownerReferences')
                  .any((o) => o.str('kind') == 'Deployment' && o.str('name') == name))
                r,
          ]..sort((a, b) => number(b).compareTo(number(a)));
          return ListView(
            padding: pagePadding,
            children: [
              if (all.isEmpty) const NothingHere('No versions'),
              if (all.isNotEmpty)
                LinkPanel([
                  for (final (i, r) in all.indexed)
                    LinkRow(
                      Ic.history,
                      'Version ${number(r)}${i == 0 ? ', now' : ''}',
                      i == 0
                          ? null
                          : () => runCall(
                              context,
                              system: system,
                              verb: 'POST',
                              path: env.kubeInfo('/namespaces/$namespace/deployments/$name/rollback'),
                              values: {'revision': number(r)},
                              label: 'Take $name back to version ${number(r)}',
                              confirm: 'Its pods are made again with the settings of that version',
                              confirmLabel: 'Go back',
                              done: '$name goes back',
                            ),
                      subtitle: dots([
                        r
                            .obj('spec')
                            .obj('template')
                            .obj('spec')
                            .objs('containers')
                            .map((c) => c.str('image'))
                            .join(', '),
                        age(r.obj('metadata').str('creationTimestamp')),
                      ]),
                    ),
                ]),
            ],
          );
        },
      ),
    );
  }
}

/// Why a node doesn't take a pod with [spec], or nothing when it does.
List<String> refusals(J node, J spec) {
  final labels = node.obj('metadata').strMap('labels');
  final out = <String>[];
  if (node.obj('spec').boolean('unschedulable')) out.add('It is paused');
  bool tolerated(J t) => spec.objs('tolerations').any((o) {
    if (o.str('effect').isNotEmpty && o.str('effect') != t.str('effect')) return false;
    if (o.str('key').isEmpty) return o.str('operator') == 'Exists';
    if (o.str('key') != t.str('key')) return false;
    return o.str('operator') == 'Exists' || o.str('value') == t.str('value');
  });
  for (final t in node.obj('spec').objs('taints')) {
    if (t.str('effect') != 'PreferNoSchedule' && !tolerated(t)) {
      out.add('It keeps pods away with ${t.str('key')}${t.str('value').isEmpty ? '' : '=${t.str('value')}'}');
    }
  }
  spec.strMap('nodeSelector').forEach((k, v) {
    if (labels[k] != v) out.add('It lacks the label $k=$v');
  });
  final terms = spec
      .obj('affinity')
      .obj('nodeAffinity')
      .obj('requiredDuringSchedulingIgnoredDuringExecution')
      .objs('nodeSelectorTerms');
  bool fits(J e) {
    final has = labels[e.str('key')], values = e.strs('values');
    final n = num.tryParse(has ?? ''), limit = num.tryParse(values.firstOrNull ?? '');
    return switch (e.str('operator')) {
      'In' => values.contains(has),
      'NotIn' => !values.contains(has),
      'Exists' => has != null,
      'DoesNotExist' => has == null,
      'Gt' => n != null && limit != null && n > limit,
      'Lt' => n != null && limit != null && n < limit,
      _ => true,
    };
  }

  if (terms.isNotEmpty && !terms.any((t) => t.objs('matchExpressions').every(fits))) {
    final want = terms.first
        .objs('matchExpressions')
        .where((e) => !fits(e))
        .map((e) => '${e.str('key')} ${e.str('operator')} ${e.strs('values').join(', ')}'.trim());
    out.add('Its labels don’t fit: ${want.join('; ')}');
  }
  return out;
}

/// Which nodes take an app.
class PlacementScreen extends ConsumerWidget {
  const PlacementScreen({super.key, required this.system, required this.env, required this.name, required this.spec});

  final String system;
  final Env env;
  final String name;
  final J spec;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.kubeInfo('/nodes');
    final value = watchGet(ref, system, path);
    return Scaffold(
      appBar: AppBar(title: Text('Where $name may run', overflow: TextOverflow.ellipsis)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) => ListView(
          padding: pagePadding,
          children: [
            LinkPanel([
              for (final n in jList(data))
                if (refusals(n, spec) case final why)
                  LinkRow(
                    why.isEmpty ? Ic.circleCheck : Ic.circleX,
                    n.obj('metadata').str('name'),
                    null,
                    subtitle: why.isEmpty ? 'Takes it' : why.join('. '),
                    tone: why.isEmpty ? Tone.success : Tone.danger,
                  ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Apps by the stack they were made with.
class KubeStacks extends ConsumerWidget {
  const KubeStacks({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.kubeInfo('/applications');
    final scope = ref.watch(kubeScopeProvider((system, env.id)));
    final value = watchGet(ref, system, path);
    final off = J
        .of(watchGet(ref, system, '/settings/public').value)
        .obj('GlobalDeploymentOptions')
        .boolean('hideStacksFunctionality');
    return SystemBody(
      system: system,
      value: value,
      onRetry: () => refreshGet(ref, system, path),
      builder: (context, data) {
        final all = <(String, String), List<AppRow>>{};
        for (final j in jList(data)) {
          final a = AppRow(j);
          if (a.stack.isEmpty || (scope.namespace.isNotEmpty && a.namespace != scope.namespace)) continue;
          all.putIfAbsent((a.namespace, a.stack), () => []).add(a);
        }
        final keys = all.keys.toList()..sort((a, b) => '${a.$2} ${a.$1}'.compareTo('${b.$2} ${b.$1}'));
        return RefreshIndicator(
          onRefresh: () => refreshGet(ref, system, path),
          child: ListView(
            padding: pagePadding,
            children: [
              if (off)
                const NothingHere('Stacks are off', message: 'An administrator turned them off in Portainer’s settings')
              else if (keys.isEmpty)
                const NothingHere('No stacks', message: 'Give an app a stack when you make it to see it here'),
              if (!off)
                for (final k in keys) ...[
                  PageHeader(
                    '${k.$2} in ${k.$1}',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(onPressed: () => _logs(context, ref, k, all[k]!), child: const Text('Logs')),
                        TextButton(onPressed: () => _remove(context, k, all[k]!), child: const Text('Remove')),
                      ],
                    ),
                  ),
                  LinkPanel([
                    for (final a in all[k]!)
                      LinkRow(
                        Ic.layers,
                        a.name,
                        () => openApp(context, system, env, a),
                        subtitle: a.state.$1,
                        trailing: a.type == 'Pod' ? 'pod' : '${a.running}/${a.wanted}',
                        tone: a.state.$2 == Tone.danger ? Tone.danger : null,
                      ),
                  ]),
                ],
            ],
          ),
        );
      },
    );
  }

  /// What every pod of the stack writes, by the time it was written.
  Future<void> _logs(BuildContext context, WidgetRef ref, (String, String) of, List<AppRow> apps) async {
    final from = <(String, String, String)>[];
    try {
      final client = await ref.read(systemClientProvider(system).future);
      final pods = J.of(await client.get(env.kube(Kind.pod.list(of.$1)))).objs('items').map(PodInfo.new).toList();
      for (final a in apps) {
        final selector = a.type == 'Pod'
            ? const <String, String>{}
            : (await readObject(client, env, a.kind, of.$1, a.name)).obj('spec').obj('selector').strMap('matchLabels');
        for (final p in pods) {
          if (a.type == 'Pod' ? p.name == a.name : matches(selector, p.j.obj('metadata').strMap('labels'))) {
            from.addAll([for (final c in p.containers) (of.$1, p.name, c.str('name'))]);
          }
        }
      }
    } on SystemException catch (e) {
      if (context.mounted) showMessage(context, e.message);
      return;
    }
    if (!context.mounted) return;
    if (from.isEmpty) return showMessage(context, 'It has no pods right now');
    await openPage<void>(
      context,
      LogScreen(
        source: KubeLog(system: system, env: env, title: of.$2, from: from),
      ),
    );
  }

  Future<void> _remove(BuildContext context, (String, String) of, List<AppRow> apps) => kubeAction(
    context,
    system: system,
    env: env,
    id: 'stack-remove:${of.$1}/${of.$2}',
    label: 'Remove ${of.$2}',
    confirm:
        'What goes in ${of.$1}: ${apps.map((a) => a.name).join(', ')}. The pods stop, and their services, scaling rules and addresses go with them. Volume claims stay',
    confirmLabel: 'Remove',
    destructive: true,
    typeToConfirm: of.$2,
    done: '${of.$2} is removed',
    run: (client) async {
      for (final a in apps) {
        await removeApp(client, env, a);
      }
      return null;
    },
  );
}
