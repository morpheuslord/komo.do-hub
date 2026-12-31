import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../core/util/redact.dart';
import '../../features/logs/log_screen.dart';
import '../../ui/drawings/containers.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/looks.dart';
import '../../ui/drawings/machines.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../core/system_client.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../state/system_actions.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import 'access.dart';
import 'container_screen.dart' show since;
import 'files_screen.dart';
import 'host_screen.dart';
import 'images.dart' show registryHeader;
import 'logs.dart';
import 'models.dart';
import 'portainer_client.dart';
import 'service_form.dart';
import 'stacks.dart' show openStack;

/// Pages only a swarm has.
List<Entry> swarmEntries(Env env) => [
  PageEntry(
    'Machines',
    Ic.server,
    (s, p) => NodesScreen(system: s, env: env),
    subtitle: 'And what runs on each',
  ),
  PageEntry(
    'Configs',
    Ic.fileCog,
    (s, p) => KeptScreen(system: s, env: env, secrets: false),
    subtitle: 'Files that services read',
  ),
  PageEntry(
    'Secrets',
    Ic.keyRound,
    (s, p) => KeptScreen(system: s, env: env, secrets: true),
    subtitle: 'Passwords and keys that services read',
  ),
];

/// How the tasks of a service are doing: how many run of how many.
(int, int, String) replicasOf(J service, List<J> tasks, int nodes) {
  final mode = service.obj('Spec').obj('Mode');
  final own = tasks.where((t) => t.str('ServiceID') == service.str('ID'));
  final on = own.where((t) => t.obj('Status').str('State') == 'running' && t.str('DesiredState') == 'running').length;
  if (mode.has('Replicated')) return (on, mode.obj('Replicated').integer('Replicas', 1), 'copies');
  if (mode.has('Global')) {
    final want = own.where((t) => t.str('DesiredState') == 'running').length;
    return (on, want == 0 ? nodes : want, 'on each machine');
  }
  final job = mode.obj('ReplicatedJob');
  final done = own.where((t) => t.obj('Status').str('State') == 'complete').length;
  return (done, job.integer('TotalCompletions', 1), 'jobs done');
}

(String, Tone) serviceState((int, int, String) r) {
  final (on, want, what) = r;
  if (what == 'jobs done') return ('$on of $want done', on >= want ? Tone.success : Tone.busy);
  if (want == 0) return ('Scaled to none', Tone.idle);
  return ('$on of $want', on >= want ? Tone.success : (on == 0 ? Tone.danger : Tone.warning));
}

String imageName(String image) => image.contains('@') ? image.substring(0, image.indexOf('@')) : image;

/// Every service of a swarm.
class ServicesView extends ConsumerStatefulWidget {
  const ServicesView({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  ConsumerState<ServicesView> createState() => _ServicesViewState();
}

class _ServicesViewState extends ConsumerState<ServicesView> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final system = widget.system, env = widget.env;
    final value = watchGet(ref, system, env.docker('/services'), withStatus);
    final can = watchAccess(ref, system).can('POST', '/endpoints/{env}/docker/services/create');
    Future<void> refresh() => Future.wait([
      refreshGet(ref, system, env.docker('/services'), withStatus),
      refreshGet(ref, system, env.docker('/tasks')),
    ]);
    return Scaffold(
      floatingActionButton: can
          ? CreateButton(
              label: 'New service',
              onPressed: () => openPage<void>(context, ServiceFormScreen(system: system, env: env)),
            )
          : null,
      body: SystemBody(
        system: system,
        value: value,
        onRetry: refresh,
        builder: (context, data) {
          final all = jList(data)..sort((a, b) => _name(a).compareTo(_name(b)));
          final words = _filter.toLowerCase().split(' ').where((w) => w.isNotEmpty);
          final shown = all.where((s) => words.every(_name(s).toLowerCase().contains)).toList();
          return RefreshIndicator(
            onRefresh: refresh,
            child: ListView(
              padding: pagePadding,
              children: [
                if (all.length > 6)
                  ListFilterField(hint: 'Find a service', onChanged: (v) => setState(() => _filter = v)),
                if (all.isEmpty)
                  const EmptyState(
                    icon: Ic.boxes,
                    title: 'No services',
                    message: 'A service keeps as many copies of a container running as you say, on any machine',
                  ),
                if (all.isNotEmpty && shown.isEmpty) const NoMatches(),
                for (final s in shown)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: ServiceTile(system: system, env: env, service: s),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

String _name(J service) => service.obj('Spec').str('Name');

/// One service in a list.
class ServiceTile extends ConsumerWidget {
  const ServiceTile({super.key, required this.system, required this.env, required this.service});

  final String system;
  final Env env;
  final J service;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette, s = service;
    final tasks = watchGet(ref, system, env.docker('/tasks'));
    final nodes = watchGet(ref, system, env.docker('/nodes'));
    final (words, tone) = tasks.hasValue
        ? serviceState(replicasOf(s, jList(tasks.value), jList(nodes.value).length))
        : ('', Tone.idle);
    final ports = s.obj('Endpoint').objs('Ports').where((e) => e.integer('PublishedPort') > 0);
    return Panel(
      onTap: () => openPage<void>(context, ServiceScreen(system: system, env: env, first: s)),
      child: Row(
        children: [
          RowGlyph.container(switch (tone) {
            Tone.success => Look.running,
            Tone.danger => Look.lost,
            Tone.warning => Look.unhealthy,
            Tone.busy => Look.busy,
            Tone.idle => Look.stopped,
          }),
          const SizedBox(width: Space.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _name(s),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
                ),
                Text(
                  dots([
                    imageName(s.obj('Spec').obj('TaskTemplate').obj('ContainerSpec').str('Image')),
                    ports.map((e) => ':${e.integer('PublishedPort')}').join(' '),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall!.copyWith(color: p.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.x2),
          if (words.isNotEmpty) StatusLabel('', text: words, tone: tone, dense: true),
        ],
      ),
    );
  }
}

/// How a task of a swarm is doing.
(String, Tone, Look) taskState(J t) {
  final want = t.str('DesiredState'), now = t.obj('Status').str('State');
  return switch (now) {
    'running' => ('Running', Tone.success, Look.running),
    'complete' => ('Done', Tone.idle, Look.stopped),
    'shutdown' || 'remove' => ('Stopped', Tone.idle, Look.stopped),
    'failed' || 'rejected' || 'orphaned' => (
      now == 'failed'
          ? 'Failed'
          : now == 'rejected'
          ? 'Refused'
          : 'Machine lost',
      want == 'shutdown' ? Tone.idle : Tone.danger,
      want == 'shutdown' ? Look.stopped : Look.unhealthy,
    ),
    'pending' => ('No machine fits', Tone.warning, Look.busy),
    '' => ('Unknown', Tone.idle, Look.unknown),
    final s => ('${s[0].toUpperCase()}${s.substring(1)}', Tone.busy, Look.busy),
  };
}

/// Sends the whole description of a service again with [change] made to it.
/// Docker drops what is left out.
Future<void> updateService(
  SystemClient client,
  Env env,
  String id,
  void Function(Map<String, dynamic> spec) change, {
  Map<String, Object?> query = const {},
  String registry = '',
}) async {
  final now = J.of(await client.get(env.docker('/services/$id')));
  // A deep copy, so that a refused change leaves nothing behind.
  final spec = jsonDecode(jsonEncode(now['Spec'])) as Map<String, dynamic>;
  change(spec);
  await client.send(
    'POST',
    env.docker('/services/$id/update'),
    query: {
      'version': now.obj('Version').integer('Index'),
      // Otherwise the login for its image would be lost.
      if (registry.isEmpty) 'registryAuthFrom': 'spec',
      ...query,
    },
    body: spec,
    headers: registryHeader(registry),
  );
}

/// One service: its tasks, its settings and every step on it.
class ServiceScreen extends ConsumerWidget {
  const ServiceScreen({super.key, required this.system, required this.env, required this.first});

  final String system;
  final Env env;
  final J first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = first.str('ID'), path = env.docker('/services/$id');
    final value = watchGet(ref, system, path);
    final s = value.hasValue ? J.of(value.value) : first;
    final spec = s.obj('Spec'), task = spec.obj('TaskTemplate'), box = task.obj('ContainerSpec');
    final name = spec.str('Name');
    final nodes = jList(watchGet(ref, system, env.docker('/nodes')).value);
    final hosts = {for (final n in nodes) n.str('ID'): n.obj('Description').str('Hostname')};
    final every = jList(watchGet(ref, system, env.docker('/tasks')).value);
    final tasks = [
      for (final t in every)
        if (t.str('ServiceID') == id) t,
    ]..sort((a, b) => b.str('CreatedAt').compareTo(a.str('CreatedAt')));
    final live = tasks.where((t) => t.str('DesiredState') == 'running').toList();
    final (words, tone) = serviceState(replicasOf(s, every, nodes.length));
    final update = s.obj('UpdateStatus');
    final stack = spec.strMap('Labels')['com.docker.stack.namespace'] ?? '';
    final networks = {
      for (final n in jList(watchGet(ref, system, env.docker('/networks')).value)) n.str('Id'): n.str('Name'),
    };
    final access = watchAccess(ref, system);
    final can = access.can('POST', '/endpoints/{env}/docker/services/{id}/update');
    final own = imageName(box.str('Image')).startsWith('portainer/');
    final limits = task.obj('Resources').obj('Limits');
    final error = live.map((t) => t.obj('Status').str('Err')).where((e) => e.isNotEmpty).firstOrNull;
    Future<void> refresh() =>
        Future.wait([refreshGet(ref, system, path), refreshGet(ref, system, env.docker('/tasks'))]);
    return Scaffold(
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          if (can)
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Ic.trash2, size: 20),
              onPressed: () async {
                final ok = await runCall(
                  context,
                  system: system,
                  verb: 'DELETE',
                  path: path,
                  label: 'Remove $name',
                  confirm:
                      'Every copy is stopped and removed on all machines${own ? '. This is part of Portainer itself: '
                                'without it the app may lose the way to this environment' : ''}',
                  confirmLabel: 'Remove',
                  destructive: true,
                  typeToConfirm: name,
                  done: '$name removed',
                );
                if (ok && context.mounted) Navigator.of(context).pop();
              },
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
              if (live.isNotEmpty)
                Center(
                  child: DrawingView(
                    StackDrawing(name, [
                      for (final t in live) Unit(hosts[t.str('NodeID')] ?? '${t.integer('Slot')}', taskState(t).$3),
                    ]),
                    maxHeight: 240,
                    maxWidth: 340,
                  ),
                ),
              if (error != null)
                InlineNotice(
                  error,
                  tone: NoticeTone.danger,
                  margin: const EdgeInsets.only(bottom: Space.x3),
                ),
              if (update.str('State').isNotEmpty && update.str('State') != 'completed')
                InlineNotice(
                  switch (update.str('State')) {
                    'updating' => 'It is being updated',
                    'paused' => 'The update stopped after a failure: ${update.str('Message')}',
                    'rollback_started' => 'It is going back to the settings before',
                    'rollback_paused' => 'Going back stopped: ${update.str('Message')}',
                    'rollback_completed' => 'It went back to the settings before',
                    final x => x,
                  },
                  tone: update.str('State').contains('paused') ? NoticeTone.danger : NoticeTone.info,
                  margin: const EdgeInsets.only(bottom: Space.x3),
                ),
              Wrap(
                spacing: Space.x2,
                runSpacing: Space.x2,
                children: [
                  if (can && spec.obj('Mode').has('Replicated'))
                    FilledButton.icon(
                      onPressed: () =>
                          _scale(context, id, name, spec.obj('Mode').obj('Replicated').integer('Replicas')),
                      icon: const Icon(Ic.scaling, size: 16),
                      label: const Text('Scale'),
                    ),
                  if (can)
                    OutlinedButton.icon(
                      onPressed: () => openPage<void>(
                        context,
                        ServiceFormScreen(system: system, env: env, service: s, networks: networks),
                      ),
                      icon: const Icon(Ic.pencil, size: 16),
                      label: const Text('Edit'),
                    ),
                  if (can)
                    OutlinedButton.icon(
                      onPressed: () => _force(context, id, name),
                      icon: const Icon(Ic.rotateCw, size: 16),
                      label: const Text('Update'),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => openPage<void>(
                      context,
                      LogScreen(
                        source: DockerLog(
                          system: system,
                          path: env.docker('/services/$id/logs'),
                          title: name,
                          query: const {'details': false},
                        ),
                      ),
                    ),
                    icon: const Icon(Ic.scrollText, size: 16),
                    label: const Text('Logs'),
                  ),
                  if (can && s.has('PreviousSpec'))
                    OutlinedButton.icon(
                      onPressed: () => runSystemAction(
                        context,
                        SystemAction(
                          system: system,
                          id: 'rollback:$id',
                          label: 'Go back to the settings before',
                          confirm: 'The last change to $name is undone. Its copies are made again one after the other',
                          confirmLabel: 'Go back',
                          done: '$name goes back',
                          run: (client) async {
                            await updateService(client, env, id, (_) {}, query: const {'rollback': 'previous'});
                            return null;
                          },
                        ),
                      ),
                      icon: const Icon(Ic.undo2, size: 16),
                      label: const Text('Go back'),
                    ),
                ],
              ),
              PageHeader('Copies (${live.length})'),
              if (tasks.isEmpty) Panel(child: Text('None yet', style: context.text.bodySmall)),
              if (tasks.isNotEmpty)
                LinkPanel([
                  for (final t in [...live, ...tasks.where((t) => t.str('DesiredState') != 'running').take(8)])
                    LinkRow(
                      Ic.container,
                      dots([if (t.integer('Slot') > 0) '$name.${t.integer('Slot')}' else name, hosts[t.str('NodeID')]]),
                      () => openPage<void>(context, TaskScreen(system: system, env: env, task: t, name: name)),
                      subtitle: dots([taskState(t).$1, since(t.obj('Status').str('Timestamp'))]),
                      tone: taskState(t).$2,
                    ),
                ]),
              const PageHeader('Settings'),
              FactsPanel(
                [
                  ('Image', imageName(box.str('Image'))),
                  ('Command', redactCommand([...box.strs('Command'), ...box.strs('Args')]).join(' ')),
                  for (final e in s.obj('Endpoint').objs('Ports'))
                    (
                      'Port',
                      '${e.integer('PublishedPort')} to ${e.integer('TargetPort')}/${e.str('Protocol')}'
                          '${e.str('PublishMode') == 'host' ? ', on its own machine only' : ''}',
                    ),
                  (
                    'Networks',
                    task.objs('Networks').map((n) => networks[n.str('Target')] ?? shortId(n.str('Target'))).join(', '),
                  ),
                  (
                    'Limits',
                    dots([
                      if (limits.number('NanoCPUs') > 0) '${limits.number('NanoCPUs') / 1e9} CPU',
                      if (limits.number('MemoryBytes') > 0) Fmt.bytes(limits.number('MemoryBytes')),
                    ]),
                  ),
                  ('Only where', task.obj('Placement').strs('Constraints').join(', ')),
                  ('Configs', box.objs('Configs').map((c) => c.str('ConfigName')).join(', ')),
                  ('Secrets', box.objs('Secrets').map((c) => c.str('SecretName')).join(', ')),
                  ('Created', since(s.str('CreatedAt'))),
                  ('Changed', since(s.str('UpdatedAt'))),
                  ('ID', id),
                ],
                mono: const {'ID', 'Image'},
              ),
              if (box.objs('Mounts').isNotEmpty) ...[
                const PageHeader('Files kept outside'),
                FactsPanel([
                  for (final m in box.objs('Mounts'))
                    (m.str('Target'), dots([m.str('Source'), if (m.boolean('ReadOnly')) 'read only'])),
                ]),
              ],
              if (box.strs('Env').isNotEmpty) ...[
                const PageHeader('Environment variables'),
                PairsPanel(readPairs(box.strs('Env').join('\n'))),
              ],
              if (spec.strMap('Labels').isNotEmpty) ...[
                const PageHeader('Labels'),
                PairsPanel(spec.strMap('Labels'), hide: false),
              ],
              const SizedBox(height: Space.x4),
              LinkPanel([
                if (stack.isNotEmpty)
                  LinkRow(
                    Ic.layers,
                    'Stack',
                    () => openStack(context, system, env, stack, swarm: true),
                    trailing: stack,
                  ),
                LinkRow(
                  Ic.webhook,
                  'Webhook',
                  () => openPage<void>(context, ServiceHookScreen(system: system, env: env, service: id, name: name)),
                  subtitle: 'An address that updates the service when it is called',
                ),
                ownershipRow(
                  context,
                  system: system,
                  control: s.obj('Portainer').obj('ResourceControl'),
                  resource: id,
                  type: 2,
                  name: name,
                  inherited: stack.isNotEmpty ? 'the stack $stack' : null,
                ),
                LinkRow(
                  Ic.braces,
                  'Inspect',
                  () => openPage<void>(context, JsonScreen(system: system, title: name, path: path)),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _scale(BuildContext context, String id, String name, int now) async {
    final text = await askText(
      context,
      title: 'How many copies of $name?',
      initial: '$now',
      help: 'None stops it without removing it',
      action: 'Scale',
    );
    final n = int.tryParse(text ?? '');
    if (text == null || !context.mounted) return;
    if (n == null || n < 0) return showMessage(context, 'Enter a number');
    await runSystemAction(
      context,
      SystemAction(
        system: system,
        id: 'scale:$id',
        label: 'Scale $name',
        done: '$name has ${many(n, 'copy', 'copies')} now',
        run: (client) async {
          await updateService(client, env, id, (spec) {
            (spec['Mode'] as Map<String, dynamic>)['Replicated'] = {'Replicas': n};
          });
          return null;
        },
      ),
    );
  }

  Future<void> _force(BuildContext context, String id, String name) => openPage<void>(
    context,
    FieldsFormScreen(
      system: system,
      title: 'Update $name',
      submit: 'Update',
      fields: const [FieldSpec('pull', label: 'Get the newest image', kind: FieldKind.boolean)],
      preset: const {'pull': true},
      plan: const FormPlan(note: 'Every copy is made again, one after the other, with the same settings'),
      onSubmit: (context, v) => runCall(
        context,
        system: system,
        verb: 'PUT',
        path: '/endpoints/${env.id}/forceupdateservice',
        values: {'ServiceID': id, 'PullImage': v['pull'] == true},
        label: 'Update $name',
        done: '$name is being updated',
      ),
    ),
  );
}

/// One copy of a service.
class TaskScreen extends ConsumerWidget {
  const TaskScreen({super.key, required this.system, required this.env, required this.task, required this.name});

  final String system;
  final Env env;
  final J task;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.docker('/tasks/${task.str('ID')}');
    final value = watchGet(ref, system, path);
    final t = value.hasValue ? J.of(value.value) : task, status = t.obj('Status');
    final (words, tone, _) = taskState(t);
    final nodes = jList(watchGet(ref, system, env.docker('/nodes')).value);
    final host = nodes.where((n) => n.str('ID') == t.str('NodeID')).firstOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(t.integer('Slot') > 0 ? '$name.${t.integer('Slot')}' : name)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, _) => ListView(
          padding: pagePadding,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: StatusLabel('', text: words, tone: tone),
            ),
            if (status.str('Err').isNotEmpty)
              InlineNotice(
                status.str('Err'),
                tone: NoticeTone.danger,
                margin: const EdgeInsets.symmetric(vertical: Space.x3),
              ),
            const SizedBox(height: Space.x3),
            FactsPanel(
              [
                ('Machine', host?.obj('Description').str('Hostname') ?? ''),
                ('Said', status.str('Message')),
                ('Since', since(status.str('Timestamp'))),
                ('Made', since(t.str('CreatedAt'))),
                ('Image', imageName(t.obj('Spec').obj('ContainerSpec').str('Image'))),
                ('Container', status.obj('ContainerStatus').str('ContainerID')),
                if (status.obj('ContainerStatus').has('ExitCode'))
                  ('Exit code', '${status.obj('ContainerStatus').integer('ExitCode')}'),
                ('Addresses', t.objs('NetworksAttachments').expand((n) => n.strs('Addresses')).join(', ')),
              ],
              mono: const {'Container', 'Image'},
            ),
            const SizedBox(height: Space.x4),
            LinkPanel([
              LinkRow(
                Ic.scrollText,
                'Logs',
                () => openPage<void>(
                  context,
                  LogScreen(
                    source: DockerLog(system: system, path: '$path/logs', title: name),
                  ),
                ),
              ),
              LinkRow(
                Ic.braces,
                'Inspect',
                () => openPage<void>(context, JsonScreen(system: system, title: name, path: path)),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// The address that updates a service.
class ServiceHookScreen extends ConsumerWidget {
  const ServiceHookScreen({
    super.key,
    required this.system,
    required this.env,
    required this.service,
    required this.name,
  });

  final String system;
  final Env env;
  final String service;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = {
      'filters': jsonEncode({'ResourceID': service, 'EndpointID': env.id}),
    };
    final value = watchGet(ref, system, '/webhooks', query);
    final address = ref.watch(systemProfileProvider(system))?.address;
    return Scaffold(
      appBar: AppBar(title: const Text('Webhook')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, '/webhooks', query),
        builder: (context, data) {
          final hook = jList(data).firstOrNull;
          return ListView(
            padding: pagePadding,
            children: [
              Text(
                'Whoever calls the address with POST updates $name with the newest image. It needs no login, so keep it '
                'like a password. A build can call it once it has pushed an image',
                style: context.text.bodyMedium!.copyWith(color: context.palette.textSecondary),
              ),
              const SizedBox(height: Space.x4),
              if (hook == null)
                FilledButton(
                  onPressed: () => openPage<void>(
                    context,
                    FieldsFormScreen(
                      system: system,
                      title: 'Make a webhook',
                      submit: 'Make it',
                      place: env.place,
                      fields: const [
                        FieldSpec(
                          'registry',
                          label: 'Registry',
                          format: 'registry',
                          help: 'Whose login gets the newest image. None for a public one',
                        ),
                      ],
                      onSubmit: (context, v) => runCall(
                        context,
                        system: system,
                        verb: 'POST',
                        path: '/webhooks',
                        values: {
                          'ResourceID': service,
                          'EndpointID': env.id,
                          'RegistryID': int.tryParse('${v['registry']}') ?? 0,
                          'WebhookType': 1,
                        },
                        label: 'Make a webhook',
                        done: 'The webhook is there',
                      ),
                    ),
                  ),
                  child: const Text('Make a webhook'),
                )
              else
                LinkPanel([
                  LinkRow(
                    Ic.copy,
                    'Copy the address',
                    () => copyToClipboard(
                      context,
                      '$address/api/webhooks/${hook.str('Token')}',
                      what: 'Webhook',
                      secret: true,
                      clearAfter: const Duration(minutes: 1),
                    ),
                  ),
                  LinkRow(
                    Ic.trash2,
                    'Remove it',
                    () => runCall(
                      context,
                      system: system,
                      verb: 'DELETE',
                      path: '/webhooks/${hook.integer('Id')}',
                      label: 'Remove the webhook',
                      confirm: 'Whoever calls the address gets an error from then on',
                      confirmLabel: 'Remove',
                      destructive: true,
                      done: 'The webhook is gone',
                    ),
                    tone: Tone.danger,
                  ),
                ]),
            ],
          );
        },
      ),
    );
  }
}

/// The machines of a swarm with what runs on each.
class NodesScreen extends ConsumerWidget {
  const NodesScreen({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, env.docker('/nodes'));
    final tasks = jList(watchGet(ref, system, env.docker('/tasks')).value);
    final names = {
      for (final s in jList(watchGet(ref, system, env.docker('/services'), withStatus).value)) s.str('ID'): _name(s),
    };
    Future<void> refresh() =>
        Future.wait([refreshGet(ref, system, env.docker('/nodes')), refreshGet(ref, system, env.docker('/tasks'))]);
    return Scaffold(
      appBar: AppBar(title: const Text('Machines')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: refresh,
        builder: (context, data) => RefreshIndicator(
          onRefresh: refresh,
          child: ListView(
            padding: pagePadding,
            children: [
              for (final n in jList(data)) ...[
                () {
                  final on = tasks
                      .where((t) => t.str('NodeID') == n.str('ID') && t.str('DesiredState') == 'running')
                      .toList();
                  final (words, tone) = nodeState(n);
                  final d = n.obj('Description'), r = d.obj('Resources');
                  return Padding(
                    padding: const EdgeInsets.only(bottom: Space.x3),
                    child: Panel(
                      onTap: () => openPage<void>(context, NodeScreen(system: system, env: env, first: n)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              RowGlyph.server(_link(n)),
                              const SizedBox(width: Space.x3),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      d.str('Hostname'),
                                      style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
                                    ),
                                    Text(
                                      dots([
                                        n.obj('Spec').str('Role') == 'manager' ? 'Manager' : 'Worker',
                                        if (n.obj('ManagerStatus').boolean('Leader')) 'leads',
                                        many((r.number('NanoCPUs') / 1e9).round(), 'CPU'),
                                        Fmt.bytes(r.number('MemoryBytes')),
                                      ]),
                                      style: context.text.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              StatusLabel('', dense: true, text: words, tone: tone),
                            ],
                          ),
                          if (on.isNotEmpty)
                            Center(
                              child: DrawingView(
                                FloorDrawing(d.str('Hostname'), [
                                  for (final t in on)
                                    Block(names[t.str('ServiceID')] ?? '', taskState(t).$3, kind: BlockKind.container),
                                ]),
                                maxWidth: 280,
                              ),
                            ),
                          Text(
                            on.isEmpty
                                ? 'Nothing runs here'
                                : {for (final t in on) names[t.str('ServiceID')] ?? 'a removed service'}.join(', '),
                            style: context.text.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  );
                }(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

(String, Tone) nodeState(J n) {
  if (n.obj('Status').str('State') != 'ready') return ('Not reachable', Tone.danger);
  return switch (n.obj('Spec').str('Availability')) {
    'drain' => ('Drained', Tone.idle),
    'pause' => ('Takes nothing new', Tone.idle),
    _ => ('Ready', Tone.success),
  };
}

Link _link(J n) => n.obj('Status').str('State') != 'ready'
    ? Link.lost
    : n.obj('Spec').str('Availability') == 'active'
    ? Link.ok
    : Link.disabled;

/// One machine of a swarm.
class NodeScreen extends ConsumerWidget {
  const NodeScreen({super.key, required this.system, required this.env, required this.first});

  final String system;
  final Env env;
  final J first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = first.str('ID'), path = env.docker('/nodes/$id');
    final value = watchGet(ref, system, path);
    final n = value.hasValue ? J.of(value.value) : first;
    final spec = n.obj('Spec'), d = n.obj('Description');
    final host = d.str('Hostname');
    final access = watchAccess(ref, system);
    final can = access.can('POST', '/endpoints/{env}/docker/nodes/{id}/update');
    final (words, tone) = nodeState(n);
    final names = {
      for (final s in jList(watchGet(ref, system, env.docker('/services'), withStatus).value)) s.str('ID'): _name(s),
    };
    final tasks = [
      for (final t in jList(watchGet(ref, system, env.docker('/tasks')).value))
        if (t.str('NodeID') == id && t.str('DesiredState') == 'running') t,
    ];
    final manager = spec.str('Role') == 'manager';
    return Scaffold(
      appBar: AppBar(title: Text(host)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, _) => ListView(
          padding: pagePadding,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: StatusLabel('', text: words, tone: tone),
            ),
            Center(
              child: DrawingView(
                ServerDrawing(ServerFigures(name: host, link: _link(n), cpu: 0, memory: 0, disk: 0)),
                maxWidth: 240,
              ),
            ),
            if (can)
              Wrap(
                spacing: Space.x2,
                runSpacing: Space.x2,
                children: [
                  for (final (state, label, what) in [
                    (
                      'active',
                      'Use it again',
                      'New copies may start here again. The ones that left don’t come back by themselves',
                    ),
                    ('pause', 'Take nothing new', 'What runs here stays, but nothing new starts here'),
                    (
                      'drain',
                      'Empty it',
                      'Every copy of a service here moves to another machine. Use it before you work on this one',
                    ),
                  ])
                    if (spec.str('Availability') != state)
                      OutlinedButton(
                        onPressed: () => _change(context, id, host, label, what, {'Availability': state}),
                        child: Text(label),
                      ),
                  OutlinedButton(
                    onPressed: () => _change(
                      context,
                      id,
                      host,
                      manager ? 'Make it a worker' : 'Make it a manager',
                      manager
                          ? 'It no longer takes part in running the swarm. Keep an odd number of managers, three or more'
                          : 'It can then change the whole swarm, and keeps a copy of its secrets',
                      {'Role': manager ? 'worker' : 'manager'},
                    ),
                    child: Text(manager ? 'Make it a worker' : 'Make it a manager'),
                  ),
                ],
              ),
            const PageHeader('Machine'),
            FactsPanel(
              [
                ('Role', manager ? 'Manager${n.obj('ManagerStatus').boolean('Leader') ? ', leads' : ''}' : 'Worker'),
                ('Address', n.obj('Status').str('Addr')),
                ('Kind', dots([d.obj('Platform').str('OS'), d.obj('Platform').str('Architecture')])),
                ('CPU', many((d.obj('Resources').number('NanoCPUs') / 1e9).round(), 'core')),
                ('Memory', Fmt.bytes(d.obj('Resources').number('MemoryBytes'))),
                ('Engine', d.obj('Engine').str('EngineVersion')),
                ('Joined', since(n.str('CreatedAt'))),
                ('ID', id),
              ],
              mono: const {'ID', 'Address'},
            ),
            PageHeader(
              'Labels',
              trailing: can
                  ? TextButton(onPressed: () => _labels(context, id, host, spec), child: const Text('Edit'))
                  : null,
            ),
            PairsPanel(spec.strMap('Labels'), hide: false),
            PageHeader('Runs here (${tasks.length})'),
            if (tasks.isEmpty) Panel(child: Text('Nothing', style: context.text.bodySmall)),
            if (tasks.isNotEmpty)
              LinkPanel([
                for (final t in tasks)
                  LinkRow(
                    Ic.container,
                    names[t.str('ServiceID')] ?? shortId(t.str('ServiceID')),
                    () => openPage<void>(
                      context,
                      TaskScreen(system: system, env: env, task: t, name: names[t.str('ServiceID')] ?? 'Copy'),
                    ),
                    subtitle: taskState(t).$1,
                    tone: taskState(t).$2,
                  ),
              ]),
            const SizedBox(height: Space.x4),
            LinkPanel([
              if (env.isAgent)
                LinkRow(
                  Ic.server,
                  'Host',
                  () => openPage<void>(context, HostScreen(system: system, env: env, node: host)),
                  subtitle: 'Its engine, and what takes up its drive',
                ),
              if (env.isAgent &&
                  access.may('admin') &&
                  env.j.obj('SecuritySettings').boolean('enableHostManagementFeatures'))
                LinkRow(
                  Ic.folder,
                  'Files',
                  () => openPage<void>(
                    context,
                    FilesScreen(
                      system: system,
                      env: env,
                      title: 'Files of $host',
                      root: '/host',
                      at: {PortainerClient.nodeKey: host},
                    ),
                  ),
                  subtitle: 'Everything on the machine, with full rights',
                ),
              LinkRow(
                Ic.braces,
                'Inspect',
                () => openPage<void>(context, JsonScreen(system: system, title: host, path: path)),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Future<bool> _change(
    BuildContext context,
    String id,
    String host,
    String label,
    String? what,
    Map<String, Object?> values,
  ) => runSystemAction(
    context,
    SystemAction(
      system: system,
      id: 'node:$id',
      label: label,
      confirm: what,
      done: '$host is changed',
      run: (client) async {
        final now = J.of(await client.get(env.docker('/nodes/$id')));
        await client.post(
          env.docker('/nodes/$id/update'),
          query: {'version': now.obj('Version').integer('Index')},
          body: {...now.obj('Spec').raw, ...values},
        );
        return null;
      },
    ),
  );

  Future<void> _labels(BuildContext context, String id, String host, J spec) => openPage<void>(
    context,
    FieldsFormScreen(
      system: system,
      title: 'Labels of $host',
      submit: 'Save',
      fields: const [FieldSpec('labels', label: 'Labels', multiline: true, hint: 'key=value')],
      preset: {'labels': writePairs(spec.strMap('Labels'))},
      plan: const FormPlan(note: 'A service can ask for machines with a label, like node.labels.disk==ssd'),
      onSubmit: (context, v) =>
          _change(context, id, host, 'Change the labels', null, {'Labels': readPairs('${v['labels'] ?? ''}')}),
    ),
  );
}

/// The configs or the secrets of a swarm.
class KeptScreen extends ConsumerWidget {
  const KeptScreen({super.key, required this.system, required this.env, required this.secrets});

  final String system;
  final Env env;
  final bool secrets;

  String get _kind => secrets ? 'secrets' : 'configs';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.docker('/$_kind');
    final value = watchGet(ref, system, path);
    final can = watchAccess(ref, system).can('POST', '/endpoints/{env}/docker/$_kind/create');
    return Scaffold(
      appBar: AppBar(title: Text(secrets ? 'Secrets' : 'Configs')),
      floatingActionButton: can
          ? CreateButton(label: secrets ? 'New secret' : 'New config', onPressed: () => _create(context))
          : null,
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final all = jList(data)..sort((a, b) => _name(a).compareTo(_name(b)));
          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, path),
            child: ListView(
              padding: pagePadding,
              children: [
                if (all.isEmpty)
                  EmptyState(
                    icon: secrets ? Ic.keyRound : Ic.fileCog,
                    title: secrets ? 'No secrets' : 'No configs',
                    message: secrets
                        ? 'A service reads a secret from /run/secrets. Nobody can read it here afterwards'
                        : 'A config is a file that services read, kept in the swarm',
                  ),
                if (all.isNotEmpty)
                  LinkPanel([
                    for (final j in all)
                      LinkRow(
                        secrets ? Ic.keyRound : Ic.fileCog,
                        _name(j),
                        () => openPage<void>(
                          context,
                          _KeptItem(system: system, env: env, secret: secrets, row: j, again: _create),
                        ),
                        subtitle: since(j.str('CreatedAt')),
                      ),
                  ]),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _create(BuildContext context, {String name = '', String text = ''}) => openPage<void>(
    context,
    FieldsFormScreen(
      system: system,
      title: secrets ? 'New secret' : 'New config',
      submit: 'Create',
      fields: [
        const FieldSpec('Name', label: 'Name', optional: false),
        FieldSpec('Data', label: secrets ? 'Secret' : 'Content', multiline: true, optional: false, secret: secrets),
        const FieldSpec('labels', label: 'Labels', multiline: true, hint: 'key=value'),
        ...accessFields(context, system),
      ],
      preset: {'Name': name, 'Data': text},
      plan: FormPlan(
        groups: [
          FormGroup(secrets ? 'Secret' : 'Config', const ['Name', 'Data', 'labels']),
          accessGroup,
        ],
        note: secrets
            ? 'Docker can’t change or show a secret later. To replace it, make another one and use that in the service'
            : 'Docker can’t change a config later. To replace it, make another one and use that in the service',
      ),
      onSubmit: (context, v) => runCall(
        context,
        system: system,
        verb: 'POST',
        path: env.docker('/$_kind/create'),
        values: {
          'Name': v['Name'],
          'Data': base64.encode(utf8.encode('${v['Data']}')),
          'Labels': readPairs('${v['labels'] ?? ''}'),
          accessKey: accessOf(v),
        },
        label: 'Create ${v['Name']}',
        done: '${v['Name']} is there',
      ),
    ),
  );
}

class _KeptItem extends StatelessWidget {
  const _KeptItem({
    required this.system,
    required this.env,
    required this.secret,
    required this.row,
    required this.again,
  });

  final String system;
  final Env env;
  final bool secret;
  final J row;
  final Future<void> Function(BuildContext context, {String name, String text}) again;

  @override
  Widget build(BuildContext context) {
    final spec = row.obj('Spec'), name = spec.str('Name');
    var text = '';
    try {
      text = utf8.decode(base64.decode(spec.str('Data')));
    } on FormatException {
      text = '';
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Ic.trash2, size: 20),
            onPressed: () async {
              final ok = await runCall(
                context,
                system: system,
                verb: 'DELETE',
                path: env.docker('/${secret ? 'secrets' : 'configs'}/${row.str('ID')}'),
                label: 'Remove $name',
                confirm:
                    'Docker refuses while a service uses it${secret ? '. A secret can’t be read again first' : ''}',
                confirmLabel: 'Remove',
                destructive: true,
                typeToConfirm: secret ? name : null,
                done: '$name removed',
              );
              if (ok && context.mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: ListView(
        padding: pagePadding,
        children: [
          FactsPanel(
            [('ID', row.str('ID')), ('Created', since(row.str('CreatedAt'))), ('Changed', since(row.str('UpdatedAt')))],
            mono: const {'ID'},
          ),
          if (!secret) ...[
            PageHeader(
              'Content',
              trailing: TextButton(
                onPressed: () => again(context, name: '$name-2', text: text),
                child: const Text('Copy into a new one'),
              ),
            ),
            Panel(child: SelectableText(text, style: mono(context, size: 12.5))),
          ],
          if (spec.strMap('Labels').isNotEmpty) ...[
            const PageHeader('Labels'),
            PairsPanel(spec.strMap('Labels'), hide: false),
          ],
          const SizedBox(height: Space.x4),
          LinkPanel([
            ownershipRow(
              context,
              system: system,
              control: row.obj('Portainer').obj('ResourceControl'),
              resource: row.str('ID'),
              type: secret ? 5 : 7,
              name: name,
            ),
          ]),
        ],
      ),
    );
  }
}
