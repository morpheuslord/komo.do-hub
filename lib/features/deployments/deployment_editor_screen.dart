import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/edits.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/actions.dart';
import '../../state/data.dart';
import '../../state/session.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/code_editor.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/surfaces.dart';

/// Docker's restart policies, as Komodo names them.
const _restartModes = [
  ('no', 'Don’t restart'),
  ('on-failure', 'On failure'),
  ('always', 'Always'),
  ('unless-stopped', 'Unless stopped'),
];

/// Creates a deployment when [id] is null, and edits one otherwise.
///
/// Sends `CreateDeployment {name, config}` or `UpdateDeployment {id, config}`
/// with only the changed fields, in Komodo's text formats: one
/// `host:container` mapping per line for ports and volumes, and one
/// `KEY=value` per line for the environment.
class DeploymentEditorScreen extends ConsumerStatefulWidget {
  const DeploymentEditorScreen({super.key, this.id});

  final String? id;

  @override
  ConsumerState<DeploymentEditorScreen> createState() => _DeploymentEditorScreenState();
}

class _DeploymentEditorScreenState extends ConsumerState<DeploymentEditorScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _image = TextEditingController();
  final _network = TextEditingController(text: 'host');
  final _ports = TextEditingController();
  final _volumes = TextEditingController();
  final _env = TextEditingController();
  final _command = TextEditingController();
  String _server = '';
  String _restart = 'no';
  bool _deploy = false;
  bool _busy = false;
  bool _done = false;

  late AsyncValue<J> _value = widget.id == null ? const AsyncData(J({})) : const AsyncLoading();
  Map<String, Object?> _base = const {};

  bool get _creating => widget.id == null;

  @override
  void initState() {
    super.initState();
    if (_creating) {
      _base = _current();
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _image, _network, _ports, _volumes, _env, _command]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _value = const AsyncLoading());
    try {
      final res = J.of(await ref.read(clientProvider).read('GetDeployment', {'deployment': widget.id}));
      if (!mounted) return;
      _fill(res.obj('config'));
      setState(() => _value = AsyncData(res));
    } catch (e, st) {
      if (mounted) setState(() => _value = AsyncError(e, st));
    }
  }

  void _fill(J config) {
    final f = deploymentFields(config);
    _base = f;
    _server = f['server_id']! as String;
    _image.text = (f['image'] as String?) ?? '';
    _network.text = f['network']! as String;
    _restart = f['restart']! as String;
    _ports.text = f['ports']! as String;
    _volumes.text = f['volumes']! as String;
    _env.text = f['environment']! as String;
    _command.text = f['command']! as String;
  }

  J get _config => _value.value?.obj('config') ?? const J({});
  String? get _buildId => _creating ? null : deploymentBuildId(_config);
  String get _swarm => _config.str('swarm_id');
  String get _title => _value.value?.str('name') ?? 'deployment';

  Map<String, Object?> _current() => {
    'server_id': _server,
    'image': _buildId != null ? null : _image.text.trim(),
    'network': _network.text.trim().isEmpty ? 'host' : _network.text.trim(),
    'restart': _restart,
    'ports': _ports.text,
    'volumes': _volumes.text,
    'environment': _env.text,
    'command': _command.text.trim(),
  };

  Map<String, dynamic> get _changes => _value.hasValue ? deploymentChanges(_base, _current()) : const {};

  bool get _dirty => !_done && (_changes.isNotEmpty || (_creating && _name.text.trim().isNotEmpty));

  void _changed([Object? _]) => setState(() {});

  Future<void> _create() async {
    final valid = _form.currentState?.validate() ?? false;
    if (!valid) return;
    final name = _name.text.trim();
    final config = {..._changes, 'server_id': _server, 'image': imageConfig(_image.text)};
    setState(() => _busy = true);
    final res = await runWrite<dynamic>(
      context,
      label: 'Create $name',
      run: (c) => c.write('CreateDeployment', {'name': name, 'config': config}),
      done: _deploy ? null : 'Created $name',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (res == null) return;
    final id = createdId(res);
    setState(() => _done = true);
    if (id.isEmpty) {
      context.pop();
      return;
    }
    if (_deploy) {
      unawaited(runExecution(context, Execution(type: 'Deploy', params: {'deployment': id}, label: 'Deploy $name')));
    }
    context.pushReplacement(Routes.deployment(id));
  }

  Future<void> _save({required bool deploy}) async {
    final changes = _changes;
    if (changes.isEmpty) return;
    if (!(_form.currentState?.validate() ?? false)) return;
    final name = _title;
    if (deploy) {
      final ok = await confirmAction(
        context,
        title: 'Save and deploy $name?',
        message:
            'Saves your changes, then pulls the image and recreates the container of $name. It’s briefly unavailable',
        confirmLabel: 'Save and deploy',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    final res = await runWrite<dynamic>(
      context,
      label: 'Save $name',
      run: (c) => c.write('UpdateDeployment', {'id': widget.id, 'config': changes}),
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
        runExecution(context, Execution(type: 'Deploy', params: {'deployment': widget.id}, label: 'Deploy $name')),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bar = !_value.hasValue
        ? null
        : _creating
        ? EditorBar(
            dirty: _dirty,
            busy: _busy,
            status: 'Saved to Komodo when you create it',
            primaryLabel: _deploy ? 'Create and deploy' : 'Create deployment',
            onPrimary: _create,
          )
        : EditorBar(
            dirty: _dirty,
            busy: _busy,
            secondaryLabel: 'Save',
            onSecondary: _dirty ? () => _save(deploy: false) : null,
            primaryLabel: 'Save and deploy',
            onPrimary: _dirty ? () => _save(deploy: true) : null,
          );
    return UnsavedChangesGuard(
      dirty: _dirty,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _creating ? 'New deployment' : (_value.hasValue ? 'Edit $_title' : 'Edit deployment'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        bottomNavigationBar: bar,
        body: AsyncBody<J>(
          value: _value,
          onRetry: _load,
          builder: (context, _, _) => Form(key: _form, child: _fields(context)),
        ),
      ),
    );
  }

  Widget _fields(BuildContext context) {
    final p = context.palette;
    final buildId = _buildId;
    final names = ref.watch(resourceNamesProvider);
    final hostNetwork = (_network.text.trim().isEmpty ? 'host' : _network.text.trim()) == 'host';
    final serverChanged = !_creating && _server != _base['server_id'];
    Widget pad(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.x4),
      child: child,
    );
    Widget hint(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x3),
      child: Text(text, style: context.text.bodySmall!.copyWith(color: p.textSecondary)),
    );
    return ListView(
      padding: const EdgeInsets.only(top: Space.x2, bottom: Space.x10),
      children: [
        if (_creating) ...[
          pad(
            FormText(
              controller: _name,
              label: 'Name',
              hint: 'uptime-kuma',
              icon: Ic.rocket,
              onChanged: _changed,
              validator: (v) => (v ?? '').trim().isEmpty ? 'Give the deployment a name' : null,
            ),
          ),
          const SizedBox(height: Space.x3),
        ],
        if (_swarm.isNotEmpty)
          const InlineNotice('This deployment runs on a swarm. Change where it runs in Komodo', tone: NoticeTone.info)
        else
          pad(ServerField(value: _server, onChanged: (v) => setState(() => _server = v))),
        if (serverChanged)
          const InlineNotice(
            'When you save, Komodo removes the container from its current server. Deploy to start it on the new one',
          ),
        const SizedBox(height: Space.x3),
        if (buildId != null)
          InlineNotice(
            'This deployment runs the Komodo build ${names[buildId] ?? buildId}. Change which build in Komodo',
            tone: NoticeTone.info,
          )
        else
          pad(
            FormText(
              controller: _image,
              label: 'Image',
              hint: 'louislam/uptime-kuma:2',
              icon: Ic.box,
              mono: true,
              onChanged: _changed,
              validator: (v) => (v ?? '').trim().isEmpty ? 'Name the image to run' : null,
            ),
          ),
        const SectionHeader('Container'),
        pad(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FormText(
                controller: _network,
                label: 'Network',
                helper: 'host shares the server’s network. Use bridge or a named network to map ports',
                icon: Ic.network,
                mono: true,
                onChanged: _changed,
              ),
              const SizedBox(height: Space.x3),
              DropdownButtonFormField<String>(
                initialValue: _restartModes.any((m) => m.$1 == _restart) ? _restart : null,
                isExpanded: true,
                icon: const Icon(Ic.chevronDown, size: 18),
                items: [for (final (v, label) in _restartModes) DropdownMenuItem(value: v, child: Text(label))],
                onChanged: (v) => setState(() => _restart = v ?? 'no'),
                decoration: const InputDecoration(labelText: 'Restart', prefixIcon: Icon(Ic.rotateCw, size: 18)),
              ),
              const SizedBox(height: Space.x3),
              FormText(
                controller: _command,
                label: 'Command (optional)',
                helper: 'Added after the image in docker run',
                icon: Ic.terminal,
                mono: true,
                onChanged: _changed,
              ),
            ],
          ),
        ),
        const SectionHeader('Ports'),
        hint('One host:container mapping per line, like 8080:80'),
        CodeEditor(
          controller: _ports,
          minLines: 3,
          hint: '8080:80',
          semanticLabel: 'Ports',
          onChanged: _changed,
          problems: [
            ...keyValueProblems(_ports.text, what: 'host:container'),
            if (hostNetwork && _ports.text.trim().isNotEmpty) 'Ports are ignored on the host network',
          ],
        ),
        const SectionHeader('Volumes'),
        hint('One host:container path per line, like /srv/kuma:/app/data'),
        CodeEditor(
          controller: _volumes,
          minLines: 3,
          hint: '/srv/kuma:/app/data',
          semanticLabel: 'Volumes',
          onChanged: _changed,
          problems: keyValueProblems(_volumes.text, what: 'host:container'),
        ),
        const SectionHeader('Environment'),
        hint('One KEY=value per line, passed into the container'),
        CodeEditor(
          controller: _env,
          minLines: 4,
          hint: 'TZ=Asia/Kolkata',
          semanticLabel: 'Environment',
          onChanged: _changed,
          problems: keyValueProblems(_env.text),
        ),
        if (_creating) ...[
          const SectionHeader('After creating'),
          pad(
            SwitchesPanel(
              rows: [
                SwitchRow(
                  'Deploy now',
                  _deploy,
                  (v) => setState(() => _deploy = v),
                  subtitle: 'Pulls the image and starts the container once the deployment is created',
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
