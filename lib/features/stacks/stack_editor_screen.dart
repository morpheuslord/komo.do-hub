import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/edits.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/actions.dart';
import '../../state/session.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/code_editor.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/file_loader.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/surfaces.dart';

const _composeHint =
    'services:\n  web:\n    image: nginx:latest\n    ports:\n      - 8080:80\n    restart: unless-stopped';
// Android's picker leaves out names that start with a dot.
const _envFileHint = 'Can’t see .env in the picker? Turn on “Show hidden files” in its menu';
const _envHint = '# KEY=value, one per line\nTZ=Asia/Kolkata';

// ---------------------------------------------------------------------------
// Creating a stack.
// ---------------------------------------------------------------------------

/// A new stack: its name, server and compose file, written here or read from
/// a git repo. Sends `CreateStack {name, config}`.
class StackCreateScreen extends ConsumerStatefulWidget {
  const StackCreateScreen({super.key});

  @override
  ConsumerState<StackCreateScreen> createState() => _StackCreateScreenState();
}

class _StackCreateScreenState extends ConsumerState<StackCreateScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _compose = TextEditingController();
  final _env = TextEditingController();
  final _provider = TextEditingController(text: 'github.com');
  final _repo = TextEditingController();
  final _branch = TextEditingController(text: 'main');
  final _paths = TextEditingController();
  final _account = TextEditingController();
  String _server = '';
  StackSource _source = StackSource.ui;
  bool _deploy = false;
  bool _busy = false;
  bool _created = false;
  bool _tried = false;

  @override
  void dispose() {
    for (final c in [_name, _compose, _env, _provider, _repo, _branch, _paths, _account]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _dirty =>
      !_created &&
      (_name.text.trim().isNotEmpty ||
          _compose.text.trim().isNotEmpty ||
          _env.text.trim().isNotEmpty ||
          _repo.text.trim().isNotEmpty ||
          _server.isNotEmpty);

  /// The partial config of the new stack.
  Map<String, dynamic> _config() => {
    'server_id': _server,
    if (_source == StackSource.ui) 'file_contents': _compose.text,
    if (_source == StackSource.git) ...{
      'git_provider': _provider.text.trim().isEmpty ? 'github.com' : _provider.text.trim(),
      'repo': _repo.text.trim(),
      'branch': _branch.text.trim().isEmpty ? 'main' : _branch.text.trim(),
      if (splitList(_paths.text).isNotEmpty) 'file_paths': splitList(_paths.text),
      if (_account.text.trim().isNotEmpty) 'git_account': _account.text.trim(),
    },
    if (_env.text.trim().isNotEmpty) 'environment': _env.text,
  };

  Future<void> _create() async {
    setState(() => _tried = true);
    final valid = _form.currentState?.validate() ?? false;
    if (_source == StackSource.ui && _compose.text.trim().isEmpty) {
      showMessage(context, 'Write the compose file first');
      return;
    }
    if (!valid) return;
    final name = _name.text.trim();
    setState(() => _busy = true);
    final res = await runWrite<dynamic>(
      context,
      label: 'Create $name',
      run: (c) => c.write('CreateStack', {'name': name, 'config': _config()}),
      done: _deploy ? null : 'Created $name',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (res == null) return;
    final id = createdId(res);
    setState(() => _created = true);
    if (id.isEmpty) {
      context.pop();
      return;
    }
    if (_deploy) {
      unawaited(runExecution(context, Execution(type: 'DeployStack', params: {'stack': id}, label: 'Deploy $name')));
    }
    context.pushReplacement(Routes.stack(id));
  }

  void _changed([Object? _]) => setState(() {});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return UnsavedChangesGuard(
      dirty: _dirty,
      child: Scaffold(
        appBar: AppBar(title: const Text('New stack')),
        bottomNavigationBar: EditorBar(
          dirty: _dirty,
          busy: _busy,
          status: 'Saved to Komodo when you create it',
          primaryLabel: _deploy ? 'Create and deploy' : 'Create stack',
          onPrimary: _create,
        ),
        body: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.only(top: Space.x2, bottom: Space.x10),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.x4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FormText(
                      controller: _name,
                      label: 'Name',
                      hint: 'immich',
                      icon: Ic.layers,
                      onChanged: _changed,
                      validator: (v) => (v ?? '').trim().isEmpty ? 'Give the stack a name' : null,
                    ),
                    const SizedBox(height: Space.x3),
                    ServerField(value: _server, onChanged: (v) => setState(() => _server = v)),
                  ],
                ),
              ),
              const SectionHeader('Compose file'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.x4),
                child: SegmentedButton<StackSource>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: StackSource.ui,
                      label: Text('Write it here'),
                      icon: Icon(Ic.filePen, size: 16),
                    ),
                    ButtonSegment(value: StackSource.git, label: Text('Git repo'), icon: Icon(Ic.gitBranch, size: 16)),
                  ],
                  selected: {_source},
                  onSelectionChanged: (s) => setState(() => _source = s.first),
                ),
              ),
              const SizedBox(height: Space.x3),
              if (_source == StackSource.ui) ...[
                FileLoader(controller: _compose, onChanged: _changed),
                CodeEditor(
                  controller: _compose,
                  hint: _composeHint,
                  semanticLabel: 'Compose file',
                  onChanged: _changed,
                  problems: _tried || _compose.text.isNotEmpty ? composeProblems(_compose.text) : const [],
                ),
              ] else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.x4),
                  child: _GitFields(
                    provider: _provider,
                    repo: _repo,
                    branch: _branch,
                    paths: _paths,
                    account: _account,
                    onChanged: _changed,
                  ),
                ),
              const SectionHeader('Environment'),
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x3),
                child: Text(
                  'Written to .env next to the compose file before each deploy, for \${VARIABLE} in the file. '
                  'Optional',
                  style: context.text.bodySmall!.copyWith(color: p.textSecondary),
                ),
              ),
              FileLoader(controller: _env, onChanged: _changed, hint: _envFileHint),
              CodeEditor(
                controller: _env,
                minLines: 4,
                hint: _envHint,
                semanticLabel: 'Environment',
                onChanged: _changed,
                problems: keyValueProblems(_env.text),
              ),
              const SectionHeader('After creating'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.x4),
                child: SwitchesPanel(
                  rows: [
                    SwitchRow(
                      'Deploy now',
                      _deploy,
                      (v) => setState(() => _deploy = v),
                      subtitle: 'Runs compose up on the server once the stack is created',
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GitFields extends StatelessWidget {
  const _GitFields({
    required this.provider,
    required this.repo,
    required this.branch,
    required this.paths,
    this.account,
    required this.onChanged,
  });

  final TextEditingController provider;
  final TextEditingController repo;
  final TextEditingController branch;
  final TextEditingController paths;
  final TextEditingController? account;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FormText(
          controller: repo,
          label: 'Repo',
          hint: 'owner/name',
          icon: Ic.folderGit2,
          mono: true,
          onChanged: onChanged,
          validator: (v) => (v ?? '').trim().isEmpty ? 'Name the repo, like owner/name' : null,
        ),
        const SizedBox(height: Space.x3),
        FormText(controller: branch, label: 'Branch', icon: Ic.gitBranch, mono: true, onChanged: onChanged),
        const SizedBox(height: Space.x3),
        FormText(controller: provider, label: 'Git provider', icon: Ic.globe, mono: true, onChanged: onChanged),
        const SizedBox(height: Space.x3),
        FormText(
          controller: paths,
          label: 'Compose files',
          hint: 'compose.yaml',
          helper: 'Paths in the repo, one per line. Empty uses compose.yaml',
          icon: Ic.fileCode,
          mono: true,
          maxLines: 4,
          onChanged: onChanged,
        ),
        if (account != null) ...[
          const SizedBox(height: Space.x3),
          FormText(
            controller: account!,
            label: 'Git account (optional)',
            helper: 'An account set up in Komodo, for a private repo',
            icon: Ic.user,
            onChanged: onChanged,
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Editing a stack.
// ---------------------------------------------------------------------------

/// Edits the compose file, environment and common settings of one stack.
/// Saves with `UpdateStack {id, config}`, sending only the changed fields,
/// and can deploy right after with `DeployStack`.
class StackEditScreen extends ConsumerStatefulWidget {
  const StackEditScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<StackEditScreen> createState() => _StackEditScreenState();
}

class _StackEditScreenState extends ConsumerState<StackEditScreen> {
  AsyncValue<J> _value = const AsyncLoading();
  Map<String, Object?> _base = const {};

  final _compose = TextEditingController();
  final _env = TextEditingController();
  final _project = TextEditingController();
  final _provider = TextEditingController();
  final _repo = TextEditingController();
  final _branch = TextEditingController();
  final _paths = TextEditingController();
  final _runDir = TextEditingController();
  final _envFile = TextEditingController();
  String _server = '';
  final Map<String, bool> _flags = {};
  bool _busy = false;

  static const _flagKeys = [
    'auto_pull',
    'force_recreate',
    'destroy_before_deploy',
    'poll_for_updates',
    'auto_update',
    'send_alerts',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_compose, _env, _project, _provider, _repo, _branch, _paths, _runDir, _envFile]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _value = const AsyncLoading());
    try {
      final res = J.of(await ref.read(clientProvider).read('GetStack', {'stack': widget.id}));
      if (!mounted) return;
      _fill(res.obj('config'));
      setState(() => _value = AsyncData(res));
    } catch (e, st) {
      if (mounted) setState(() => _value = AsyncError(e, st));
    }
  }

  void _fill(J config) {
    final f = stackFields(config);
    _base = f;
    _compose.text = f['file_contents']! as String;
    _env.text = f['environment']! as String;
    _project.text = f['project_name']! as String;
    _provider.text = f['git_provider']! as String;
    _repo.text = f['repo']! as String;
    _branch.text = f['branch']! as String;
    _paths.text = (f['file_paths']! as List<String>).join('\n');
    _runDir.text = f['run_directory']! as String;
    _envFile.text = f['env_file_path']! as String;
    _server = f['server_id']! as String;
    for (final k in _flagKeys) {
      _flags[k] = f[k]! as bool;
    }
  }

  Map<String, Object?> _current() => {
    'file_contents': _compose.text,
    'environment': _env.text,
    'server_id': _server,
    'project_name': _project.text.trim(),
    'git_provider': _provider.text.trim(),
    'git_account': _base['git_account'],
    'repo': _repo.text.trim(),
    'branch': _branch.text.trim(),
    'run_directory': _runDir.text.trim(),
    'file_paths': splitList(_paths.text),
    'env_file_path': _envFile.text.trim().isEmpty ? '.env' : _envFile.text.trim(),
    for (final k in _flagKeys) k: _flags[k],
  };

  Map<String, dynamic> get _changes => _value.hasValue ? configChanges(_base, _current()) : const {};

  bool get _dirty => _changes.isNotEmpty;

  J get _stack => _value.value ?? const J({});
  String get _name => _stack.str('name', 'stack');
  StackSource get _source => StackSource.of(_stack.obj('config'));

  void _changed([Object? _]) => setState(() {});

  Future<void> _save({required bool deploy}) async {
    final changes = _changes;
    if (changes.isEmpty) return;
    final name = _name;
    if (_source == StackSource.ui && changes.containsKey('file_contents') && _compose.text.trim().isEmpty) {
      showMessage(context, 'The compose file is empty. Write it before saving');
      return;
    }
    if (deploy) {
      final ok = await confirmAction(
        context,
        title: 'Save and deploy $name?',
        message:
            'Saves your changes, then pulls the latest images and redeploys every service of $name. '
            'Services restart and are briefly unavailable',
        confirmLabel: 'Save and deploy',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    final res = await runWrite<dynamic>(
      context,
      label: 'Save $name',
      run: (c) => c.write('UpdateStack', {'id': widget.id, 'config': changes}),
      done: deploy ? null : 'Saved $name',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (res == null) return;
    final saved = J.of(res);
    setState(() {
      _base = _current();
      if (saved.obj('config').raw.isNotEmpty) _value = AsyncData(saved);
    });
    if (deploy) {
      unawaited(
        runExecution(context, Execution(type: 'DeployStack', params: {'stack': widget.id}, label: 'Deploy $name')),
      );
      // Back to the stack, where the deploy shows, once the guard knows
      // nothing is left unsaved.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final changes = _changes;
    bool changed(List<String> keys) => keys.any(changes.containsKey);
    return UnsavedChangesGuard(
      dirty: _dirty,
      child: DefaultTabController(
        length: 3,
        child: Scaffold(
          appBar: AppBar(
            title: Text(_value.hasValue ? 'Edit $_name' : 'Edit stack', maxLines: 1, overflow: TextOverflow.ellipsis),
            bottom: TabBar(
              tabs: [
                _TabLabel('Compose', changed: changed(['file_contents'])),
                _TabLabel('Environment', changed: changed(['environment', 'env_file_path'])),
                _TabLabel(
                  'Settings',
                  changed: changes.keys.any((k) => k != 'file_contents' && k != 'environment' && k != 'env_file_path'),
                ),
              ],
            ),
          ),
          bottomNavigationBar: _value.hasValue
              ? EditorBar(
                  dirty: _dirty,
                  busy: _busy,
                  secondaryLabel: 'Save',
                  onSecondary: _dirty ? () => _save(deploy: false) : null,
                  primaryLabel: 'Save and deploy',
                  onPrimary: _dirty ? () => _save(deploy: true) : null,
                )
              : null,
          body: AsyncBody<J>(
            value: _value,
            onRetry: _load,
            builder: (context, stack, _) =>
                TabBarView(children: [_composeTab(context, stack), _envTab(context), _settingsTab(context, stack)]),
          ),
        ),
      ),
    );
  }

  Widget _composeTab(BuildContext context, J stack) {
    final source = StackSource.of(stack.obj('config'));
    final info = stack.obj('info');
    if (source != StackSource.ui) {
      final config = stack.obj('config');
      final where = source == StackSource.git
          ? (config.str('repo').isNotEmpty
                ? 'the git repo ${config.str('repo')} (${config.str('branch', 'main')})'
                : 'a linked Komodo repo')
          : 'files on the server${config.str('run_directory').isEmpty ? '' : ' in ${config.str('run_directory')}'}';
      final remote = info.objs('remote_contents');
      return ListView(
        padding: const EdgeInsets.only(top: Space.x2, bottom: Space.x10),
        children: [
          InlineNotice(
            'This stack reads its compose file from $where, so it can’t be edited here. Change the file '
            '${source == StackSource.git ? 'in the repo' : 'on the server'}, then deploy. The environment and '
            'settings still apply',
            tone: NoticeTone.info,
          ),
          for (final f in remote) ...[
            SectionHeader(f.str('path', 'compose.yaml')),
            ReadOnlyCode(text: f.str('contents'), semanticLabel: f.str('path')),
          ],
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.only(top: Space.x4, bottom: Space.x10),
      children: [
        FileLoader(controller: _compose, onChanged: _changed),
        CodeEditor(
          controller: _compose,
          hint: _composeHint,
          minLines: 18,
          semanticLabel: 'Compose file',
          onChanged: _changed,
          problems: composeProblems(_compose.text),
        ),
      ],
    );
  }

  Widget _envTab(BuildContext context) {
    final p = context.palette;
    final file = _envFile.text.trim().isEmpty ? '.env' : _envFile.text.trim();
    return ListView(
      padding: const EdgeInsets.only(top: Space.x4, bottom: Space.x10),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x3),
          child: Text(
            'Written to $file in the run directory before each deploy. The compose file reads it for '
            '\${VARIABLE}; to pass a variable into a container, name it under environment or env_file there',
            style: context.text.bodySmall!.copyWith(color: p.textSecondary),
          ),
        ),
        FileLoader(controller: _env, onChanged: _changed, hint: _envFileHint),
        CodeEditor(
          controller: _env,
          hint: _envHint,
          minLines: 12,
          semanticLabel: 'Environment',
          onChanged: _changed,
          problems: keyValueProblems(_env.text),
        ),
        const SizedBox(height: Space.x4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: FormText(controller: _envFile, label: 'File name', icon: Ic.fileText, mono: true, onChanged: _changed),
        ),
      ],
    );
  }

  Widget _settingsTab(BuildContext context, J stack) {
    final config = stack.obj('config');
    final source = StackSource.of(config);
    final swarm = config.str('swarm_id');
    final linked = config.str('linked_repo');
    final serverChanged = _server != _base['server_id'];
    SwitchRow flag(String key, String title, String subtitle) =>
        SwitchRow(title, _flags[key] ?? false, (v) => setState(() => _flags[key] = v), subtitle: subtitle);
    return ListView(
      padding: const EdgeInsets.only(top: Space.x4, bottom: Space.x10),
      children: [
        if (swarm.isNotEmpty)
          const InlineNotice('This stack runs on a swarm. Change where it runs in Komodo', tone: NoticeTone.info)
        else ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.x4),
            child: ServerField(value: _server, onChanged: (v) => setState(() => _server = v)),
          ),
          if (serverChanged)
            const InlineNotice(
              'When you save, Komodo takes the stack down on its current server. Deploy it to start it on the new one',
            ),
        ],
        const SizedBox(height: Space.x3),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: FormText(
            controller: _project,
            label: 'Project name',
            helper: 'The compose project. Empty uses the stack name',
            icon: Ic.tag,
            mono: true,
            onChanged: _changed,
          ),
        ),
        if (source == StackSource.git && linked.isEmpty) ...[
          const SectionHeader('Git repo'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.x4),
            child: _GitFields(provider: _provider, repo: _repo, branch: _branch, paths: _paths, onChanged: _changed),
          ),
        ] else if (source == StackSource.git)
          const InlineNotice('The files come from a linked Komodo repo. Change it in Komodo', tone: NoticeTone.info)
        else if (source == StackSource.host) ...[
          const SectionHeader('Files on the server'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.x4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FormText(
                  controller: _runDir,
                  label: 'Run directory',
                  hint: '/srv/stacks/immich',
                  icon: Ic.folderSync,
                  mono: true,
                  onChanged: _changed,
                ),
                const SizedBox(height: Space.x3),
                FormText(
                  controller: _paths,
                  label: 'Compose files',
                  helper: 'Relative to the run directory, one per line. Empty uses compose.yaml',
                  icon: Ic.fileCode,
                  mono: true,
                  maxLines: 4,
                  onChanged: _changed,
                ),
              ],
            ),
          ),
        ],
        const SectionHeader('Deploying'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: SwitchesPanel(
            rows: [
              flag('auto_pull', 'Pull images first', 'Runs compose pull before each deploy'),
              flag('force_recreate', 'Recreate containers', 'Passes --force-recreate, even when nothing changed'),
              flag('destroy_before_deploy', 'Take down first', 'Runs compose down before compose up'),
            ],
          ),
        ),
        const SectionHeader('Updates and alerts'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: SwitchesPanel(
            rows: [
              flag('poll_for_updates', 'Check for image updates', 'Komodo looks for newer images on a schedule'),
              flag('auto_update', 'Update automatically', 'Redeploys services when newer images are found'),
              flag('send_alerts', 'Alert on state changes', 'Sends an alert when the stack goes up or down'),
            ],
          ),
        ),
      ],
    );
  }
}

/// A tab title with a dot while it has unsaved changes.
class _TabLabel extends StatelessWidget {
  const _TabLabel(this.text, {required this.changed});

  final String text;
  final bool changed;

  @override
  Widget build(BuildContext context) {
    return Tab(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text),
          if (changed) ...[
            const SizedBox(width: Space.x1 + 2),
            Semantics(
              label: 'unsaved',
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(shape: BoxShape.circle, color: context.palette.tones.warning),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
