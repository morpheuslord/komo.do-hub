import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../core/util/redact.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/code_editor.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/file_loader.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area_screens.dart' show pickChoicesFrom;
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import '../ui/work_screen.dart';
import 'access.dart';
import 'container_form.dart';
import 'container_screen.dart' show restartLabels;
import 'edge.dart' show EdgeStackForm;
import 'kube/deploy.dart' show deployScreen;
import 'models.dart';
import 'stack_editor.dart';

/// A template's own words can hold HTML. Only its text is shown.
String plainText(String html) => html
    .replaceAll(RegExp(r'<br\s*/?>|</p>', caseSensitive: false), '\n')
    .replaceAll(RegExp('<[^>]+>'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&amp;', '&')
    .trim();

/// Ready made apps from the list Portainer is set to.
class TemplatesScreen extends ConsumerStatefulWidget {
  const TemplatesScreen({super.key, required this.system, required this.env, required this.swarm});

  final String system;
  final Env env;
  final bool swarm;

  @override
  ConsumerState<TemplatesScreen> createState() => _TemplatesScreenState();
}

class _TemplatesScreenState extends ConsumerState<TemplatesScreen> {
  String _filter = '';
  String? _category;

  @override
  Widget build(BuildContext context) {
    final value = watchGet(ref, widget.system, '/templates');
    return Scaffold(
      appBar: AppBar(title: const Text('App templates')),
      body: SystemBody(
        system: widget.system,
        value: value,
        onRetry: () => refreshGet(ref, widget.system, '/templates'),
        builder: (context, data) {
          // 1 is one container, 2 a swarm stack, 3 a Compose stack.
          final all = [
            for (final t in J.of(data).objs('templates'))
              if (t.integer('type') != 2 || widget.swarm) t,
          ]..sort((a, b) => a.str('title').toLowerCase().compareTo(b.str('title').toLowerCase()));
          final categories = {for (final t in all) ...t.strs('categories')}.toList()..sort();
          final words = _filter.toLowerCase().split(' ').where((w) => w.isNotEmpty);
          final shown = [
            for (final t in all)
              if ((_category == null || t.strs('categories').contains(_category)) &&
                  words.every('${t.str('title')} ${t.str('description')} ${t.str('image')}'.toLowerCase().contains))
                t,
          ];
          return ListView(
            padding: pagePadding,
            children: [
              if (all.isEmpty)
                const NothingHere('No templates', message: 'Portainer’s settings say where the list comes from')
              else
                ListFilterField(hint: 'Find an app', onChanged: (v) => setState(() => _filter = v)),
              if (categories.length > 1)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final c in categories)
                        Padding(
                          padding: const EdgeInsets.only(right: Space.x2),
                          child: FilterChip(
                            showCheckmark: false,
                            label: Text(c),
                            selected: _category == c,
                            onSelected: (on) => setState(() => _category = on ? c : null),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: Space.x2),
              if (all.isNotEmpty && shown.isEmpty) const NoMatches(),
              if (shown.isNotEmpty)
                LinkPanel([
                  for (final t in shown)
                    LinkRow(
                      t.integer('type') == 1 ? Ic.container : Ic.layers,
                      t.str('title'),
                      () => openPage<void>(
                        context,
                        _TemplateScreen(system: widget.system, env: widget.env, swarm: widget.swarm, template: t),
                      ),
                      subtitle: t.str('description'),
                    ),
                ]),
            ],
          );
        },
      ),
    );
  }
}

class _TemplateScreen extends ConsumerStatefulWidget {
  const _TemplateScreen({required this.system, required this.env, required this.swarm, required this.template});

  final String system;
  final Env env;
  final bool swarm;
  final J template;

  @override
  ConsumerState<_TemplateScreen> createState() => _TemplateScreenState();
}

class _TemplateScreenState extends ConsumerState<_TemplateScreen> {
  J get t => widget.template;
  bool get _single => t.integer('type') == 1;

  List<FieldSpec> get _asked => [
    for (final e in t.objs('env'))
      if (!e.boolean('preset'))
        FieldSpec(
          e.str('name'),
          label: e.str('label', e.str('name')),
          help: e.str('description'),
          fallback: e.str('default').isEmpty ? null : e.str('default'),
          kind: e.objs('select').isEmpty ? FieldKind.text : FieldKind.choice,
          options: [for (final o in e.objs('select')) o.str('value')],
          optionLabels: {for (final o in e.objs('select')) o.str('value'): o.str('text')},
          secret: RegExp('password|secret', caseSensitive: false).hasMatch(e.str('name')),
        ),
  ];

  Map<String, String> _variables(Map<String, Object?> v) => {
    for (final e in t.objs('env')) e.str('name'): '${v[e.str('name')] ?? e.str('default')}',
  };

  /// What its author wrote about ports, files and so on, to look at and
  /// change before it runs.
  static const _extras = <FieldSpec>[
    FieldSpec('_network', label: 'Network', format: 'docker-network'),
    FieldSpec('ports', label: 'Ports', kind: FieldKind.list, item: portSpec),
    FieldSpec(
      'mounts',
      label: 'Volumes and folders',
      kind: FieldKind.list,
      item: bindSpec,
      help: 'One without a volume or folder gets a new volume',
    ),
    FieldSpec('hosts', label: 'More hosts', multiline: true, hint: 'nas:192.168.1.5'),
    FieldSpec('labels', label: 'Labels', multiline: true, hint: 'key=value'),
    FieldSpec('hostname', label: 'Host name'),
  ];

  Map<String, Object?> get _extraValues => {
    '_network': t.str('network'),
    'ports': [
      for (final p in t.strs('ports'))
        if (RegExp(r'^(?:(\d+):)?(\d+)(?:/(\w+))?$').firstMatch(p) case final m?)
          printProps({'host': m[1] ?? '', 'container': m[2]!, 'protocol': m[3] ?? 'tcp'}, portSpec.parts),
    ],
    'mounts': [
      for (final m in t.objs('volumes'))
        printProps({
          'source': m.str('bind'),
          'target': m.str('container'),
          if (m.boolean('readonly')) 'readonly': '1',
        }, bindSpec.parts),
    ],
    'hosts': t.strs('hosts').join('\n'),
    'labels': writePairs({for (final l in t.objs('labels')) l.str('name'): l.str('value')}),
    'hostname': t.str('hostname'),
  };

  Future<bool> _deploy(BuildContext context, Map<String, Object?> v) async {
    final name = '${v['_name']}'.trim();
    if (!_single) {
      final id = t.integer('type') == 2 ? await swarmId(ref, widget.system, widget.env) : '';
      if (!context.mounted) return false;
      final repo = t.obj('repository');
      return runCall(
        context,
        system: widget.system,
        verb: 'POST',
        path: '/stacks/create/${id.isEmpty ? 'standalone' : 'swarm'}/repository',
        values: {
          'endpointId': widget.env.id,
          'Name': name,
          if (id.isNotEmpty) 'SwarmID': id,
          'RepositoryURL': repo.str('url'),
          'ComposeFile': repo.str('stackfile'),
          'Env': [
            for (final e in _variables(v).entries) {'name': e.key, 'value': e.value},
          ],
          'FromAppTemplate': true,
          accessKey: accessOf(v),
        },
        label: 'Deploy $name',
        done: '$name is deployed',
      );
    }
    final registry = t.str('registry');
    final mounts = [
      for (final m in v['mounts'] is List ? v['mounts']! as List : const <Object?>[]) parseProps('$m', bindSpec.parts),
    ];
    final values = <String, Object?>{
      'image': '${registry.isEmpty ? '' : '$registry/'}${t.str('image')}',
      'pull': true,
      'start': true,
      'env': writePairs(_variables(v)),
      'ports': v['ports'],
      'restart': t.str('restart_policy', 'always'),
      'network': v['_network'],
      'hostname': v['hostname'],
      'command': t.str('command'),
      'privileged': t.boolean('privileged'),
      'tty': t.boolean('interactive'),
      'stdin': t.boolean('interactive'),
      'labels': v['labels'],
      'hosts': v['hosts'],
      for (final k in accessGroup.names) k: v[k],
    };
    return showWork(
      context,
      system: widget.system,
      title: 'Create $name',
      done: '$name runs',
      run: (client, log) async {
        final at = <String, String>{};
        for (final m in mounts) {
          if ((m['source'] ?? '').isNotEmpty) continue;
          log.say('Making a volume for ${m['target']}');
          at[m['target']!] = J
              .of(await client.post(widget.env.docker('/volumes/create'), body: {'Driver': 'local'}))
              .str('Name');
        }
        final body = containerBody(
          {
            ...values,
            'mounts': [
              for (final m in mounts)
                printProps({...m, 'source': at[m['target']] ?? m['source'] ?? ''}, bindSpec.parts),
            ],
          },
          const J({}),
          bridge: widget.env.bridge,
        );
        await createContainer(client, widget.env, name: name, values: values, body: body, log: log);
      },
    );
  }

  Future<void> _seeFile() async {
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final file = J.of(await client.post('/templates/${t.integer('id')}/file')).str('FileContent');
      if (!mounted) return;
      await openPage<void>(
        context,
        TemplateEditorScreen(
          system: widget.system,
          title: t.str('title'),
          content: file,
          swarm: t.integer('type') == 2,
        ),
      );
    } on SystemException catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final note = plainText(t.str('note'));
    return Scaffold(
      appBar: AppBar(title: Text(t.str('title'))),
      body: ListView(
        padding: pagePadding,
        children: [
          Text(t.str('description'), style: context.text.bodyMedium),
          if (note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Space.x3),
              child: Panel(child: Text(note, style: context.text.bodySmall)),
            ),
          const SizedBox(height: Space.x4),
          FilledButton(
            onPressed: () => openPage<void>(
              context,
              FieldsFormScreen(
                system: widget.system,
                title: 'Deploy ${t.str('title')}',
                submit: 'Deploy',
                place: widget.env.place,
                fields: [
                  const FieldSpec('_name', label: 'Name', optional: false),
                  ..._asked,
                  if (_single) ..._extras,
                  ...accessFields(context, widget.system),
                ],
                preset: {
                  if (_single) ..._extraValues,
                  '_name': t.str('name', t.str('title').toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-')),
                },
                plan: FormPlan(
                  groups: [
                    const FormGroup('App', ['_name']),
                    if (_asked.isNotEmpty) FormGroup('What it wants to know', [for (final f in _asked) f.name]),
                    if (_single) FormGroup('Ports, files and network', [for (final f in _extras) f.name], open: false),
                    accessGroup,
                  ],
                  note: 'It is made from what its author wrote. Look at the file first if you don’t know the app',
                ),
                onSubmit: _deploy,
              ),
            ),
            child: const Text('Deploy it'),
          ),
          const SizedBox(height: Space.x4),
          FactsPanel(
            [
              ('Kind', _single ? 'One container' : (t.integer('type') == 2 ? 'Swarm stack' : 'Compose stack')),
              ('Image', t.str('image')),
              ('Ports', t.strs('ports').join(', ')),
              ('Restarts', _single ? restartLabels[t.str('restart_policy', 'always')] ?? '' : ''),
              ('Repository', t.obj('repository').str('url')),
              ('File', t.obj('repository').str('stackfile')),
              ('For', t.strs('categories').join(', ')),
            ],
            mono: const {'Image', 'Repository'},
          ),
          if (!_single) ...[
            const SizedBox(height: Space.x4),
            LinkPanel([
              LinkRow(Ic.fileCode, 'See its file', _seeFile, subtitle: 'And keep it as a template of your own'),
            ]),
          ],
        ],
      ),
    );
  }
}

/// Compose files kept in Portainer.
class CustomTemplatesScreen extends ConsumerWidget {
  const CustomTemplatesScreen({
    super.key,
    required this.system,
    required this.env,
    required this.swarm,
    this.kube = false,
    this.edge = false,
  });

  final String system;

  /// Null for templates of edge stacks, which belong to none.
  final Env? env;
  final bool swarm;

  /// Manifests for a cluster in place of Compose files.
  final bool kube;

  /// For edge stacks. Shown inside the page about those.
  final bool edge;

  Future<void> _add(BuildContext context) async {
    final how = await pickChoicesFrom(context, 'Where is its file?', const {
      'string': 'Write or load it here',
      'repository': 'In a git repository',
    });
    if (how == null || !context.mounted) return;
    await openPage<void>(
      context,
      how == 'string'
          ? TemplateEditorScreen(system: system, swarm: swarm, kube: kube, edge: edge)
          : GitTemplateScreen(system: system, swarm: swarm, kube: kube, edge: edge),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, '/custom_templates');
    return Scaffold(
      appBar: edge ? null : AppBar(title: const Text('Custom templates')),
      floatingActionButton: CreateButton(label: 'New template', onPressed: () => _add(context)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, '/custom_templates'),
        builder: (context, data) {
          final all =
              jList(data)
                  .where(
                    (t) => edge
                        ? t.boolean('EdgeTemplate')
                        : (t.integer('Type') == 3) == kube && !t.boolean('EdgeTemplate'),
                  )
                  .toList()
                ..sort((a, b) => a.str('Title').compareTo(b.str('Title')));
          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, '/custom_templates'),
            child: ListView(
              padding: pagePadding,
              children: [
                if (all.isEmpty)
                  const NothingHere('No templates yet', message: 'Keep a file here to deploy it again later'),
                if (all.isNotEmpty)
                  LinkPanel([
                    for (final t in all)
                      LinkRow(
                        Ic.fileCode,
                        t.str('Title'),
                        () => openPage<void>(context, _CustomTemplate(system: system, env: env, swarm: swarm, row: t)),
                        subtitle: t.str('Description'),
                      ),
                  ]),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CustomTemplate extends ConsumerWidget {
  const _CustomTemplate({required this.system, required this.env, required this.swarm, required this.row});

  final String system;
  final Env? env;
  final bool swarm;
  final J row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = row.integer('Id'), path = '/custom_templates/$id';
    final value = watchGet(ref, system, path);
    final t = value.hasValue ? J.of(value.value) : row;
    final file = watchGet(ref, system, '$path/file');
    final text = J.of(file.value).str('FileContent');
    final git = t.obj('GitConfig');
    return Scaffold(
      appBar: AppBar(
        title: Text(t.str('Title'), overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Ic.pencil, size: 20),
            onPressed: !file.hasValue
                ? null
                : () => openPage<void>(
                    context,
                    TemplateEditorScreen(
                      system: system,
                      swarm: t.integer('Type') == 1,
                      kube: t.integer('Type') == 3,
                      title: t.str('Title'),
                      content: text,
                      template: t,
                      edge: t.boolean('EdgeTemplate'),
                    ),
                  ),
          ),
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Ic.trash2, size: 20),
            onPressed: () async {
              final ok = await runCall(
                context,
                system: system,
                verb: 'DELETE',
                path: path,
                label: 'Remove ${t.str('Title')}',
                confirm: 'The template and its file are deleted. Stacks made from it stay',
                confirmLabel: 'Remove',
                destructive: true,
                done: 'Removed',
              );
              if (ok && context.mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: file,
        onRetry: () => refreshGet(ref, system, '$path/file'),
        builder: (context, _) => ListView(
          padding: pagePadding,
          children: [
            Text(t.str('Description'), style: context.text.bodyMedium),
            if (t.str('Note').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: Space.x2),
                child: Text(plainText(t.str('Note')), style: context.text.bodySmall),
              ),
            const SizedBox(height: Space.x4),
            Wrap(
              spacing: Space.x2,
              children: [
                FilledButton(
                  onPressed: () => openPage<void>(
                    context,
                    env == null
                        ? EdgeStackForm(
                            system: system,
                            name: t.str('Title').toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-'),
                            text: text,
                            kube: t.integer('Type') == 3,
                          )
                        : t.integer('Type') == 3
                        ? deployScreen(system, env!, text: text)
                        : StackEditorScreen(
                            system: system,
                            env: env!,
                            swarm: t.integer('Type') == 1 && swarm,
                            name: t.str('Title').toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-'),
                            content: text,
                          ),
                  ),
                  child: const Text('Deploy it'),
                ),
                if (git.raw.isNotEmpty)
                  OutlinedButton(
                    onPressed: () => runCall(
                      context,
                      system: system,
                      verb: 'PUT',
                      path: '$path/git_fetch',
                      label: 'Get the newest file',
                      done: 'The file is up to date',
                    ),
                    child: const Text('Get the newest file'),
                  ),
              ],
            ),
            const SizedBox(height: Space.x4),
            FactsPanel([
              ('Kind', const {1: 'Swarm', 3: 'Kubernetes'}[t.integer('Type')] ?? 'Compose'),
              ('For', t.integer('Platform') == 2 ? 'Windows' : 'Linux'),
              ('Repository', redactText(git.str('URL'))),
            ]),
            const SizedBox(height: Space.x2),
            LinkPanel([
              ownershipRow(
                context,
                system: system,
                control: t.obj('ResourceControl'),
                resource: '$id',
                type: 8,
                name: t.str('Title'),
              ),
            ]),
            const PageHeader('File'),
            Panel(child: SelectableText(text, style: mono(context, size: 12.5))),
          ],
        ),
      ),
    );
  }
}

/// Writes a template of one's own.
class TemplateEditorScreen extends StatefulWidget {
  const TemplateEditorScreen({
    super.key,
    required this.system,
    required this.swarm,
    this.kube = false,
    this.edge = false,
    this.title = '',
    this.content = '',
    this.template,
  });

  final String system;
  final bool swarm;
  final bool kube;
  final bool edge;
  final String title;
  final String content;

  /// The one to change.
  final J? template;

  @override
  State<TemplateEditorScreen> createState() => _TemplateEditorScreenState();
}

class _TemplateEditorScreenState extends State<TemplateEditorScreen> {
  late final _title = TextEditingController(text: widget.title);
  late final _about = TextEditingController(text: widget.template?.str('Description') ?? '');
  late final _note = TextEditingController(text: widget.template?.str('Note') ?? '');
  late final _logo = TextEditingController(text: widget.template?.str('Logo') ?? '');
  late final _file = TextEditingController(text: widget.content);
  late bool _swarm = widget.swarm, _kube = widget.kube;
  Map<String, Object?> _access = const {};
  late bool _windows = widget.template?.integer('Platform') == 2;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_title, _about, _note, _logo, _file]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty || _about.text.trim().isEmpty) {
      return showMessage(context, 'A template needs a name and a description');
    }
    setState(() => _busy = true);
    final old = widget.template;
    final ok = await runCall(
      context,
      system: widget.system,
      verb: old == null ? 'POST' : 'PUT',
      path: old == null ? '/custom_templates/create/string' : '/custom_templates/${old.integer('Id')}',
      values: {
        'Title': _title.text.trim(),
        'Description': _about.text.trim(),
        'Note': _note.text,
        'Logo': _logo.text.trim(),
        'Platform': _windows ? 2 : 1,
        if (widget.edge) 'EdgeTemplate': true,
        if (old == null) accessKey: accessOf(_access),
        'Type': _kube
            ? 3
            : _swarm
            ? 1
            : 2,
        'FileContent': _file.text,
        'Variables': old?['Variables'] ?? const <Object?>[],
      },
      label: 'Save ${_title.text.trim()}',
      confirm: old != null && old.has('GitConfig') ? 'The template is no longer tied to its git repository' : null,
      confirmLabel: 'Save',
      done: 'Saved',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => UnsavedChangesGuard(
    dirty: _file.text != widget.content && !_busy,
    child: Scaffold(
      appBar: AppBar(title: Text(widget.template == null ? 'New template' : 'Edit ${widget.title}')),
      body: ListView(
        padding: pagePadding,
        children: [
          FormText(controller: _title, label: 'Name'),
          const SizedBox(height: Space.x3),
          FormText(controller: _about, label: 'Description'),
          const SizedBox(height: Space.x3),
          FormText(controller: _note, label: 'Note', maxLines: 3),
          const SizedBox(height: Space.x3),
          FormText(controller: _logo, label: 'Address of a logo', hint: 'https://example.com/logo.png'),
          const SizedBox(height: Space.x3),
          if (widget.edge || !widget.kube)
            SwitchesPanel(
              rows: [
                if (widget.edge)
                  SwitchRow('Kubernetes manifests', _kube, (v) => setState(() => _kube = v))
                else
                  SwitchRow('For a swarm', _swarm, (v) => setState(() => _swarm = v)),
                SwitchRow('For Windows containers', _windows, (v) => setState(() => _windows = v)),
              ],
            ),
          const SizedBox(height: Space.x4),
          FileLoader(inset: false, controller: _file, onChanged: () => setState(() {})),
          const SizedBox(height: Space.x2),
          CodeEditor(
            inset: false,
            controller: _file,
            onChanged: (_) => setState(() {}),
            semanticLabel: _kube ? 'Manifest' : 'Compose file',
          ),
          if (widget.template == null) ...[
            const SizedBox(height: Space.x4),
            AccessPanel(system: widget.system, value: _access, onChanged: (v) => setState(() => _access = v)),
          ],
        ],
      ),
      bottomNavigationBar: EditorBar(
        dirty: true,
        busy: _busy,
        status: 'Nothing is sent before you press Save',
        primaryLabel: 'Save',
        onPrimary: _file.text.trim().isEmpty ? null : _save,
      ),
    ),
  );
}

/// A template whose file is kept in git.
class GitTemplateScreen extends ConsumerWidget {
  const GitTemplateScreen({super.key, required this.system, this.swarm = false, this.kube = false, this.edge = false});

  final String system;
  final bool swarm;
  final bool kube;
  final bool edge;

  @override
  Widget build(BuildContext context, WidgetRef ref) => FieldsFormScreen(
    system: system,
    title: 'New template from git',
    submit: 'Save',
    typeKey: 'from',
    preset: {
      'from': 'url',
      'type': kube
          ? '3'
          : swarm
          ? '1'
          : '2',
    },
    fields: [
      const FieldSpec('Title', label: 'Name', optional: false),
      const FieldSpec('Description', label: 'Description', optional: false),
      const FieldSpec('Note', label: 'Note', multiline: true),
      const FieldSpec('Logo', label: 'Address of a logo', hint: 'https://example.com/logo.png'),
      FieldSpec(
        'type',
        label: 'Made for',
        kind: FieldKind.choice,
        optional: false,
        options: kube && !edge ? const ['3'] : ['2', if (!edge) '1', if (edge) '3'],
        optionLabels: const {'1': 'A swarm', '2': 'Docker', '3': 'Kubernetes'},
      ),
      if (!kube) const FieldSpec('windows', label: 'For Windows containers', kind: FieldKind.boolean),
      ...gitFields(sources: watchAccess(ref, system).can('GET', '/gitops/sources')),
      const FieldSpec('RepositoryReferenceName', label: 'Branch or tag', hint: 'refs/heads/main'),
      const FieldSpec('file', label: 'File', hint: 'docker-compose.yml', optional: false),
      ...accessFields(context, system),
    ],
    plan: const FormPlan(
      groups: [
        FormGroup('Template', ['Title', 'Description', 'Note', 'Logo', 'type', 'windows']),
        FormGroup('Repository', [
          'from',
          'SourceID',
          'RepositoryURL',
          'RepositoryUsername',
          'RepositoryPassword',
          'TLSSkipVerify',
          'RepositoryReferenceName',
          'file',
        ]),
        accessGroup,
      ],
    ),
    onSubmit: (context, v) => runCall(
      context,
      system: system,
      verb: 'POST',
      path: '/custom_templates/create/repository',
      values: {
        'Title': v['Title'],
        'Description': v['Description'],
        'Note': v['Note'] ?? '',
        'Logo': v['Logo'] ?? '',
        'Type': int.parse('${v['type']}'),
        'Platform': v['windows'] == true ? 2 : 1,
        ...gitValues(v),
        'ComposeFilePathInRepository': v['file'],
        'Variables': const <Object?>[],
        if (edge) 'EdgeTemplate': true,
        accessKey: accessOf(v),
      },
      label: 'Save ${v['Title']}',
      done: 'Saved',
    ),
  );
}
