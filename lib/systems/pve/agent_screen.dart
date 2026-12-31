import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/code_editor.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import '../ui/whereabouts.dart';
import 'models.dart';

/// What a VM says about itself from inside, through the QEMU guest agent,
/// and what can be done there with it.
class AgentScreen extends ConsumerWidget {
  const AgentScreen({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = '${guest.path}/agent', tpl = '/nodes/{node}/qemu/{vmid}/agent';
    final place = {'node': guest.node, 'vmid': '${guest.vmid}'};
    final access = watchAccess(ref, system);
    AsyncValue<dynamic> ask(String what) => watchGet(ref, system, '$base/$what');
    J one(String what) => J.of(J.of(ask(what).value)['result']);
    List<J> many(String what) => J.of(ask(what).value).objs('result');
    final info = ask('info');
    final steps = [
      AreaStep.open(
        'Run a command',
        Ic.squareTerminal,
        (s, p, _) => CommandScreen(system: s, guest: guest),
        when: (_) => access.can('POST', '$tpl/exec', place),
      ),
      AreaStep.open(
        'Open a file',
        Ic.fileText,
        (s, p, _) => GuestFileScreen(system: s, guest: guest),
        when: (_) => access.can('GET', '$tpl/file-read', place),
      ),
      const AreaStep(
        'Set a password',
        Ic.key,
        'POST',
        '/nodes/{node}/qemu/{vmid}/agent/set-user-password',
        plan: FormPlan(note: 'For a user inside the VM'),
        submit: 'Set',
      ),
      const AreaStep('Free unused space', Ic.scissors, 'POST', '/nodes/{node}/qemu/{vmid}/agent/fstrim'),
      AreaStep(
        'Freeze file systems',
        Ic.snowflake,
        'POST',
        '$tpl/fsfreeze-freeze',
        confirm: (_) => 'Everything that writes inside the VM hangs until you thaw it',
        destructive: true,
      ),
      AreaStep('Thaw file systems', Ic.sun, 'POST', '$tpl/fsfreeze-thaw'),
      AreaStep(
        'Shut down from inside',
        Ic.powerOff,
        'POST',
        '$tpl/shutdown',
        confirm: (_) => '${guest.name} shuts down',
      ),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Guest agent')),
      body: SystemBody(
        system: system,
        value: info,
        onRetry: () => refreshGet(ref, system, '$base/info'),
        builder: (context, _) {
          final os = one('get-osinfo'), host = one('get-host-name'), zone = one('get-timezone');
          final load = J.of(J.of(ask('get-load').value)['result']);
          return ListView(
            padding: pagePadding,
            children: [
              StepBar(
                system: system,
                place: place,
                item: const J({}),
                name: '',
                steps: [
                  for (final s in steps)
                    if (s.page != null ? (s.when?.call(const J({})) ?? true) : access.can(s.verb, s.path, place)) s,
                ],
              ),
              const SizedBox(height: Space.x4),
              FactsPanel([
                ('System', os.str('pretty-name', os.str('name'))),
                ('Kernel', os.str('kernel-release')),
                ('Host name', host.str('host-name')),
                ('Time zone', zone.str('zone')),
                if (load.has('load1m'))
                  ('Load', '${load.number('load1m')}, ${load.number('load5m')}, ${load.number('load15m')}'),
                ('Agent', J.of(J.of(info.value)['result']).str('version')),
              ]),
              const PageHeader('Addresses'),
              FactsPanel([
                for (final n in many('network-get-interfaces'))
                  (
                    n.str('name'),
                    [
                      n.str('hardware-address'),
                      for (final a in n.objs('ip-addresses')) '${a.str('ip-address')}/${a.str('prefix')}',
                    ].where((t) => t.isNotEmpty).join('\n'),
                  ),
              ]),
              const PageHeader('File systems'),
              for (final f in many('get-fsinfo'))
                if (f.number('total-bytes') > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: Panel(
                      child: MetricBar(
                        label: f.str('mountpoint'),
                        percent: f.number('used-bytes') / f.number('total-bytes') * 100,
                        detail: '${Fmt.bytes(f.number('used-bytes'))} of ${Fmt.bytes(f.number('total-bytes'))}',
                        metric: Metric.disk,
                      ),
                    ),
                  ),
              if (many('get-users') case final users when users.isNotEmpty) ...[
                const PageHeader('Signed in now'),
                FactsPanel([
                  for (final u in users) (u.str('user'), Fmt.dateTime((u.number('login-time') * 1000).toInt())),
                ]),
              ],
              if (many('get-disks') case final disks when disks.isNotEmpty) ...[
                const PageHeader('Disks as the VM sees them'),
                FactsPanel([
                  for (final d in disks)
                    if (!flag(d, 'partition'))
                      (d.str('name'), dots([d.str('alias'), d.obj('address').str('bus-type')])),
                ]),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// The server hands over each byte of UTF-8 text as a character of its own.
String agentText(String s) {
  if (s.codeUnits.every((c) => c < 0x80) || s.codeUnits.any((c) => c > 0xff)) return s;
  return utf8.decode(latin1.encode(s), allowMalformed: true);
}

/// Runs commands inside a VM without a login. Each one starts fresh, so a
/// `cd` doesn't last, which the screen says.
class CommandScreen extends ConsumerStatefulWidget {
  const CommandScreen({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  ConsumerState<CommandScreen> createState() => _CommandScreenState();
}

class _CommandScreenState extends ConsumerState<CommandScreen> {
  final _text = TextEditingController();
  final _out = <(String, String, int?)>[];
  bool _busy = false;
  bool? _windows;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final line = _text.text.trim();
    if (line.isEmpty || _busy) return;
    setState(() => _busy = true);
    var out = '';
    int? code;
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final base = '${widget.guest.path}/agent';
      _windows ??= J
          .of(J.of(await client.get('$base/get-osinfo'))['result'])
          .str('id')
          .toLowerCase()
          .contains('mswindows');
      final started = J.of(
        await client.post(
          '$base/exec',
          body: {
            'command': _windows! ? ['powershell', '-NoProfile', '-Command', line] : ['/bin/sh', '-c', line],
          },
        ),
      );
      final pid = started.integer('pid');
      for (var tries = 0; mounted; tries++) {
        await Future<void>.delayed(Duration(milliseconds: tries < 2 ? 300 : (tries < 5 ? 700 : 2000)));
        final J s;
        try {
          // The first answer that says it ended is also the last.
          s = J.of(await client.get('$base/exec-status', query: {'pid': pid}));
        } on ServerException catch (e) {
          if (e.message.contains('timeout')) continue;
          rethrow;
        }
        if (flag(s, 'exited')) {
          out = [s.str('out-data'), s.str('err-data')].where((t) => t.isNotEmpty).map(agentText).join('\n');
          if (flag(s, 'out-truncated') || flag(s, 'err-truncated')) out += '\n[cut, there was more]';
          code = s.intOrNull('exitcode');
          break;
        }
      }
      _text.clear();
    } on SystemException catch (e) {
      out = e.message;
      code = -1;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _out.add((line, out.trimRight(), code));
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: Text('Commands in ${widget.guest.name}')),
      body: Column(
        children: [
          Expanded(
            child: _out.isEmpty
                ? const EmptyState(
                    icon: Ic.squareTerminal,
                    title: 'Runs inside the VM, as its system user',
                    message:
                        'Each command starts on its own, so use && to join steps. What needs answers belongs in the terminal',
                  )
                : SelectionArea(
                    child: ListView(
                      reverse: true,
                      padding: pagePadding,
                      children: [
                        for (final (line, out, code) in _out.reversed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: Space.x4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text('> $line', style: monoStyle(context, size: 12.5, color: p.textSecondary)),
                                if (out.isNotEmpty) Text(out, style: monoStyle(context, size: 12)),
                                if (code != 0)
                                  Text(
                                    code == null ? 'Ended without a code' : 'Ended with $code',
                                    style: context.text.bodySmall!.copyWith(color: p.tones.danger),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          PromptBar(controller: _text, busy: _busy, hint: 'Command', onSend: () => unawaited(_run())),
        ],
      ),
    );
  }
}

/// One line of text to send, at the foot of a screen.
class PromptBar extends StatelessWidget {
  const PromptBar({super.key, required this.controller, required this.busy, required this.hint, required this.onSend});

  final TextEditingController controller;
  final bool busy;
  final String hint;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x2, Space.x2),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.send,
              style: monoStyle(context, size: 13.5),
              onSubmitted: (_) => onSend(),
              decoration: InputDecoration(hintText: hint, isDense: true),
            ),
          ),
          IconButton(
            tooltip: 'Run',
            onPressed: busy ? null : onSend,
            icon: busy
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 1.5))
                : const Icon(Ic.cornerDownLeft, size: 20),
          ),
        ],
      ),
    ),
  );
}

/// Opens one text file inside a VM, and saves it back.
class GuestFileScreen extends ConsumerStatefulWidget {
  const GuestFileScreen({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  ConsumerState<GuestFileScreen> createState() => _GuestFileScreenState();
}

class _GuestFileScreenState extends ConsumerState<GuestFileScreen> {
  /// More than this the server doesn't take in one go.
  static const _most = 45 * 1024;

  final _path = TextEditingController(text: '/etc/hosts');
  final _text = TextEditingController();
  String? _open;
  String _saved = '';
  bool _busy = false;
  bool _cut = false;

  @override
  void dispose() {
    _path.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final path = _path.text.trim();
      final j = J.of(await client.get('${widget.guest.path}/agent/file-read', query: {'file': path}));
      if (!mounted) return;
      setState(() {
        _open = path;
        _saved = agentText(j.str('content'));
        _cut = flag(j, 'truncated');
        _text.text = _saved;
      });
    } on SystemException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final bytes = utf8.encode(_text.text);
    if (bytes.length > _most) {
      showMessage(
        context,
        'Only files up to ${Fmt.bytes(_most)} can be saved this way. Use the terminal for larger ones',
      );
      return;
    }
    setState(() => _busy = true);
    final text = _text.text;
    final ok = await runCall(
      context,
      system: widget.system,
      verb: 'POST',
      path: '${widget.guest.path}/agent/file-write',
      label: 'Save $_open',
      confirm: 'The file inside ${widget.guest.name} is replaced with this text',
      // Our own base64, because the server only takes plain ASCII as text.
      values: {'file': _open, 'content': base64.encode(utf8.encode(text)), 'encode': false},
      done: 'Saved',
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _saved = text;
    });
  }

  @override
  Widget build(BuildContext context) {
    final dirty = _open != null && _text.text != _saved;
    return UnsavedChangesGuard(
      dirty: dirty,
      child: Scaffold(
        appBar: AppBar(title: Text(_open?.split('/').last ?? 'Open a file')),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x2),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _path,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: monoStyle(context, size: 13),
                      onSubmitted: (_) => unawaited(_load()),
                      decoration: const InputDecoration(labelText: 'Path in the VM', isDense: true),
                    ),
                  ),
                  const SizedBox(width: Space.x2),
                  OutlinedButton(
                    onPressed: _busy ? null : () => unawaited(_load()),
                    child: Text(_open == null ? 'Open' : 'Open again'),
                  ),
                ],
              ),
            ),
            if (_cut) const InlineNotice('This file is too large to show whole, so it can’t be saved from here'),
            Expanded(
              child: _open == null
                  ? const SizedBox.shrink()
                  : SingleChildScrollView(
                      child: CodeEditor(inset: false, controller: _text, onChanged: (_) => setState(() {})),
                    ),
            ),
          ],
        ),
        bottomNavigationBar: _open == null || _cut
            ? null
            : EditorBar(dirty: dirty, busy: _busy, primaryLabel: 'Save', onPrimary: dirty ? _save : null),
      ),
    );
  }
}

/// The prompt of QEMU itself, for what no page has.
class MonitorScreen extends ConsumerStatefulWidget {
  const MonitorScreen({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  ConsumerState<MonitorScreen> createState() => _MonitorScreenState();
}

class _MonitorScreenState extends ConsumerState<MonitorScreen> {
  final _text = TextEditingController();
  final _out = <(String, String)>[];
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run([String? command]) async {
    final line = command ?? _text.text.trim();
    if (line.isEmpty || _busy) return;
    if (!line.startsWith('info') && !line.startsWith('help')) {
      final ok = await confirmAction(
        context,
        title: 'Run “$line”?',
        message: 'Monitor commands act on the running VM at once, and some of them crash it',
        confirmLabel: 'Run',
        destructive: true,
        where: whereLine(context, widget.system),
      );
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    String out;
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      out = '${await client.post('${widget.guest.path}/monitor', body: {'command': line})}';
      _text.clear();
    } on SystemException catch (e) {
      out = e.message;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _out.add((line, out.trimRight()));
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const Text('QEMU monitor')),
      body: Column(
        children: [
          Expanded(
            child: SelectionArea(
              child: ListView(
                reverse: true,
                padding: pagePadding,
                children: [
                  if (_out.isEmpty)
                    Wrap(
                      spacing: Space.x2,
                      runSpacing: Space.x2,
                      children: [
                        for (final c in const [
                          'help',
                          'info status',
                          'info block',
                          'info network',
                          'info balloon',
                          'info vnc',
                        ])
                          ActionChip(label: Text(c), onPressed: () => unawaited(_run(c))),
                      ],
                    ),
                  for (final (line, out) in _out.reversed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('> $line', style: monoStyle(context, size: 12.5, color: p.textSecondary)),
                          Text(out, style: monoStyle(context, size: 11.5)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          PromptBar(controller: _text, busy: _busy, hint: 'info block', onSend: () => unawaited(_run())),
        ],
      ),
    );
  }
}
