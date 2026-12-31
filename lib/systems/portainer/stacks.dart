import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../core/util/redact.dart';
import '../../ui/drawings/containers.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/looks.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area_screens.dart' show pickChoicesFrom;
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import 'access.dart';
import 'containers.dart';
import 'docker_screen.dart' show allContainers;
import 'models.dart';
import 'portainer_api.dart';
import 'portainer_home.dart' show environmentsQuery;
import 'stack_editor.dart';
import 'swarm.dart' show ServiceTile;
import 'templates.dart' show TemplateEditorScreen;

/// Everything stacks of an environment are read from.
AsyncValue<List<AppStack>> watchStacks(WidgetRef ref, String system, Env env, {required bool swarm}) {
  final known = watchGet(ref, system, '/stacks');
  final boxes = watchGet(ref, system, env.docker('/containers/json'), allContainers);
  final services = swarm ? watchGet(ref, system, env.docker('/services'), withStatus) : const AsyncData<dynamic>(null);
  if (!known.hasValue) {
    return known.hasError ? AsyncError(known.error!, known.stackTrace ?? StackTrace.empty) : const AsyncLoading();
  }
  return AsyncData(
    stacksOf(env.id, jList(known.value), jList(boxes.value).map(Box.new).toList(), jList(services.value)),
  );
}

Future<void> refreshStacks(WidgetRef ref, String system, Env env, {required bool swarm}) => Future.wait([
  refreshGet(ref, system, '/stacks'),
  refreshGet(ref, system, env.docker('/containers/json'), allContainers),
  if (swarm) refreshGet(ref, system, env.docker('/services'), withStatus),
]);

Future<void> openStack(BuildContext context, String system, Env env, String name, {bool swarm = false}) =>
    openPage<void>(context, StackScreen(system: system, env: env, name: name, swarm: swarm));

/// The stacks of an environment, with the ones made elsewhere.
class StacksView extends ConsumerStatefulWidget {
  const StacksView({super.key, required this.system, required this.env, required this.swarm});

  final String system;
  final Env env;
  final bool swarm;

  @override
  ConsumerState<StacksView> createState() => _StacksViewState();
}

class _StacksViewState extends ConsumerState<StacksView> {
  String _filter = '';
  String? _only;

  @override
  Widget build(BuildContext context) {
    final system = widget.system, env = widget.env, swarm = widget.swarm;
    final value = watchStacks(ref, system, env, swarm: swarm);
    final access = watchAccess(ref, system);
    final mayAdd =
        access.schema != null &&
        (access.may('admin') || env.j.obj('SecuritySettings').boolean('allowStackManagementForRegularUsers', true));
    return Scaffold(
      floatingActionButton: mayAdd
          ? CreateButton(
              label: 'New stack',
              onPressed: () => newStack(context, system, env, swarm: swarm),
            )
          : null,
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshStacks(ref, system, env, swarm: swarm),
        builder: (context, all) {
          final words = _filter.toLowerCase().split(' ').where((w) => w.isNotEmpty);
          final kinds = {
            'Active': all.where((s) => s.managed && s.state.$2 != Tone.idle).toSet(),
            'Stopped': all.where((s) => s.managed && s.state.$2 == Tone.idle).toSet(),
            'Made elsewhere': all.where((s) => !s.managed).toSet(),
          }..removeWhere((_, of) => of.isEmpty);
          final shown = all
              .where((s) => words.every(s.name.toLowerCase().contains) && (kinds[_only]?.contains(s) ?? true))
              .toList();
          return RefreshIndicator(
            onRefresh: () => refreshStacks(ref, system, env, swarm: swarm),
            child: ListView(
              padding: pagePadding,
              children: [
                if (all.length > 6)
                  ListFilterField(hint: 'Find a stack', onChanged: (v) => setState(() => _filter = v)),
                if (kinds.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: Wrap(
                      spacing: Space.x2,
                      children: [
                        for (final e in kinds.entries)
                          FilterChip(
                            showCheckmark: false,
                            label: Text('${e.key} ${e.value.length}'),
                            selected: _only == e.key,
                            onSelected: (on) => setState(() => _only = on ? e.key : null),
                          ),
                      ],
                    ),
                  ),
                if (all.isEmpty)
                  const EmptyState(
                    icon: Ic.layers,
                    title: 'No stacks',
                    message: 'A stack is an app described by a Compose file',
                  ),
                if (all.isNotEmpty && shown.isEmpty) const NoMatches(),
                for (final s in shown)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: _StackTile(system: system, env: env, stack: s, swarm: swarm),
                  ),
                if (access.may('admin'))
                  _Orphans(
                    system: system,
                    env: env,
                    swarm: swarm,
                    running: {
                      for (final s in all)
                        if (!s.managed) s.name,
                    },
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Stacks whose environment was removed from Portainer. They can be given to
/// the one on screen.
class _Orphans extends ConsumerWidget {
  const _Orphans({required this.system, required this.env, required this.swarm, required this.running});

  final String system;
  final Env env;
  final bool swarm;

  /// The names whose containers or services are still there.
  final Set<String> running;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final known = watchGet(ref, system, '/endpoints', const {'excludeSnapshots': true}).value;
    final query = {
      'filters': jsonEncode({'EndpointID': env.id, 'IncludeOrphanedStacks': true}),
    };
    final all = jList(watchGet(ref, system, '/stacks', query).value);
    if (known == null || all.isEmpty) return const SizedBox.shrink();
    final there = {for (final e in jList(known)) e.integer('Id')};
    final left = [
      for (final s in all)
        if (!there.contains(s.integer('EndpointId')) && (s.integer('Type') == 2 || (swarm && s.integer('Type') == 1)))
          s,
    ];
    if (left.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeader('Of a removed environment'),
        LinkPanel([
          for (final s in left)
            LinkRow(Ic.layers, s.str('Name'), () => _adopt(context, ref, s), subtitle: 'Tap to take it over here'),
        ]),
      ],
    );
  }

  Future<void> _adopt(BuildContext context, WidgetRef ref, J s) async {
    final cluster = s.integer('Type') == 1 ? await swarmId(ref, system, env) : '';
    if (!context.mounted) return;
    final on = running.contains(s.str('Name'));
    await runCall(
      context,
      system: system,
      verb: 'PUT',
      path: '/stacks/${s.integer('Id')}/associate',
      values: {'endpointId': env.id, 'orphanedRunning': on, if (cluster.isNotEmpty) 'swarmId': cluster},
      label: 'Take over ${s.str('Name')}',
      confirm: 'It belongs to ${env.name} from now on${on ? '' : ', shown as stopped until you start it'}',
      confirmLabel: 'Take it over',
      done: '${s.str('Name')} belongs to ${env.name}',
    );
  }
}

class _StackTile extends StatelessWidget {
  const _StackTile({required this.system, required this.env, required this.stack, required this.swarm});

  final String system;
  final Env env;
  final AppStack stack;
  final bool swarm;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, s = stack;
    final (words, tone) = s.state;
    return Panel(
      onTap: () => openStack(context, system, env, s.name, swarm: swarm),
      child: Row(
        children: [
          RowGlyph.container(
            tone == Tone.danger
                ? Look.unhealthy
                : tone == Tone.success
                ? Look.running
                : tone == Tone.busy
                ? Look.busy
                : Look.stopped,
          ),
          const SizedBox(width: Space.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
                ),
                Text(
                  dots([
                    if (s.services.isNotEmpty) many(s.services.length, 'service'),
                    if (s.boxes.isNotEmpty) many(s.boxes.length, 'container'),
                    if (!s.managed) 'made outside Portainer',
                    if (s.isGit) 'from git',
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall!.copyWith(color: p.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.x2),
          StatusLabel('', text: words, tone: tone, dense: true),
        ],
      ),
    );
  }
}

/// Asks where the file of a new stack comes from.
Future<void> newStack(BuildContext context, String system, Env env, {required bool swarm}) async {
  final how = await pickChoicesFrom(context, 'Where is its file?', const {
    'string': 'Write or load it here',
    'repository': 'In a git repository',
  });
  if (how == null || !context.mounted) return;
  await openPage<void>(
    context,
    how == 'string'
        ? StackEditorScreen(system: system, env: env, swarm: swarm)
        : GitStackScreen(system: system, env: env, swarm: swarm),
  );
}

/// One stack: its state, its file and every step on it.
class StackScreen extends ConsumerWidget {
  const StackScreen({super.key, required this.system, required this.env, required this.name, required this.swarm});

  final String system;
  final Env env;
  final String name;
  final bool swarm;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchStacks(ref, system, env, swarm: swarm);
    final stack = value.value?.where((s) => s.name == name).firstOrNull;
    final access = watchAccess(ref, system);
    final hides = stack?.boxes.any((b) => b.isPortainer) ?? false;
    Future<void> refresh() => refreshStacks(ref, system, env, swarm: swarm);
    return Scaffold(
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          if (stack != null && !hides)
            PopupMenuButton<VoidCallback>(
              icon: const Icon(Ic.ellipsisVertical, size: 20),
              tooltip: 'More steps',
              onSelected: (f) => f(),
              itemBuilder: (_) => [
                if (stack.managed) ...[
                  PopupMenuItem(value: () => _migrate(context, stack), child: const Text('Move or rename')),
                  PopupMenuItem(value: () => _duplicate(context, ref, stack), child: const Text('Duplicate')),
                ],
                if (stack.managed || stack.isSwarm)
                  PopupMenuItem(value: () => _delete(context, stack), child: const Text('Remove')),
                if (!stack.managed && !stack.isSwarm)
                  PopupMenuItem(
                    value: () async {
                      final ok = await runBoxStep(context, system, env, BoxStep.remove, stack.boxes);
                      if (ok && context.mounted) Navigator.of(context).pop();
                    },
                    child: const Text('Remove its containers'),
                  ),
              ],
            ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: refresh,
        builder: (context, _) {
          if (stack == null) {
            return const EmptyState(icon: Ic.layers, title: 'Not there any more', message: 'The stack was removed');
          }
          final s = stack;
          final (words, tone) = s.state;
          final git = s.j?.obj('GitConfig') ?? const J({});
          final auto = s.j?.obj('AutoUpdate') ?? const J({});
          return RefreshIndicator(
            onRefresh: refresh,
            child: ListView(
              padding: pagePadding,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: StatusLabel('', text: words, tone: tone),
                ),
                if (s.units.isNotEmpty)
                  Center(child: DrawingView(StackDrawing(s.name, s.units), maxHeight: 240, maxWidth: 340)),
                if (s.status == 4)
                  InlineNotice(
                    stackError(s.j!),
                    tone: NoticeTone.danger,
                    margin: const EdgeInsets.only(bottom: Space.x3),
                  ),
                if (hides)
                  const InlineNotice(
                    'Portainer itself is part of this stack. Changing it from here would cut the app off',
                    margin: EdgeInsets.only(bottom: Space.x3),
                  )
                else if (!s.managed)
                  InlineNotice(
                    'Made outside Portainer, so its file isn’t known here. Its '
                    '${s.isSwarm ? 'services' : 'containers'} can be managed below',
                    tone: NoticeTone.info,
                    margin: const EdgeInsets.only(bottom: Space.x3),
                  ),
                if (!hides)
                  Wrap(
                    spacing: Space.x2,
                    runSpacing: Space.x2,
                    children: [
                      if (s.managed && s.status != 3) ...[
                        if (s.status == 2)
                          FilledButton.icon(
                            onPressed: () => _run(context, s, 'start', 'Start', '${s.name} started'),
                            icon: const Icon(Ic.play, size: 16),
                            label: const Text('Start'),
                          )
                        else
                          OutlinedButton.icon(
                            onPressed: () => _run(
                              context,
                              s,
                              'stop',
                              'Stop',
                              '${s.name} stopped',
                              confirm:
                                  'Portainer removes its ${s.isSwarm ? 'services' : 'containers'} and networks to stop '
                                  'it, and makes them again at the next start. Volumes stay, but what was only written '
                                  'inside a container is lost',
                            ),
                            icon: const Icon(Ic.square, size: 16),
                            label: const Text('Stop'),
                          ),
                        OutlinedButton.icon(
                          onPressed: () => openPage<void>(
                            context,
                            StackEditorScreen(system: system, env: env, swarm: s.isSwarm, stack: s),
                          ),
                          icon: const Icon(Ic.pencil, size: 16),
                          label: Text(s.isGit ? 'See the file' : 'Edit'),
                        ),
                        if (s.isGit)
                          OutlinedButton.icon(
                            onPressed: () =>
                                openPage<void>(context, GitRedeployScreen(system: system, env: env, stack: s)),
                            icon: const Icon(Ic.gitPullRequestArrow, size: 16),
                            label: const Text('Pull and redeploy'),
                          ),
                      ],
                      if (!s.managed && s.boxes.isNotEmpty)
                        for (final step in [BoxStep.start, BoxStep.restart, BoxStep.stop])
                          if (s.boxes.any(step.fits))
                            OutlinedButton.icon(
                              onPressed: () =>
                                  runBoxStep(context, system, env, step, s.boxes.where(step.fits).toList()),
                              icon: Icon(step.icon, size: 16),
                              label: Text('${step.label} all'),
                            ),
                    ],
                  ),
                if (s.services.isNotEmpty) ...[
                  const PageHeader('Services'),
                  for (final j in s.services)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x2),
                      child: ServiceTile(system: system, env: env, service: j),
                    ),
                ],
                if (s.boxes.isNotEmpty) ...[
                  const PageHeader('Containers'),
                  for (final b in s.boxes)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x2),
                      child: BoxTile(system: system, env: env, box: b, showStack: false),
                    ),
                ],
                if (s.isGit) ...[
                  const PageHeader('Git'),
                  FactsPanel(
                    [
                      ('Repository', redactText(git.str('URL'))),
                      ('Branch', git.str('ReferenceName')),
                      ('File', git.str('ConfigFilePath')),
                      ('Commit', shortId(git.str('ConfigHash'))),
                    ],
                    mono: const {'Repository', 'Commit'},
                  ),
                  const SizedBox(height: Space.x2),
                  LinkPanel([
                    LinkRow(
                      Ic.settings2,
                      'Git settings',
                      () => openPage<void>(context, GitSettingsScreen(system: system, env: env, stack: s)),
                      subtitle: 'Branch, file, variables and webhook',
                    ),
                    if (auto.str('Webhook').isNotEmpty)
                      LinkRow(
                        Ic.webhook,
                        'Copy the webhook',
                        () => _copyHook(context, ref, '/stacks/webhooks/${auto.str('Webhook')}'),
                        subtitle: 'Whoever calls this address redeploys the stack',
                      ),
                  ]),
                ],
                if (s.managed) ...[
                  const PageHeader('Details'),
                  FactsPanel([
                    ('Kind', s.isSwarm ? 'Swarm' : 'Compose'),
                    ('Created', dots([when(s.j!, 'CreationDate'), s.j!.str('CreatedBy')])),
                    ('Changed', dots([when(s.j!, 'UpdateDate'), s.j!.str('UpdatedBy')])),
                  ]),
                  const SizedBox(height: Space.x2),
                  LinkPanel([
                    ownershipRow(
                      context,
                      system: system,
                      control: s.j!.obj('ResourceControl'),
                      resource: '${env.id}_${s.name}',
                      type: 6,
                      name: s.name,
                    ),
                    if (access.can('POST', '/custom_templates/create/string') && !s.isGit)
                      LinkRow(
                        Ic.fileCode,
                        'Save as a template',
                        () => _template(context, ref, s),
                        subtitle: 'To deploy it again later',
                      ),
                  ]),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Future<bool> _run(BuildContext context, AppStack s, String verb, String label, String done, {String? confirm}) =>
      runCall(
        context,
        system: system,
        verb: 'POST',
        path: '/stacks/${s.id}/$verb',
        values: {'endpointId': env.id},
        label: '$label ${s.name}',
        confirm: confirm,
        confirmLabel: label,
        done: done,
      );

  Future<void> _delete(BuildContext context, AppStack s) async {
    final ok = await runCall(
      context,
      system: system,
      verb: 'DELETE',
      path: '/stacks/${s.managed ? s.id : Uri.encodeComponent(s.name)}',
      values: {'endpointId': env.id, 'external': !s.managed},
      label: 'Remove ${s.name}',
      confirm:
          'Its ${s.isSwarm ? 'services' : 'containers'}, networks, file and variables are deleted. Volumes stay. '
          'Save its file first if you may need it again',
      confirmLabel: 'Remove',
      destructive: true,
      typeToConfirm: s.name,
      done: '${s.name} removed',
    );
    if (ok && context.mounted) Navigator.of(context).pop();
  }

  Future<void> _migrate(BuildContext context, AppStack s) async {
    final ok = await openPage<bool>(
      context,
      FieldsFormScreen(
        system: system,
        title: 'Move ${s.name}',
        submit: 'Move',
        fields: [
          const FieldSpec('EndpointID', label: 'To which environment', format: 'environment', optional: false),
          const FieldSpec('Name', label: 'New name', help: 'The same when empty'),
          if (s.isSwarm) const FieldSpec('SwarmID', label: 'Swarm ID', help: 'Of the swarm it moves to'),
        ],
        preset: {'EndpointID': '${env.id}'},
        plan: const FormPlan(
          note: 'It is deployed there first and then removed here. The data in its volumes is not moved',
        ),
        onSubmit: (context, v) => runCall(
          context,
          system: system,
          verb: 'POST',
          path: '/stacks/${s.id}/migrate',
          values: {
            '@?endpointId': env.id,
            'EndpointID': int.tryParse('${v['EndpointID']}') ?? env.id,
            if ('${v['Name'] ?? ''}'.isNotEmpty) 'Name': v['Name'],
            if (s.isSwarm) 'SwarmID': v['SwarmID'] ?? s.j!.str('SwarmId'),
          },
          label: 'Move ${s.name}',
          confirm: 'The data in its volumes stays on ${env.name}. The app starts with empty ones where it goes',
          confirmLabel: 'Move',
          destructive: true,
          done: '${s.name} moved',
        ),
      ),
    );
    if ((ok ?? false) && context.mounted) Navigator.of(context).pop();
  }

  Future<String?> _file(BuildContext context, WidgetRef ref, AppStack s) async {
    try {
      final client = await ref.read(systemClientProvider(system).future);
      return J.of(await client.get('/stacks/${s.id}/file')).str('StackFileContent');
    } on SystemException catch (e) {
      if (context.mounted) showMessage(context, e.message);
      return null;
    }
  }

  Future<void> _duplicate(BuildContext context, WidgetRef ref, AppStack s) async {
    final file = await _file(context, ref, s);
    if (file == null || !context.mounted) return;
    var to = env;
    final List<Env> all;
    try {
      final client = await ref.read(systemClientProvider(system).future);
      all = [
        for (final j in jList(await client.get('/endpoints', query: environmentsQuery)))
          if (Env(j).isDocker && (Env(j).isSwarm || !s.isSwarm)) Env(j),
      ];
    } on SystemException catch (e) {
      if (context.mounted) showMessage(context, e.message);
      return;
    }
    if (!context.mounted) return;
    if (all.length > 1) {
      final id = await pickChoicesFrom(context, 'Where to?', {
        '${env.id}': '${env.name} (here)',
        for (final e in all)
          if (e.id != env.id) '${e.id}': e.name,
      });
      if (id == null || !context.mounted) return;
      to = all.where((e) => '${e.id}' == id).firstOrNull ?? env;
    }
    await openPage<void>(
      context,
      StackEditorScreen(
        system: system,
        env: to,
        swarm: s.isSwarm,
        name: to.id == env.id ? '${s.name}-copy' : s.name,
        content: file,
        variables: stackVariables(s.j!),
      ),
    );
  }

  Future<void> _template(BuildContext context, WidgetRef ref, AppStack s) async {
    final file = await _file(context, ref, s);
    if (file == null || !context.mounted) return;
    await openPage<void>(context, TemplateEditorScreen(system: system, title: s.name, content: file, swarm: s.isSwarm));
  }

  Future<void> _copyHook(BuildContext context, WidgetRef ref, String path) async {
    final address = ref.read(systemProfileProvider(system))?.address;
    if (address == null) return;
    await copyToClipboard(
      context,
      '$address/api$path',
      what: 'Webhook',
      secret: true,
      clearAfter: const Duration(minutes: 1),
    );
  }
}

/// The variables of a stack as the lines of a .env file.
String stackVariables(J stack) => stack.objs('Env').map((e) => '${e.str('name')}=${e.str('value')}').join('\n');
