import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../../features/terminal/bounded_terminal.dart';
import '../icons.dart';
import '../theme/theme.dart';
import '../theme/tokens.dart';
import '../widgets/feedback.dart';
import '../widgets/status.dart';
import '../widgets/surfaces.dart';
import 'key_bar.dart';
import 'keys.dart';
import 'terminal_theme.dart';

/// One open terminal of a server, whatever protocol it speaks.
abstract class TerminalPipe {
  /// What the program writes. Ends when the session does.
  Stream<List<int>> get output;

  void input(String text);
  void resize(int cols, int rows);
  Future<void> close();
}

/// A command that is ready for a shell. The app only types it when the
/// person asks for it, and never presses Enter.
class ReadyCommand {
  const ReadyCommand(this.text, {required this.before, required this.after});

  final String text;

  /// Said before it is put in, and after.
  final String before;
  final String after;

  /// One line without anything a shell would act on by itself.
  bool get isSafe => text.isNotEmpty && !text.contains(RegExp(r'[\x00-\x1f\x7f]'));
}

/// A live shell with the keys a phone lacks. [connect] opens a session, and
/// again for a new one.
///
/// Nothing typed or shown here is ever logged.
class LiveTerminalScreen extends StatefulWidget {
  const LiveTerminalScreen({
    super.key,
    required this.title,
    required this.subtitle,
    required this.connect,
    this.hint,
    this.fits = true,
    this.menu = const [],
    this.quiet,
    this.ready,
  });

  final String title;
  final String subtitle;
  final Future<TerminalPipe> Function() connect;

  /// Said below the title bar until it is closed.
  final String? hint;

  /// The other end learns the size. A serial line doesn't: a button sends it
  /// as a command instead.
  final bool fits;
  final List<(IconData, String, void Function(BuildContext context))> menu;

  /// Said when nothing comes for a while after connecting.
  final String? quiet;
  final ReadyCommand? ready;

  @override
  State<LiveTerminalScreen> createState() => _LiveTerminalScreenState();
}

enum _Phase { connecting, open, closed }

class _LiveTerminalScreenState extends State<LiveTerminalScreen> {
  final _terminal = BoundedTerminal(
    maxLines: 5000,
    platform: TerminalTargetPlatform.android,
    inputHandler: const AppInputHandler(),
  );
  final _controller = TerminalController();
  final _focus = FocusNode(debugLabel: 'terminal');
  final _latches = Latches();

  TerminalPipe? _pipe;
  StreamSubscription<String>? _output;
  _Phase _phase = _Phase.connecting;
  Object? _error;
  double _font = 13;
  bool _hint = true;
  bool _heard = false;
  bool _quiet = false;

  /// The ready command is in the shell, or the person closed the note.
  bool _put = false;
  bool _readyShown = true;
  Timer? _silence;
  DateTime _openedAt = DateTime.now();
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _terminal.onOutput = (text) => _pipe?.input(_latches.apply(text));
    _terminal.onResize = (cols, rows, _, _) => _pipe?.resize(cols, rows);
    _controller.addListener(_changed);
    unawaited(_connect());
  }

  @override
  void dispose() {
    _generation++;
    _silence?.cancel();
    unawaited(_output?.cancel());
    unawaited(_pipe?.close());
    _controller
      ..removeListener(_changed)
      ..dispose();
    _focus.dispose();
    _latches.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _connect() async {
    final gen = ++_generation;
    final old = _pipe;
    _pipe = null;
    await _output?.cancel();
    await old?.close();
    if (!mounted || gen != _generation) return;
    setState(() {
      _phase = _Phase.connecting;
      _error = null;
      _heard = false;
      _quiet = false;
      _put = false;
      _readyShown = true;
    });
    try {
      final pipe = await widget.connect();
      if (!mounted || gen != _generation) return await pipe.close();
      _pipe = pipe;
      _openedAt = DateTime.now();
      _output = pipe.output
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(
            (text) {
              if (!_heard && text.trim().isNotEmpty) {
                _heard = true;
                if (_quiet) setState(() => _quiet = false);
              }
              _terminal.write(text);
            },
            onDone: () => _closed(gen),
            onError: (Object e) => _closed(gen, e),
            cancelOnError: true,
          );
      pipe.resize(_terminal.viewWidth, _terminal.viewHeight);
      // Too early a size can get lost.
      Timer(const Duration(milliseconds: 600), () {
        if (mounted && gen == _generation) _pipe?.resize(_terminal.viewWidth, _terminal.viewHeight);
      });
      _silence?.cancel();
      if (widget.quiet != null) {
        _silence = Timer(const Duration(seconds: 4), () {
          if (mounted && gen == _generation && !_heard) setState(() => _quiet = true);
        });
      }
      setState(() => _phase = _Phase.open);
      _focus.requestFocus();
    } catch (e) {
      if (mounted && gen == _generation) {
        setState(() {
          _phase = _Phase.closed;
          _error = e;
        });
      }
    }
  }

  void _closed(int gen, [Object? error]) {
    if (!mounted || gen != _generation) return;
    _pipe = null;
    _latches.clear();
    setState(() {
      _phase = _Phase.closed;
      // A session that worked and ended is no error, however it was cut.
      _error = DateTime.now().difference(_openedAt) > const Duration(seconds: 5) ? null : error;
    });
  }

  void _key(TerminalKey key) {
    final text = keySequence(
      key,
      shift: _latches.on(Modifier.shift),
      alt: _latches.on(Modifier.alt),
      ctrl: _latches.on(Modifier.ctrl),
      app: _terminal.cursorKeysMode,
    );
    _latches.used();
    if (text != null) _pipe?.input(text);
  }

  /// A key of the bar that holds a whole sequence is sent as it is.
  void _text(String text) => _pipe?.input(text.length > 1 || text.codeUnitAt(0) < 32 ? text : _latches.apply(text));

  void _putCommand(ReadyCommand command) {
    if (_pipe == null || !command.isSafe) return;
    _pipe!.input(command.text);
    setState(() => _put = true);
    _focus.requestFocus();
  }

  Future<void> _action(String action) async {
    if (action == 'hide') return SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (action != 'paste') return;
    await pasteInto(context, _terminal);
    _focus.requestFocus();
  }

  void _copy() {
    final selection = _controller.selection;
    final text = selection == null ? _terminal.buffer.getText() : _terminal.buffer.getText(selection);
    unawaited(copyToClipboard(context, text.trimRight(), what: selection == null ? 'Terminal text' : 'Selection'));
    _controller.clearSelection();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, open = _phase == _Phase.open;
    final described = _error == null ? null : describeError(_error!);
    final (tone, words) = switch (_phase) {
      _Phase.connecting => (Tone.busy, 'Connecting'),
      _Phase.open => (Tone.success, 'Connected'),
      _Phase.closed => described == null ? (Tone.idle, 'Closed') : (Tone.danger, described.$1),
    };
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(widget.subtitle, style: context.text.bodySmall),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _controller.selection == null ? 'Copy all' : 'Copy selection',
            icon: const Icon(Ic.copy, size: 20),
            onPressed: _copy,
          ),
          PopupMenuButton<int>(
            tooltip: 'More',
            icon: const Icon(Ic.ellipsisVertical, size: 20),
            itemBuilder: (_) => [
              _item(-1, Ic.zoomIn, 'Larger text', enabled: _font < 22),
              _item(-2, Ic.zoomOut, 'Smaller text', enabled: _font > 8),
              if (!widget.fits) _item(-3, Ic.scan, 'Fit the shell to the screen', enabled: open),
              _item(-4, Ic.rotateCw, 'Connect again'),
              for (final (i, (icon, label, _)) in widget.menu.indexed) _item(i, icon, label),
            ],
            onSelected: (i) {
              switch (i) {
                case -1:
                  setState(() => _font++);
                case -2:
                  setState(() => _font--);
                case -3:
                  _pipe?.input(
                    ' stty rows ${_terminal.viewHeight} cols ${_terminal.viewWidth}; export TERM=xterm-256color\r',
                  );
                case -4:
                  unawaited(_connect());
                case _:
                  widget.menu[i].$3(context);
              }
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.x4, Space.x1, Space.x2, Space.x1),
              child: SizedBox(
                height: _phase == _Phase.closed ? 48 : 24,
                child: Row(
                  children: [
                    StatusDot(tone),
                    const SizedBox(width: Space.x2),
                    Expanded(
                      child: Text(
                        described == null ? words : '$words. ${described.$2}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.labelMedium!.copyWith(
                          color: tone == Tone.danger ? toneColor(context, tone) : p.textSecondary,
                        ),
                      ),
                    ),
                    if (_phase == _Phase.closed)
                      TextButton.icon(
                        onPressed: () => unawaited(_connect()),
                        icon: const Icon(Ic.rotateCw, size: 16),
                        label: const Text('Connect again'),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (_quiet || (widget.hint != null && _hint))
            InlineNotice(
              _quiet ? widget.quiet! : widget.hint!,
              tone: NoticeTone.info,
              margin: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
              action: IconButton(
                tooltip: 'Close',
                icon: const Icon(Ic.x, size: 16),
                onPressed: () => setState(() {
                  _quiet ? _quiet = false : _hint = false;
                }),
              ),
            ),
          if (widget.ready case final command? when _readyShown) _readyBar(context, command, open),
          Divider(height: 1, color: p.hairline),
          Expanded(
            child: TerminalView(
              _terminal,
              controller: _controller,
              focusNode: _focus,
              autofocus: true,
              deleteDetection: true,
              theme: terminalTheme(p),
              textStyle: TerminalStyle(fontFamily: Fonts.mono, fontSize: _font),
              padding: const EdgeInsets.all(Space.x2),
              keyboardAppearance: p.isDark ? Brightness.dark : Brightness.light,
              readOnly: !open,
            ),
          ),
          Divider(height: 1, color: p.hairline),
          KeyBar(enabled: open, latches: _latches, onKey: _key, onText: _text, onAction: (a) => unawaited(_action(a))),
        ],
      ),
    );
  }

  Widget _readyBar(BuildContext context, ReadyCommand command, bool open) => InlineNotice(
    _put ? command.after : command.before,
    tone: NoticeTone.info,
    margin: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
    action: _put
        ? IconButton(
            tooltip: 'Close',
            icon: const Icon(Ic.x, size: 16),
            onPressed: () => setState(() => _readyShown = false),
          )
        : TextButton(onPressed: open ? () => _putCommand(command) : null, child: const Text('Put it in')),
  );

  static PopupMenuItem<int> _item(int value, IconData icon, String label, {bool enabled = true}) => PopupMenuItem(
    value: value,
    enabled: enabled,
    child: Row(
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: Space.x3),
        Flexible(child: Text(label)),
      ],
    ),
  );
}

/// Pastes the clipboard into [terminal]. Several lines are asked about first
/// when the program there would run each as it comes.
Future<void> pasteInto(BuildContext context, Terminal terminal) async {
  final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
  if (!context.mounted) return;
  if (text.isEmpty) return showMessage(context, 'The clipboard has no text');
  final lines = '\n'.allMatches(text.trimRight()).length + 1;
  if (lines > 1 && !terminal.bracketedPasteMode) {
    final ok = await confirmAction(
      context,
      title: 'Paste $lines lines?',
      message: 'A shell runs each line as soon as it ends',
      confirmLabel: 'Paste',
    );
    if (!ok || !context.mounted) return;
  }
  terminal.paste(text.replaceAll('\r\n', '\n').replaceAll('\n', '\r'));
}
