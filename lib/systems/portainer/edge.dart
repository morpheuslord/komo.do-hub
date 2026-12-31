import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area_screens.dart' show pickChoicesFrom;
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import '../ui/text_editor_screen.dart';
import 'models.dart';
import 'stack_editor.dart' show gitFields, gitValues;
import 'templates.dart' show CustomTemplatesScreen;

/// Stacks and jobs for machines whose agents call in by themselves.
class EdgeScreen extends ConsumerWidget {
  const EdgeScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, '/settings');
    if (value.hasValue && !J.of(value.value).boolean('EnableEdgeComputeFeatures')) {
      return Scaffold(
        appBar: AppBar(title: const Text('Edge compute')),
        body: ListView(
          padding: pagePadding,
          children: [
            Text(
              'Edge compute is off. With it, Portainer keeps stacks and scheduled scripts on many machines behind a '
              'firewall, whose agents call in by themselves.',
              style: context.text.bodyMedium,
            ),
            const SizedBox(height: Space.x4),
            FilledButton(
              onPressed: () => runCall(
                context,
                system: system,
                verb: 'PUT',
                path: '/settings',
                values: const {'EnableEdgeComputeFeatures': true},
                label: 'Turn edge compute on',
                done: 'Edge compute is on',
              ),
              child: const Text('Turn it on'),
            ),
          ],
        ),
      );
    }
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Edge compute'),
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Stacks'),
              Tab(text: 'Jobs'),
              Tab(text: 'Groups'),
              Tab(text: 'Templates'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _List(
              system: system,
              path: '/edge_stacks',
              query: const {'summarizeStatuses': true},
              label: 'New edge stack',
              empty: 'No edge stacks yet',
              onAdd: (context) => unawaited(_newStack(context, ref, system)),
              row: (context, j) => LinkRow(
                Ic.layers,
                j.str('Name'),
                () => openPage<void>(context, _EdgeStack(system: system, first: j)),
                subtitle: dots([
                  _summary[j.obj('StatusSummary').str('Status')] ?? j.obj('StatusSummary').str('Status'),
                  many(j.objs('EdgeGroups').isEmpty ? j.strs('EdgeGroups').length : 0, 'group', 'groups'),
                ]),
                tone: j.obj('StatusSummary').str('Status') == 'Error' ? Tone.danger : null,
              ),
            ),
            _List(
              system: system,
              path: '/edge_jobs',
              label: 'New edge job',
              empty: 'No edge jobs yet',
              onAdd: (context) => _jobForm(context, system, null),
              row: (context, j) => LinkRow(
                Ic.calendarClock,
                j.str('Name'),
                () => openPage<void>(context, _EdgeJob(system: system, first: j)),
                subtitle: dots([j.boolean('Recurring') ? 'Again and again' : 'Once', j.str('CronExpression')]),
              ),
            ),
            _List(
              system: system,
              path: '/edge_groups',
              label: 'New edge group',
              empty: 'No edge groups yet',
              onAdd: (context) => _groupForm(context, system, null),
              row: (context, j) => LinkRow(
                Ic.boxes,
                j.str('Name'),
                () => _groupForm(context, system, j),
                subtitle: dots([
                  many(j.strs('Endpoints').length, 'environment', 'environments'),
                  j.boolean('Dynamic') ? 'picked by tags' : 'picked by hand',
                  if (j.boolean('HasEdgeStack') || j.boolean('HasEdgeJob')) 'in use',
                ]),
              ),
            ),
            CustomTemplatesScreen(system: system, env: null, swarm: false, edge: true),
          ],
        ),
      ),
    );
  }
}

const _summary = {
  'Unavailable': 'No machine in its groups',
  'Deploying': 'Being deployed',
  'Failed': 'Failed',
  'Paused': 'Paused',
  'PartiallyRunning': 'Runs on some',
  'Completed': 'Done',
  'Running': 'Runs everywhere',
};

class _List extends ConsumerWidget {
  const _List({
    required this.system,
    required this.path,
    required this.label,
    required this.empty,
    required this.onAdd,
    required this.row,
    this.query = const {},
  });

  final String system;
  final String path;
  final Map<String, Object?> query;
  final String label;
  final String empty;
  final void Function(BuildContext context) onAdd;
  final LinkRow Function(BuildContext context, J j) row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, path, query);
    return Scaffold(
      floatingActionButton: CreateButton(label: label, onPressed: () => onAdd(context)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path, query),
        builder: (context, data) {
          final all = jList(data);
          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, path, query),
            child: ListView(
              padding: pagePadding,
              children: [
                if (all.isEmpty) NothingHere(empty) else LinkPanel([for (final j in all) row(context, j)]),
              ],
            ),
          );
        },
      ),
    );
  }
}

List<int> _ids(Object? v) => [for (final e in v is List ? v : const <Object?>[]) int.tryParse('$e') ?? 0];

/// Only environments whose agents call in.
Future<List<Choice>> _edgeEnvironments(PickScope s) async => [
  for (final j in jList(
    await s.client.get(
      '/endpoints',
      query: const {
        'types': [4, 7],
        'excludeSnapshots': true,
      },
    ),
  ))
    if (Env(j).isEdge) Choice('${Env(j).id}', label: Env(j).name),
];

// Groups --------------------------------------------------------------------

void _groupForm(BuildContext context, String system, J? group) {
  final id = group?.integer('Id') ?? 0, name = group?.str('Name') ?? '';
  final used = (group?.boolean('HasEdgeStack') ?? false) || (group?.boolean('HasEdgeJob') ?? false);
  openPage<void>(
    context,
    Builder(
      builder: (context) => FieldsFormScreen(
        system: system,
        title: group == null ? 'New edge group' : name,
        submit: group == null ? 'Add' : 'Save',
        typeKey: 'pick',
        fields: const [
          FieldSpec('Name', label: 'Name', optional: false),
          FieldSpec(
            'pick',
            label: 'Its environments',
            kind: FieldKind.choice,
            optional: false,
            options: ['hand', 'all', 'any'],
            optionLabels: {
              'hand': 'Picked by hand',
              'all': 'Those with all these tags',
              'any': 'Those with any of these tags',
            },
          ),
          FieldSpec('Endpoints', label: 'Environments', kind: FieldKind.list, types: ['hand']),
          FieldSpec(
            'TagIDs',
            label: 'Tags',
            kind: FieldKind.list,
            format: 'tag',
            types: ['all', 'any'],
            optional: false,
          ),
        ],
        preset: {
          'Name': name,
          'pick': group == null || !group.boolean('Dynamic')
              ? 'hand'
              : group.boolean('PartialMatch')
              ? 'any'
              : 'all',
          if (group != null) ...{'Endpoints': group.strs('Endpoints'), 'TagIDs': group.strs('TagIds')},
        },
        plan: const FormPlan(pickers: {'Endpoints': _edgeEnvironments}),
        onSubmit: (context, v) => runCall(
          context,
          system: system,
          verb: group == null ? 'POST' : 'PUT',
          path: group == null ? '/edge_groups' : '/edge_groups/$id',
          values: {
            'Name': v['Name'],
            'Dynamic': v['pick'] != 'hand',
            'PartialMatch': v['pick'] == 'any',
            'TagIDs': v['pick'] == 'hand' ? const <int>[] : _ids(v['TagIDs']),
            'Endpoints': v['pick'] == 'hand' ? _ids(v['Endpoints']) : const <int>[],
          },
          label: 'Save the group',
          confirm: used
              ? 'Stacks and jobs that use the group are put on machines that join it, and are taken off the ones '
                    'that leave'
              : null,
          confirmLabel: 'Save',
          done: 'Saved',
        ),
        actions: [
          if (group != null)
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Ic.trash2, size: 20),
              onPressed: used
                  ? () => showMessage(context, 'A stack or job uses this group. Take it out there first')
                  : () async {
                      final ok = await runCall(
                        context,
                        system: system,
                        verb: 'DELETE',
                        path: '/edge_groups/$id',
                        label: 'Remove $name',
                        confirm: 'Its environments stay',
                        confirmLabel: 'Remove',
                        destructive: true,
                        done: '$name is removed',
                      );
                      if (ok && context.mounted) Navigator.of(context).pop();
                    },
            ),
        ],
      ),
    ),
  );
}

// Stacks --------------------------------------------------------------------

/// Asks where the file of a new edge stack comes from.
Future<void> _newStack(BuildContext context, WidgetRef ref, String system) async {
  final how = await pickChoicesFrom(context, 'Where is its file?', const {
    'string': 'Write or load it here',
    'repository': 'In a git repository',
    'template': 'From a template',
  });
  if (how == null || !context.mounted) return;
  if (how != 'template') {
    return openPage<void>(context, EdgeStackForm(system: system, git: how == 'repository'));
  }
  try {
    final client = await ref.read(systemClientProvider(system).future);
    final own = [
      for (final t in jList(await client.get('/custom_templates')))
        if (t.boolean('EdgeTemplate')) t,
    ];
    final ready = [
      for (final t in J.of(await client.get('/templates')).objs('templates'))
        if (t.strs('categories').contains('edge') && t.integer('type') != 1) t,
    ];
    if (!context.mounted) return;
    if (own.isEmpty && ready.isEmpty) return showMessage(context, 'There is no template for edge stacks yet');
    final which = await pickChoicesFrom(context, 'Which template?', {
      for (final t in own) 'own ${t.integer('Id')}': t.str('Title'),
      for (final t in ready) 'app ${t.integer('id')}': '${t.str('title')} (app template)',
    });
    if (which == null || !context.mounted) return;
    final [kind, id] = which.split(' ');
    final t = kind == 'own'
        ? own.firstWhere((t) => '${t.integer('Id')}' == id)
        : ready.firstWhere((t) => '${t.integer('id')}' == id);
    final file = J.of(
      kind == 'own' ? await client.get('/custom_templates/$id/file') : await client.post('/templates/$id/file'),
    );
    if (!context.mounted) return;
    await openPage<void>(
      context,
      EdgeStackForm(
        system: system,
        name: t.str('Title', t.str('title')).toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-'),
        text: file.str('FileContent'),
        kube: t.integer('Type') == 3,
      ),
    );
  } on SystemException catch (e) {
    if (context.mounted) showMessage(context, e.message);
  }
}

/// A new stack for the machines of edge groups.
class EdgeStackForm extends ConsumerWidget {
  const EdgeStackForm({
    super.key,
    required this.system,
    this.git = false,
    this.name = '',
    this.text = '',
    this.kube = false,
  });

  final String system;

  /// Whether its file is in a repository, or written on the next screen.
  final bool git;

  /// To start with.
  final String name;
  final String text;
  final bool kube;

  @override
  Widget build(BuildContext context, WidgetRef ref) => FieldsFormScreen(
    system: system,
    title: git ? 'New edge stack from git' : 'New edge stack',
    submit: git ? 'Deploy' : (text.isEmpty ? 'Write its file' : 'Look at its file'),
    typeKey: git ? 'from' : null,
    preset: {'Name': name, 'type': kube ? '1' : '0', if (git) 'from': 'url'},
    fields: [
      const FieldSpec('Name', label: 'Name', hint: 'web', optional: false),
      const FieldSpec('EdgeGroups', label: 'Edge groups', kind: FieldKind.list, format: 'edge-group', optional: false),
      const FieldSpec(
        'type',
        label: 'Made of',
        kind: FieldKind.choice,
        options: ['0', '1'],
        optionLabels: {'0': 'Docker containers', '1': 'Kubernetes manifests'},
        fallback: '0',
      ),
      if (git) ...[
        ...gitFields(sources: watchAccess(ref, system).can('GET', '/gitops/sources')),
        const FieldSpec('RepositoryReferenceName', label: 'Branch or tag', hint: 'refs/heads/main'),
        const FieldSpec('file', label: 'File', hint: 'docker-compose.yml', optional: false),
      ],
      const FieldSpec(
        'namespaces',
        label: 'Use the namespaces its file names',
        kind: FieldKind.boolean,
        help: 'Only for Kubernetes',
      ),
      const FieldSpec('Registries', label: 'Registries with a login', kind: FieldKind.list, format: 'registry'),
    ],
    onSubmit: (context, v) async {
      Future<bool> deploy(BuildContext context, Map<String, Object?> file) => runCall(
        context,
        system: system,
        verb: 'POST',
        path: '/edge_stacks/create/${git ? 'repository' : 'string'}',
        values: {
          'Name': v['Name'],
          ...file,
          'EdgeGroups': _ids(v['EdgeGroups']),
          'DeploymentType': v['type'] == '1' ? 1 : 0,
          'Registries': _ids(v['Registries']),
          if (v['type'] == '1') 'UseManifestNamespaces': v['namespaces'] == true,
        },
        label: 'Deploy ${v['Name']}',
        done: 'Machines get ${v['Name']} when they call in next',
      );
      if (git) return deploy(context, {...gitValues(v), 'FilePathInRepository': v['file']});
      final ok = await openPage<bool>(
        context,
        TextEditorScreen(
          system: system,
          title: '${v['Name']}',
          action: 'Deploy',
          text: text,
          hint: v['type'] == '1' ? 'apiVersion: apps/v1\nkind: Deployment' : 'services:\n  web:\n    image: nginx',
          onSave: (context, text) => deploy(context, {'StackFileContent': text}),
        ),
      );
      return ok ?? false;
    },
  );
}

/// How far one machine is with a stack.
(String, Tone) _step(int type) => switch (type) {
  0 => ('Waiting for it to call in', Tone.idle),
  1 => ('Got it', Tone.busy),
  2 => ('Failed', Tone.danger),
  3 => ('Took it on', Tone.busy),
  4 => ('Removed', Tone.idle),
  5 => ('Updated', Tone.success),
  6 => ('Images are there', Tone.busy),
  7 => ('Runs', Tone.success),
  8 => ('Being deployed', Tone.busy),
  9 => ('Being removed', Tone.busy),
  13 => ('Done', Tone.success),
  _ => ('Step $type', Tone.idle),
};

class _EdgeStack extends ConsumerWidget {
  const _EdgeStack({required this.system, required this.first});

  final String system;
  final J first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = first.integer('Id'), path = '/edge_stacks/$id', name = first.str('Name');
    final value = watchGet(ref, system, path);
    final s = value.hasValue ? J.of(value.value) : first;
    const all = {'excludeSnapshots': true};
    final names = {
      for (final e in jList(watchGet(ref, system, '/endpoints', all).value)) '${e.integer('Id')}': e.str('Name'),
    };
    final groups = {
      for (final g in jList(watchGet(ref, system, '/edge_groups').value)) '${g.integer('Id')}': g.str('Name'),
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [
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
                confirm: 'Every machine that has it removes its containers when it calls in next',
                confirmLabel: 'Remove',
                destructive: true,
                typeToConfirm: name,
                done: '$name is removed',
              );
              if (ok && context.mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, _) {
          final states = s.obj('Status').raw;
          return ListView(
            padding: pagePadding,
            children: [
              FactsPanel([
                ('Groups', s.strs('EdgeGroups').map((g) => groups[g] ?? g).join(', ')),
                ('Made of', s.integer('DeploymentType') == 1 ? 'Kubernetes manifests' : 'Docker containers'),
                ('Version', '${s.integer('Version')}'),
                ('Made', dots([when(s, 'CreationDate'), s.str('CreatedBy')])),
              ]),
              const SizedBox(height: Space.x4),
              LinkPanel([
                LinkRow(
                  Ic.fileCode,
                  'Edit its file',
                  () => openPage<void>(
                    context,
                    TextEditorScreen(
                      system: system,
                      title: name,
                      action: 'Update',
                      load: (client) async => J.of(await client.get('$path/file')).str('StackFileContent'),
                      onSave: (context, text) => _update(context, s, text, _ids(s.raw['EdgeGroups'])),
                    ),
                  ),
                ),
                LinkRow(
                  Ic.boxes,
                  'Change its groups',
                  () => openPage<void>(
                    context,
                    FieldsFormScreen(
                      system: system,
                      title: 'Groups of $name',
                      submit: 'Save',
                      fields: const [
                        FieldSpec(
                          'EdgeGroups',
                          label: 'Edge groups',
                          kind: FieldKind.list,
                          format: 'edge-group',
                          optional: false,
                        ),
                      ],
                      preset: {'EdgeGroups': s.strs('EdgeGroups')},
                      onSubmit: (context, v) async {
                        // Portainer wants the file again with every change.
                        final client = await ref.read(systemClientProvider(system).future);
                        final text = J.of(await client.get('$path/file')).str('StackFileContent');
                        if (!context.mounted) return false;
                        return _update(context, s, text, _ids(v['EdgeGroups']));
                      },
                    ),
                  ),
                ),
              ]),
              PageHeader('Machines (${states.length})'),
              if (states.isEmpty)
                const NothingHere('No machine in its groups')
              else
                Panel(
                  child: Column(
                    children: [
                      for (final e in states.entries)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: Space.x2),
                          child: _machine(context, names[e.key] ?? 'Environment ${e.key}', J.of(e.value)),
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _machine(BuildContext context, String name, J state) {
    final steps = state.objs('Status');
    final last = steps.isEmpty ? const J({}) : steps.last;
    final (words, tone) = _step(last.integer('Type'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(name, style: context.text.bodyMedium)),
            StatusLabel('', text: words, tone: tone, dense: true),
          ],
        ),
        if (last.str('Error').isNotEmpty) Text(last.str('Error'), style: context.text.bodySmall),
      ],
    );
  }

  Future<bool> _update(BuildContext context, J s, String text, List<int> groups) => runCall(
    context,
    system: system,
    verb: 'PUT',
    path: '/edge_stacks/${s.integer('Id')}',
    values: {
      'StackFileContent': text,
      'EdgeGroups': groups,
      'DeploymentType': s.integer('DeploymentType'),
      // Without it Portainer doesn't keep the new file.
      'UpdateVersion': true,
    },
    label: 'Update ${s.str('Name')}',
    confirm:
        'Machines take the change when they call in next. Containers that changed are made again, and machines '
        'that leave the groups remove theirs',
    confirmLabel: 'Update',
    done: '${s.str('Name')} is updated',
  );
}

// Jobs ----------------------------------------------------------------------

void _jobForm(BuildContext context, String system, J? job) {
  final name = job?.str('Name') ?? '';
  openPage<void>(
    context,
    FieldsFormScreen(
      system: system,
      title: job == null ? 'New edge job' : 'Edit $name',
      submit: job == null ? 'Write the script' : 'Save',
      typeKey: 'way',
      fields: [
        FieldSpec('Name', label: 'Name', hint: 'nightly-clean', optional: false, readOnly: job != null),
        const FieldSpec(
          'way',
          label: 'When',
          kind: FieldKind.choice,
          optional: false,
          options: ['0 * * * *', '0 */2 * * *', '0 0 * * *', 'cron', 'once'],
          optionLabels: {
            '0 * * * *': 'Every hour',
            '0 */2 * * *': 'Every 2 hours',
            '0 0 * * *': 'Every night',
            'cron': 'Other times',
            'once': 'Once',
          },
        ),
        const FieldSpec('cron', label: 'Cron line', hint: '30 4 * * 1', types: ['cron'], optional: false),
        const FieldSpec(
          'at',
          label: 'Day and time, by the machine’s clock',
          hint: '2027-01-31 04:30',
          types: ['once'],
          optional: false,
          help: 'Remove the job afterwards: it has no year, so it would run again a year later',
        ),
        const FieldSpec('EdgeGroups', label: 'Edge groups', kind: FieldKind.list, format: 'edge-group'),
        const FieldSpec('Endpoints', label: 'Single environments', kind: FieldKind.list),
      ],
      preset: job == null
          ? const {'way': '0 0 * * *'}
          : {
              'Name': name,
              'way': 'cron',
              'cron': job.str('CronExpression'),
              'EdgeGroups': job.strs('EdgeGroups'),
              'Endpoints': job.obj('Endpoints').raw.keys.toList(),
            },
      plan: const FormPlan(
        note: 'The script runs as root on the machine itself, not in a container',
        pickers: {'Endpoints': _edgeEnvironments},
      ),
      onSubmit: (context, v) async {
        final way = '${v['way']}';
        var cron = way == 'cron' ? '${v['cron'] ?? ''}'.trim() : way;
        if (way == 'once') {
          final at = DateTime.tryParse('${v['at'] ?? ''}'.trim());
          if (at == null) {
            showMessage(context, 'Write the day and time like 2027-01-31 04:30');
            return false;
          }
          cron = '${at.minute} ${at.hour} ${at.day} ${at.month} *';
        }
        if (_ids(v['EdgeGroups']).isEmpty && _ids(v['Endpoints']).isEmpty) {
          showMessage(context, 'Pick a group or an environment');
          return false;
        }
        Future<bool> send(BuildContext context, String? text) => runCall(
          context,
          system: system,
          verb: job == null ? 'POST' : 'PUT',
          path: job == null ? '/edge_jobs/create/string' : '/edge_jobs/${job.integer('Id')}',
          values: {
            if (job == null) 'Name': '${v['Name']}'.trim(),
            'CronExpression': cron,
            'Recurring': way != 'once',
            'EdgeGroups': _ids(v['EdgeGroups']),
            'Endpoints': _ids(v['Endpoints']),
            'FileContent': ?text,
          },
          label: 'Save ${v['Name']}',
          confirm: job == null ? 'It runs as root on every machine that you picked' : null,
          confirmLabel: 'Schedule',
          done: 'Machines get the job when they call in next',
        );
        if (job != null) return send(context, null);
        return await openPage<bool>(
              context,
              TextEditorScreen(
                system: system,
                title: '${v['Name']}',
                action: 'Schedule',
                hint: '#!/bin/sh\ndocker image prune -f',
                onSave: send,
              ),
            ) ??
            false;
      },
    ),
  );
}

class _EdgeJob extends ConsumerWidget {
  const _EdgeJob({required this.system, required this.first});

  final String system;
  final J first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = first.integer('Id'), path = '/edge_jobs/$id', name = first.str('Name');
    final value = watchGet(ref, system, path);
    final s = value.hasValue ? J.of(value.value) : first;
    final tasks = jList(watchGet(ref, system, '$path/tasks').value);
    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [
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
                confirm: 'Its script and the logs of its runs are deleted',
                confirmLabel: 'Remove',
                destructive: true,
                done: '$name is removed',
              );
              if (ok && context.mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, _) => RefreshIndicator(
          onRefresh: () => refreshGet(ref, system, '$path/tasks'),
          child: ListView(
            padding: pagePadding,
            children: [
              FactsPanel(
                [
                  ('Runs', s.boolean('Recurring') ? 'Again and again' : 'Once'),
                  ('Cron line', s.str('CronExpression')),
                  ('Made', when(s, 'Created')),
                ],
                mono: const {'Cron line'},
              ),
              const SizedBox(height: Space.x4),
              LinkPanel([
                LinkRow(Ic.calendarClock, 'Change when and where', () => _jobForm(context, system, s)),
                LinkRow(
                  Ic.fileCode,
                  'Edit its script',
                  () => openPage<void>(
                    context,
                    TextEditorScreen(
                      system: system,
                      title: name,
                      action: 'Save',
                      load: (client) async => J.of(await client.get('$path/file')).str('FileContent'),
                      onSave: (context, text) => runCall(
                        context,
                        system: system,
                        verb: 'PUT',
                        path: path,
                        values: {'FileContent': text},
                        label: 'Save the script of $name',
                        confirm: 'It runs as root on every machine of this job',
                        confirmLabel: 'Save',
                        done: 'Machines get the new script when they call in next',
                      ),
                    ),
                  ),
                ),
              ]),
              PageHeader('Machines (${tasks.length})'),
              if (tasks.isEmpty) const NothingHere('No machine in its groups'),
              if (tasks.isNotEmpty)
                LinkPanel([
                  for (final t in tasks)
                    LinkRow(
                      Ic.server,
                      t.str('EndpointName', 'Environment ${t.integer('EndpointId')}'),
                      () => _log(context, '$path/tasks/${t.integer('EndpointId')}/logs', t),
                      subtitle: switch (t.integer('LogsStatus')) {
                        2 => 'Asked for the log: it comes when the machine calls in',
                        3 => 'The log is here',
                        _ => 'Tap to ask for the log',
                      },
                    ),
                ]),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _log(BuildContext context, String path, J t) async {
    if (t.integer('LogsStatus') == 3) {
      await openPage<void>(context, _JobLog(system: system, path: path, name: t.str('EndpointName')));
    } else if (t.integer('LogsStatus') != 2) {
      await runCall(
        context,
        system: system,
        verb: 'POST',
        path: path,
        label: 'Ask for the log',
        done: 'It comes when the machine calls in. Pull down to look',
      );
    }
  }
}

class _JobLog extends ConsumerWidget {
  const _JobLog({required this.system, required this.path, required this.name});

  final String system;
  final String path;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, path);
    return Scaffold(
      appBar: AppBar(
        title: Text('Log of $name'),
        actions: [
          IconButton(
            tooltip: 'Clear',
            icon: const Icon(Ic.eraser, size: 20),
            onPressed: () async {
              final ok = await runCall(
                context,
                system: system,
                verb: 'DELETE',
                path: path,
                label: 'Clear the log',
                confirm: 'The lines of $name are deleted in Portainer',
                confirmLabel: 'Clear',
                destructive: true,
                done: 'Cleared',
              );
              if (ok && context.mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final text = J.of(data).str('FileContent');
          return ListView(
            padding: pagePadding,
            children: [
              if (text.trim().isEmpty)
                const NothingHere('It said nothing')
              else
                SelectableText(text, style: monoStyle(context, size: 12)),
            ],
          );
        },
      ),
    );
  }
}
