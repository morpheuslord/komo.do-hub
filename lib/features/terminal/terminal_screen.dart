import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xterm/xterm.dart';

import '../../core/api/api_exception.dart';
import '../../core/api/credentials.dart';
import '../../core/api/sockets.dart';
import '../../core/api/terminals.dart';
import '../../state/session.dart';
import '../../ui/icons.dart';
import '../../ui/terminal/key_bar.dart';
import '../../ui/terminal/keys.dart';
import '../../ui/terminal/live_terminal.dart';
import '../../ui/terminal/terminal_theme.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import 'bounded_terminal.dart';

/// A shell on a server, container, stack service or deployment.
///
/// With an api key or a password sign-in it is a live terminal over Komodo's
/// websocket. A signing key can't log a websocket in, so it runs one command
/// at a time over `/terminal/execute` instead.
///
/// Nothing typed or shown here is ever logged.
class TerminalScreen extends ConsumerWidget {
  const TerminalScreen({super.key, required this.target});

  final TerminalTarget target;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final credentials = ref.watch(clientProvider).credentials;
    return switch (credentials) {
      SigningKeyCredentials() => _CommandTerminal(target: target),
      ApiKeyCredentials() || JwtCredentials() => _LiveTerminal(target: target),
    };
  }
}

const _minFont = 9.0;
const _maxFont = 20.0;
const _defaultFont = 13.0;

String _kindOf(TerminalTarget t) => switch (t) {
  ServerTerminal() => 'Server',
  ContainerTerminal() => 'Container',
  StackTerminal() => 'Stack service',
  DeploymentTerminal() => 'Deployment',
};

/// Title with the kind of target below it.
class _Title extends StatelessWidget {
  const _Title(this.target);

  final TerminalTarget target;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(target.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        Text(_kindOf(target), style: context.text.bodySmall),
      ],
    );
  }
}

List<Widget> _fontActions(double size, ValueChanged<double> set) => [
  IconButton(
    tooltip: 'Smaller text',
    icon: const Icon(Ic.zoomOut, size: 20),
    onPressed: size <= _minFont ? null : () => set(size - 1),
  ),
  IconButton(
    tooltip: 'Larger text',
    icon: const Icon(Ic.zoomIn, size: 20),
    onPressed: size >= _maxFont ? null : () => set(size + 1),
  ),
];

// ---------------------------------------------------------------------------
// Live terminal
// ---------------------------------------------------------------------------

enum _Link { listing, picking, connecting, connected, closed }

class _LiveTerminal extends ConsumerStatefulWidget {
  const _LiveTerminal({required this.target});

  final TerminalTarget target;

  @override
  ConsumerState<_LiveTerminal> createState() => _LiveTerminalState();
}

class _LiveTerminalState extends ConsumerState<_LiveTerminal> {
  final _terminal = BoundedTerminal(
    maxLines: 5000,
    platform: TerminalTargetPlatform.android,
    inputHandler: const AppInputHandler(),
  );
  final _controller = TerminalController();
  final _focus = FocusNode(debugLabel: 'terminal');

  TerminalSocket? _socket;
  StreamSubscription<String>? _output;
  _Link _link = _Link.listing;

  /// The server-side terminal this screen attaches to. Null until one is
  /// found or created.
  String? _name;
  List<RemoteTerminal> _found = const [];
  Object? _error;
  double _fontSize = _defaultFont;
  final _latches = Latches();

  /// Bumped on every connect and on dispose, so a late answer from an older
  /// attempt is dropped.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _terminal.onOutput = _onOutput;
    _terminal.onResize = (cols, rows, _, _) => _socket?.resize(rows, cols);
    _controller.addListener(_onSelection);
    unawaited(_connect());
  }

  @override
  void dispose() {
    _generation++;
    unawaited(_output?.cancel());
    unawaited(_socket?.close());
    _output = null;
    _socket = null;
    _controller
      ..removeListener(_onSelection)
      ..dispose();
    _focus.dispose();
    _latches.dispose();
    super.dispose();
  }

  /// Rebuilds the app bar so the copy button says what it copies.
  void _onSelection() {
    if (mounted) setState(() {});
  }

  Future<void> _teardown() async {
    final sub = _output;
    final socket = _socket;
    _output = null;
    _socket = null;
    await sub?.cancel();
    await socket?.close();
  }

  Future<void> _connect() async {
    final gen = ++_generation;
    await _teardown();
    if (!mounted || gen != _generation) return;

    final profile = ref.read(activeProfileProvider);
    if (profile == null) {
      setState(() => _link = _Link.closed);
      return;
    }
    final client = ref.read(clientProvider);

    // Komodo only attaches to a terminal that already runs on the server,
    // so look first. One is used as is; none or several ask the person.
    var name = _name;
    if (name == null) {
      setState(() {
        _link = _Link.listing;
        _error = null;
      });
      try {
        final found = await client.listTerminals(widget.target);
        if (!mounted || gen != _generation) return;
        if (found.length == 1) {
          name = _name = found.single.name;
        } else {
          setState(() {
            _found = found;
            _link = _Link.picking;
          });
          return;
        }
      } catch (e) {
        if (!mounted || gen != _generation) return;
        setState(() {
          _link = _Link.closed;
          _error = e;
        });
        return;
      }
    }

    setState(() {
      _link = _Link.connecting;
      _error = null;
    });
    try {
      final socket = await client.withCredentials(
        (c) => TerminalSocket.open(profile: profile, credentials: c, target: widget.target, terminal: name),
      );
      if (!mounted || gen != _generation) {
        await socket.close();
        return;
      }
      _socket = socket;
      _output = socket.output
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(
            _terminal.write,
            onDone: () => _closed(gen),
            onError: (Object e) => _closed(gen, e),
            cancelOnError: true,
          );
      socket.resize(_terminal.viewHeight, _terminal.viewWidth);
      setState(() => _link = _Link.connected);
      _focus.requestFocus();
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _link = _Link.closed;
        _error = e;
      });
    }
  }

  void _closed(int gen, [Object? error]) {
    if (!mounted || gen != _generation) return;
    _socket = null;
    _output = null;
    if (error is TerminalMissingException) {
      // Closed on the server since it was listed: look again.
      _name = null;
      unawaited(_connect());
      return;
    }
    setState(() {
      _link = _Link.closed;
      _error = error;
    });
    _latches.clear();
  }

  void _open(String name) {
    _name = name;
    unawaited(_connect());
  }

  /// Back to the list of the target's terminals.
  void _switch() {
    _name = null;
    unawaited(_connect());
  }

  Future<void> _create(String name, String command) async {
    final created = await ref.read(clientProvider).createTerminal(widget.target, name: name, command: command);
    if (!mounted) return;
    _open(created.name.isEmpty ? name : created.name);
  }

  /// Everything the terminal sends to the shell passes here, so that Ctrl
  /// or Alt held on the key bar applies to what the keyboard types.
  void _onOutput(String data) => _socket?.input(_latches.apply(data));

  void _sendKey(TerminalKey key) {
    final text = keySequence(
      key,
      shift: _latches.on(Modifier.shift),
      alt: _latches.on(Modifier.alt),
      ctrl: _latches.on(Modifier.ctrl),
      app: _terminal.cursorKeysMode,
    );
    _latches.used();
    if (text != null) _socket?.input(text);
  }

  /// A key of the bar that holds a whole sequence is sent as it is.
  void _sendText(String text) =>
      _socket?.input(text.length > 1 || text.codeUnitAt(0) < 32 ? text : _latches.apply(text));

  Future<void> _action(String action) =>
      action == 'paste' ? pasteInto(context, _terminal) : SystemChannels.textInput.invokeMethod<void>('TextInput.hide');

  void _copy() {
    final selection = _controller.selection;
    final text = selection == null ? _terminal.buffer.getText() : _terminal.buffer.getText(selection);
    copyToClipboard(context, text.trimRight(), what: selection == null ? 'Terminal text' : 'Selection');
    _controller.clearSelection();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final connected = _link == _Link.connected;
    return Scaffold(
      appBar: AppBar(
        title: _Title(widget.target),
        actions: [
          IconButton(
            tooltip: _controller.selection == null ? 'Copy all' : 'Copy selection',
            icon: const Icon(Ic.copy, size: 20),
            onPressed: _copy,
          ),
          if (_link != _Link.picking && _link != _Link.listing)
            IconButton(tooltip: 'Terminals', icon: const Icon(Ic.squareTerminal, size: 20), onPressed: _switch),
          ..._fontActions(_fontSize, (v) => setState(() => _fontSize = v)),
          const SizedBox(width: Space.x1),
        ],
      ),
      body: Column(
        children: [
          _StatusStrip(link: _link, error: _error, name: _name, onReconnect: _connect),
          Divider(height: 1, color: p.hairline),
          if (_link == _Link.listing)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (_link == _Link.picking)
            Expanded(
              child: _TerminalPicker(target: widget.target, found: _found, onOpen: _open, onCreate: _create),
            )
          else ...[
            Expanded(
              child: TerminalView(
                _terminal,
                controller: _controller,
                focusNode: _focus,
                autofocus: true,
                theme: terminalTheme(p),
                textStyle: TerminalStyle(fontFamily: Fonts.mono, fontSize: _fontSize),
                padding: const EdgeInsets.all(Space.x2),
                keyboardAppearance: p.isDark ? Brightness.dark : Brightness.light,
                readOnly: !connected,
              ),
            ),
            Divider(height: 1, color: p.hairline),
            KeyBar(
              enabled: connected,
              latches: _latches,
              onKey: _sendKey,
              onText: _sendText,
              onAction: (a) => unawaited(_action(a)),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusStrip extends StatelessWidget {
  const _StatusStrip({required this.link, required this.error, required this.onReconnect, this.name});

  final _Link link;
  final Object? error;
  final String? name;
  final VoidCallback onReconnect;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final described = error == null ? null : describeError(error!);
    final (tone, label) = switch (link) {
      _Link.listing => (Tone.busy, 'Looking for terminals'),
      _Link.picking => (Tone.idle, 'Choose a terminal'),
      _Link.connecting => (Tone.busy, name == null ? 'Connecting' : 'Connecting to $name'),
      _Link.connected => (Tone.success, name == null ? 'Connected' : 'Connected to $name'),
      _Link.closed => described == null ? (Tone.idle, 'Closed') : (Tone.danger, described.$1),
    };
    final detail = link == _Link.closed ? described?.$2 : null;
    return Semantics(
      liveRegion: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.x4, Space.x1, Space.x2, Space.x1),
          child: Row(
            children: [
              StatusDot(tone),
              const SizedBox(width: Space.x2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: context.text.labelMedium!.copyWith(
                        color: tone == Tone.danger ? toneColor(context, tone) : p.textSecondary,
                      ),
                    ),
                    if (detail != null)
                      Text(detail, style: context.text.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              if (link == _Link.closed)
                TextButton.icon(
                  onPressed: onReconnect,
                  icon: const Icon(Ic.rotateCw, size: 16),
                  label: const Text('Reconnect'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Command mode, for signing keys
// ---------------------------------------------------------------------------

enum _LineKind { command, output, ok, failed, note }

class _Line {
  const _Line(this.text, this.kind);
  final String text;
  final _LineKind kind;
}

/// Colour, cursor and title escapes, which a plain text view can't show.
final _ansi = RegExp(r'\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[@-Z\\-_])');

class _CommandTerminal extends ConsumerStatefulWidget {
  const _CommandTerminal({required this.target});

  final TerminalTarget target;

  @override
  ConsumerState<_CommandTerminal> createState() => _CommandTerminalState();
}

class _CommandTerminalState extends ConsumerState<_CommandTerminal> {
  static const _maxLines = 5000;

  final _lines = <_Line>[];
  final _input = TextEditingController();
  final _focus = FocusNode(debugLabel: 'command');
  final _scroll = ScrollController();
  StreamSubscription<String>? _run;
  String? _exitCode;
  double _fontSize = 12.5;

  bool get _running => _run != null;

  @override
  void dispose() {
    unawaited(_run?.cancel());
    _run = null;
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _add(_Line line) {
    if (!mounted) return;
    final atEnd = !_scroll.hasClients || _scroll.position.pixels >= _scroll.position.maxScrollExtent - 48;
    setState(() {
      _lines.add(line);
      if (_lines.length > _maxLines) _lines.removeRange(0, _lines.length - _maxLines);
    });
    if (atEnd) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    }
  }

  void _submit() {
    final command = _input.text.trim();
    if (command.isEmpty || _running) return;
    _input.clear();
    _exitCode = null;
    _add(_Line(command, _LineKind.command));
    final client = ref.read(clientProvider);
    final stream = client.executeTerminal({
      'target': widget.target.toJson(),
      'command': command,
      'init': <String, dynamic>{},
    }, onExit: (code) => _exitCode = code);
    setState(() {
      _run = stream.listen(
        (line) => _add(_Line(line.replaceAll(_ansi, ''), _LineKind.output)),
        onError: (Object e) {
          final (title, message) = describeError(e);
          _finish(_Line('$title: $message', _LineKind.failed));
        },
        onDone: () {
          final code = _exitCode?.trim() ?? '';
          _finish(switch (code) {
            '' => const _Line('Finished without an exit code', _LineKind.note),
            '0' => const _Line('exit code 0', _LineKind.ok),
            _ => _Line('exit code $code', _LineKind.failed),
          });
        },
        cancelOnError: true,
      );
    });
  }

  void _finish(_Line line) {
    if (!mounted) return;
    setState(() => _run = null);
    _add(line);
    _focus.requestFocus();
  }

  Future<void> _stop() async {
    final run = _run;
    if (run == null) return;
    setState(() => _run = null);
    await run.cancel();
    _add(const _Line('Stopped', _LineKind.note));
  }

  String get _allText => _lines.map((l) => l.kind == _LineKind.command ? '\$ ${l.text}' : l.text).join('\n');

  void _reuse(String text) {
    _input.text = text;
    _input.selection = TextSelection.collapsed(offset: text.length);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(
        title: _Title(widget.target),
        actions: [
          IconButton(
            tooltip: 'Copy all',
            icon: const Icon(Ic.copy, size: 20),
            onPressed: _lines.isEmpty ? null : () => copyToClipboard(context, _allText, what: 'Output'),
          ),
          ..._fontActions(_fontSize, (v) => setState(() => _fontSize = v)),
          const SizedBox(width: Space.x1),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x2),
            child: Row(
              children: [
                Icon(Ic.info, size: 14, color: p.textMuted),
                const SizedBox(width: Space.x2),
                Expanded(
                  child: Text(
                    'A signing key runs one command at a time. Sign in with an api key for a live shell',
                    style: context.text.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: p.hairline),
          Expanded(
            child: _lines.isEmpty
                ? const EmptyState(
                    icon: Ic.squareTerminal,
                    title: 'No output yet',
                    message: 'Type a command below to run it',
                  )
                : SelectionArea(
                    child: ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.all(Space.x3),
                      itemCount: _lines.length,
                      itemBuilder: (context, i) =>
                          _LineView(line: _lines[i], fontSize: _fontSize, onReuse: _running ? null : _reuse),
                    ),
                  ),
          ),
          if (_running)
            LinearProgressIndicator(minHeight: 1, backgroundColor: p.hairline)
          else
            Divider(height: 1, color: p.hairline),
          Material(
            color: p.surface,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Space.x3, Space.x2, Space.x2, Space.x2),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _input,
                        focusNode: _focus,
                        autofocus: true,
                        enabled: !_running,
                        autocorrect: false,
                        enableSuggestions: false,
                        keyboardType: TextInputType.visiblePassword,
                        textInputAction: TextInputAction.send,
                        style: mono(context),
                        onSubmitted: (_) => _submit(),
                        decoration: InputDecoration(
                          hintText: _running ? 'Running' : 'Command',
                          prefixIcon: Padding(
                            padding: const EdgeInsets.only(left: Space.x3, right: Space.x2),
                            child: Text('\$', style: mono(context, color: p.textMuted)),
                          ),
                          prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
                          contentPadding: const EdgeInsets.symmetric(horizontal: Space.x3, vertical: Space.x3),
                        ),
                      ),
                    ),
                    const SizedBox(width: Space.x1),
                    if (_running)
                      IconButton(
                        tooltip: 'Stop',
                        icon: Icon(Ic.square, size: 18, color: p.tones.danger),
                        onPressed: _stop,
                      )
                    else
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _input,
                        builder: (context, value, _) => IconButton(
                          tooltip: 'Run',
                          icon: const Icon(Ic.cornerDownLeft, size: 18),
                          onPressed: value.text.trim().isEmpty ? null : _submit,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LineView extends StatelessWidget {
  const _LineView({required this.line, required this.fontSize, required this.onReuse});

  final _Line line;
  final double fontSize;

  /// Puts a past command back in the field, on a tap.
  final void Function(String text)? onReuse;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    switch (line.kind) {
      case _LineKind.command:
        return Padding(
          padding: const EdgeInsets.only(top: Space.x2, bottom: 2),
          child: GestureDetector(
            onTap: onReuse == null ? null : () => onReuse!(line.text),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '\$ ',
                    style: mono(context, size: fontSize, color: p.textMuted),
                  ),
                  TextSpan(
                    text: line.text,
                    style: mono(context, size: fontSize, weight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
        );
      case _LineKind.output:
        return Text(line.text, style: mono(context, size: fontSize));
      case _LineKind.ok:
      case _LineKind.failed:
      case _LineKind.note:
        final color = line.kind == _LineKind.failed ? p.tones.danger : p.textMuted;
        return Padding(
          padding: const EdgeInsets.only(top: 2, bottom: Space.x1),
          child: Text(
            line.text,
            style: mono(context, size: fontSize - 1, color: color),
          ),
        );
    }
  }
}

/// Lists the target's terminals to open, and creates a new one. With none
/// on the server yet, the form to create one is all it shows.
class _TerminalPicker extends StatefulWidget {
  const _TerminalPicker({required this.target, required this.found, required this.onOpen, required this.onCreate});

  final TerminalTarget target;
  final List<RemoteTerminal> found;
  final ValueChanged<String> onOpen;
  final Future<void> Function(String name, String command) onCreate;

  @override
  State<_TerminalPicker> createState() => _TerminalPickerState();
}

class _TerminalPickerState extends State<_TerminalPicker> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: freeTerminalName(widget.found.map((t) => t.name)));
  final _command = TextEditingController();
  late bool _showForm = widget.found.isEmpty;
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _name.dispose();
    _command.dispose();
    super.dispose();
  }

  String? _checkName(String? v) {
    final name = v?.trim() ?? '';
    if (name.isEmpty) return 'Give the terminal a name';
    if (!terminalNamePattern.hasMatch(name)) {
      return 'Letters, digits, dot, dash and underscore, up to 64, starting with a letter or digit';
    }
    if (widget.found.any((t) => t.name == name)) return 'A terminal with this name already exists';
    return null;
  }

  Future<void> _submit() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onCreate(_name.text.trim(), _command.text);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final where = switch (widget.target) {
      ServerTerminal() => 'this server',
      ContainerTerminal() => 'this container',
      StackTerminal() => 'this service',
      DeploymentTerminal() => 'this deployment',
    };
    return ListView(
      padding: const EdgeInsets.only(bottom: Space.x6),
      children: [
        if (widget.found.isEmpty)
          InlineNotice('There is no terminal on $where yet. Create one to open a shell.', tone: NoticeTone.info)
        else ...[
          const SectionHeader('Open a terminal'),
          for (final t in widget.found)
            ListTile(
              leading: Icon(Ic.squareTerminal, size: 20, color: p.textSecondary),
              title: Text(t.name),
              subtitle: t.command.isEmpty
                  ? null
                  : Text(t.command, style: monoStyle(context, size: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Ic.chevronRight, size: 18),
              onTap: () => widget.onOpen(t.name),
            ),
        ],
        if (!_showForm)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
            child: OutlinedButton.icon(
              onPressed: () => setState(() => _showForm = true),
              icon: const Icon(Ic.plus, size: 18),
              label: const Text('New terminal'),
            ),
          )
        else
          Form(
            key: _form,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.x4, Space.x4, Space.x4, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('New terminal', style: context.text.titleSmall),
                  const SizedBox(height: Space.x3),
                  FormText(controller: _name, label: 'Name', mono: true, validator: _checkName),
                  const SizedBox(height: Space.x3),
                  FormText(
                    controller: _command,
                    label: 'Shell command',
                    hint: 'bash',
                    helper: "Leave empty to use the server's default shell.",
                    mono: true,
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: Space.x3),
                    Text(describeError(_error!).$2, style: context.text.bodySmall!.copyWith(color: p.tones.danger)),
                  ],
                  const SizedBox(height: Space.x4),
                  FilledButton.icon(
                    onPressed: _busy ? null : _submit,
                    icon: _busy
                        ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Ic.plus, size: 18),
                    label: const Text('Create and open'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
