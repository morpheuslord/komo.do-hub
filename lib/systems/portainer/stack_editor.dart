import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/code_editor.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/file_loader.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/surfaces.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import 'access.dart';
import 'models.dart';
import 'portainer_api.dart';
import 'stacks.dart' show stackVariables;

/// `KEY=value` lines the way Portainer keeps them.
List<Map<String, String>> variablesOf(String text) => [
  for (final e in readPairs(text).entries) {'name': e.key, 'value': e.value},
];

/// Which swarm an environment belongs to, or nothing.
Future<String> swarmId(WidgetRef ref, String system, Env env) async {
  final client = await ref.read(systemClientProvider(system).future);
  return J.of(await client.get(env.docker('/info'))).obj('Swarm').obj('Cluster').str('ID');
}

/// Writes the file of a stack: a new one, or the one [stack] has.
class StackEditorScreen extends ConsumerStatefulWidget {
  const StackEditorScreen({
    super.key,
    required this.system,
    required this.env,
    required this.swarm,
    this.stack,
    this.name = '',
    this.content = '',
    this.variables = '',
    this.fromTemplate = false,
  });

  final String system;
  final Env env;
  final bool swarm;
  final AppStack? stack;

  /// To start with, for a new one.
  final String name;
  final String content;
  final String variables;
  final bool fromTemplate;

  @override
  ConsumerState<StackEditorScreen> createState() => _StackEditorScreenState();
}

class _StackEditorScreenState extends ConsumerState<StackEditorScreen> {
  late final _name = TextEditingController(text: widget.name);
  late final _file = TextEditingController(text: widget.content);
  late final _env = TextEditingController(
    text: widget.stack == null ? widget.variables : stackVariables(widget.stack!.j!),
  );
  late String _savedFile = widget.content, _savedEnv = _env.text;
  late bool _showEnv = widget.stack == null && widget.variables.isEmpty;
  Object? _error;
  bool _loaded = false, _busy = false, _detach = false;
  bool _pull = false, _prune = true;
  Map<String, Object?> _access = const {};

  AppStack? get _stack => widget.stack;
  bool get _new => _stack == null;
  bool get _locked => (_stack?.isGit ?? false) && !_detach;
  bool get _dirty => _file.text != _savedFile || _env.text != _savedEnv || (_new && _name.text != widget.name);

  @override
  void initState() {
    super.initState();
    _new ? _loaded = true : unawaited(_load());
  }

  @override
  void dispose() {
    _name.dispose();
    _file.dispose();
    _env.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final file = J.of(await client.get('/stacks/${_stack!.id}/file'));
      if (!mounted) return;
      setState(() {
        _file.text = _savedFile = file.str('StackFileContent');
        _loaded = true;
      });
    } on SystemException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _deploy() async {
    final name = _new ? _name.text.trim() : _stack!.name;
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]*$').hasMatch(name) && _new) {
      return showMessage(context, 'A stack’s name has only small letters, digits, - and _');
    }
    if (_file.text.trim().isEmpty) return showMessage(context, 'The file is empty');
    setState(() => _busy = true);
    final String swarm;
    try {
      swarm = _new && widget.swarm ? await swarmId(ref, widget.system, widget.env) : '';
    } on SystemException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, e.message);
      }
      return;
    }
    if (!mounted) return;
    final ok = await runCall(
      context,
      system: widget.system,
      verb: _new ? 'POST' : 'PUT',
      path: _new ? '/stacks/create/${widget.swarm ? 'swarm' : 'standalone'}/string' : '/stacks/${_stack!.id}',
      values: {
        'endpointId': widget.env.id,
        if (_new) 'Name': name,
        if (swarm.isNotEmpty) 'SwarmID': swarm,
        'StackFileContent': _file.text,
        // Leaving them out would delete them.
        'Env': variablesOf(_env.text),
        if (_new && widget.fromTemplate) 'FromAppTemplate': true,
        if (_new) accessKey: accessOf(_access),
        if (!_new) ...{'Prune': _prune, 'RepullImageAndRedeploy': _pull},
      },
      label: _new ? 'Deploy $name' : 'Update $name',
      confirm: _new
          ? null
          : 'What changed is made again: those ${_stack!.isSwarm ? 'services' : 'containers'} stop for a moment'
                '${_detach ? '. The stack is no longer tied to its git repository, and its webhook stops working' : ''}',
      confirmLabel: 'Update',
      done: _new ? '$name is deployed' : '$name is updated',
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) {
        _savedFile = _file.text;
        _savedEnv = _env.text;
      }
    });
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final body = _error != null
        ? SystemError(system: widget.system, error: _error!, onRetry: _load)
        : !_loaded
        ? const Center(child: CircularProgressIndicator(strokeWidth: 1.5))
        : ListView(
            padding: pagePadding,
            children: [
              if (_new) ...[
                FormText(controller: _name, label: 'Name', hint: 'shop', mono: true, onChanged: (_) => setState(() {})),
                const SizedBox(height: Space.x4),
              ],
              if (_stack?.isGit ?? false)
                InlineNotice(
                  _detach
                      ? 'Saving takes the stack off its git repository'
                      : 'This file comes from git. Change it there and use Pull and redeploy, or edit it here and '
                            'give up the link to git',
                  tone: NoticeTone.info,
                  margin: const EdgeInsets.only(bottom: Space.x3),
                  action: _detach
                      ? null
                      : TextButton(onPressed: () => setState(() => _detach = true), child: const Text('Edit here')),
                ),
              if (!_locked) FileLoader(inset: false, controller: _file, onChanged: () => setState(() {})),
              const SizedBox(height: Space.x2),
              CodeEditor(
                inset: false,
                controller: _file,
                hint: 'services:\n  web:\n    image: nginx',
                readOnly: _locked,
                onChanged: (_) => setState(() {}),
                semanticLabel: 'Compose file',
              ),
              PageHeader(
                'Variables',
                trailing: _env.text.isEmpty
                    ? null
                    : TextButton.icon(
                        onPressed: () => setState(() => _showEnv = !_showEnv),
                        icon: Icon(_showEnv ? Ic.eyeOff : Ic.eye, size: 16),
                        label: Text(_showEnv ? 'Hide' : 'Show'),
                      ),
              ),
              if (_showEnv || _env.text.isEmpty) ...[
                if (!_locked) FileLoader(inset: false, controller: _env, onChanged: () => setState(() {})),
                const SizedBox(height: Space.x2),
                CodeEditor(
                  inset: false,
                  controller: _env,
                  minLines: 4,
                  hint: 'KEY=value',
                  readOnly: _locked,
                  onChanged: (_) => setState(() => _showEnv = true),
                  semanticLabel: 'Variables',
                ),
                Text('Used where the file says \${KEY}', style: context.text.bodySmall),
              ] else
                Panel(
                  child: Text(
                    readPairs(_env.text).keys.join(', '),
                    style: monoStyle(context, size: 12.5, color: context.palette.textSecondary),
                  ),
                ),
              if (_new) ...[
                const SizedBox(height: Space.x4),
                AccessPanel(system: widget.system, value: _access, onChanged: (v) => setState(() => _access = v)),
              ],
              if (!_new && !_locked) ...[
                const PageHeader('When updating'),
                SwitchesPanel(
                  rows: [
                    SwitchRow('Get the newest images', _pull, (v) => setState(() => _pull = v)),
                    SwitchRow('Remove what the file doesn’t name any more', _prune, (v) => setState(() => _prune = v)),
                  ],
                ),
              ],
            ],
          );
    return UnsavedChangesGuard(
      dirty: _dirty && !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(_new ? 'New stack' : _stack!.name, overflow: TextOverflow.ellipsis)),
        body: body,
        bottomNavigationBar: !_loaded || _locked
            ? null
            : EditorBar(
                dirty: _dirty,
                busy: _busy,
                status: _new ? 'Nothing is sent before you press Deploy' : null,
                primaryLabel: _new ? 'Deploy' : 'Update',
                onPrimary: _new || _dirty || _pull ? _deploy : null,
              ),
      ),
    );
  }
}

/// Where a repository is and whose login it needs.
List<FieldSpec> gitFields({required bool sources}) => sources ? _gitFields : _gitFields.skip(2).toList();

/// The same in the words of Portainer's calls.
Map<String, Object?> gitValues(Map<String, Object?> v) => {
  if (v['from'] == 'source')
    'SourceID': int.tryParse('${v['SourceID']}')
  else ...{
    'RepositoryURL': v['RepositoryURL'],
    if ('${v['RepositoryPassword'] ?? ''}'.isNotEmpty) ...{
      'RepositoryAuthentication': true,
      'RepositoryUsername': v['RepositoryUsername'] ?? '',
      'RepositoryPassword': v['RepositoryPassword'],
    },
    if (v['TLSSkipVerify'] == true) 'TLSSkipVerify': true,
  },
  'RepositoryReferenceName': v['RepositoryReferenceName'] ?? '',
};

const _gitFields = [
  FieldSpec(
    'from',
    label: 'Repository',
    kind: FieldKind.choice,
    optional: false,
    options: ['url', 'source'],
    optionLabels: {'url': 'By its address', 'source': 'One Portainer knows'},
  ),
  FieldSpec('SourceID', label: 'Source', format: 'source', types: ['source'], optional: false),
  FieldSpec('RepositoryURL', label: 'Address', hint: 'https://github.com/team/app', types: ['url'], optional: false),
  FieldSpec('RepositoryUsername', label: 'User name', types: ['url'], help: 'Only for a private one'),
  FieldSpec('RepositoryPassword', label: 'Access token', types: ['url'], secret: true),
  FieldSpec('TLSSkipVerify', label: 'Skip the certificate check', kind: FieldKind.boolean, types: ['url']),
];

/// A new stack whose file is kept in git.
class GitStackScreen extends ConsumerWidget {
  const GitStackScreen({super.key, required this.system, required this.env, required this.swarm});

  final String system;
  final Env env;
  final bool swarm;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sources = watchAccess(ref, system).can('GET', '/gitops/sources');
    return FieldsFormScreen(
      system: system,
      title: 'New stack from git',
      submit: 'Deploy',
      typeKey: 'from',
      preset: const {'from': 'url'},
      fields: [
        const FieldSpec('Name', label: 'Name', hint: 'shop', optional: false),
        ...gitFields(sources: sources),
        const FieldSpec('RepositoryReferenceName', label: 'Branch or tag', hint: 'refs/heads/main'),
        const FieldSpec('ComposeFile', label: 'Compose file', fallback: 'docker-compose.yml'),
        const FieldSpec('AdditionalFiles', label: 'More files', kind: FieldKind.list),
        const FieldSpec('Env', label: 'Variables', multiline: true, secret: true, hint: 'KEY=value'),
        const FieldSpec(
          'webhook',
          label: 'Redeploy by webhook',
          kind: FieldKind.boolean,
          help: 'Portainer makes an address. Whoever calls it redeploys the stack',
        ),
        ...accessFields(context, system),
      ],
      plan: const FormPlan(
        groups: [
          FormGroup('Stack', [
            'Name',
            'from',
            'SourceID',
            'RepositoryURL',
            'RepositoryUsername',
            'RepositoryPassword',
            'TLSSkipVerify',
            'RepositoryReferenceName',
            'ComposeFile',
            'AdditionalFiles',
            'Env',
            'webhook',
          ]),
          accessGroup,
        ],
      ),
      onSubmit: (context, v) async {
        final id = swarm ? await swarmId(ref, system, env) : '';
        if (!context.mounted) return false;
        return runCall(
          context,
          system: system,
          verb: 'POST',
          path: '/stacks/create/${swarm ? 'swarm' : 'standalone'}/repository',
          values: {
            'endpointId': env.id,
            'Name': v['Name'],
            if (id.isNotEmpty) 'SwarmID': id,
            ...gitValues(v),
            accessKey: accessOf(v),
            'ComposeFile': v['ComposeFile'] ?? 'docker-compose.yml',
            if (v['AdditionalFiles'] is List) 'AdditionalFiles': v['AdditionalFiles'],
            'Env': variablesOf('${v['Env'] ?? ''}'),
            if (v['webhook'] == true) 'AutoUpdate': {'Webhook': newUuid()},
          },
          label: 'Deploy ${v['Name']}',
          done: '${v['Name']} is deployed',
        );
      },
    );
  }
}

/// Deploys the newest commit of a stack's repository.
class GitRedeployScreen extends StatelessWidget {
  const GitRedeployScreen({super.key, required this.system, required this.env, required this.stack});

  final String system;
  final Env env;
  final AppStack stack;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'Redeploy ${stack.name}',
    submit: 'Pull and redeploy',
    fields: const [
      FieldSpec('pull', label: 'Get the newest images', kind: FieldKind.boolean),
      FieldSpec('prune', label: 'Remove what the file doesn’t name any more', kind: FieldKind.boolean),
    ],
    preset: const {'pull': false, 'prune': true},
    plan: const FormPlan(
      note: 'Portainer reads the newest commit and makes again what changed. Those containers stop for a moment',
    ),
    onSubmit: (context, v) => runCall(
      context,
      system: system,
      verb: 'PUT',
      path: '/stacks/${stack.id}/git/redeploy',
      values: {
        'endpointId': env.id,
        'RepositoryReferenceName': stack.j!.obj('GitConfig').str('ReferenceName'),
        'Env': [for (final e in stack.j!.objs('Env')) e.raw],
        'Prune': v['prune'] == true,
        'RepullImageAndRedeploy': v['pull'] == true,
      },
      label: 'Redeploy ${stack.name}',
      done: '${stack.name} is up to date',
    ),
  );
}

/// Which branch and file a stack follows, and its variables.
class GitSettingsScreen extends StatelessWidget {
  const GitSettingsScreen({super.key, required this.system, required this.env, required this.stack});

  final String system;
  final Env env;
  final AppStack stack;

  @override
  Widget build(BuildContext context) {
    final git = stack.j!.obj('GitConfig'), hook = stack.j!.obj('AutoUpdate').str('Webhook');
    return FieldsFormScreen(
      system: system,
      title: 'Git settings of ${stack.name}',
      submit: 'Save',
      place: env.place,
      fields: const [
        FieldSpec('SourceID', label: 'Source', format: 'source'),
        FieldSpec('RepositoryReferenceName', label: 'Branch or tag', hint: 'refs/heads/main'),
        FieldSpec('ConfigFilePath', label: 'Compose file'),
        FieldSpec('AdditionalFiles', label: 'More files', kind: FieldKind.list),
        FieldSpec('Env', label: 'Variables', multiline: true, secret: true, hint: 'KEY=value'),
        FieldSpec('webhook', label: 'Redeploy by webhook', kind: FieldKind.boolean),
      ],
      preset: {
        if (git.integer('SourceID') > 0) 'SourceID': '${git.integer('SourceID')}',
        'RepositoryReferenceName': git.str('ReferenceName'),
        'ConfigFilePath': git.str('ConfigFilePath'),
        'AdditionalFiles': stack.j!.strs('AdditionalFiles'),
        'Env': stackVariables(stack.j!),
        'webhook': hook.isNotEmpty,
      },
      plan: const FormPlan(
        note:
            'Saving only changes the settings. Use Pull and redeploy afterwards to bring them into effect. '
            'How often Portainer looks for new commits is set on the source',
      ),
      onSubmit: (context, v) => runCall(
        context,
        system: system,
        verb: 'POST',
        path: '/stacks/${stack.id}/git',
        values: {
          'endpointId': env.id,
          if ('${v['SourceID'] ?? ''}'.isNotEmpty) 'SourceID': int.tryParse('${v['SourceID']}'),
          'RepositoryReferenceName': v['RepositoryReferenceName'] ?? '',
          'ConfigFilePath': v['ConfigFilePath'] ?? '',
          'AdditionalFiles': v['AdditionalFiles'] ?? const <String>[],
          'Env': variablesOf('${v['Env'] ?? ''}'),
          if (v['webhook'] == true) 'AutoUpdate': {'Webhook': hook.isEmpty ? newUuid() : hook},
        },
        label: 'Save the git settings',
        done: 'Saved',
      ),
    );
  }
}
