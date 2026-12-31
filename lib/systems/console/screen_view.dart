import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart' show TerminalKey;

import '../../ui/icons.dart';
import '../../ui/terminal/key_bar.dart';
import '../../ui/terminal/keys.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import 'rfb.dart';
import 'screen_keys.dart';

/// Extra pages for a screen, before the ones a terminal has.
const _screenPages = <List<BarKey>>[
  [
    BarKey.special('Esc', TerminalKey.escape, spoken: 'Escape'),
    BarKey.hold('Win', Modifier.win),
    BarKey.act('C+A+Del', 'cad', spoken: 'Control Alt Delete'),
    BarKey.special('Home', TerminalKey.home),
    BarKey.special('', TerminalKey.arrowUp, icon: Ic.arrowUp, spoken: 'Up', repeats: true),
    BarKey.special('End', TerminalKey.end),
    BarKey.act('', 'hide', icon: Ic.keyboard, spoken: 'Keyboard'),
    //
    BarKey.special('Tab', TerminalKey.tab),
    BarKey.hold('Ctrl', Modifier.ctrl),
    BarKey.hold('Alt', Modifier.alt),
    BarKey.special('', TerminalKey.arrowLeft, icon: Ic.arrowLeft, spoken: 'Left', repeats: true),
    BarKey.special('', TerminalKey.arrowDown, icon: Ic.arrowDown, spoken: 'Down', repeats: true),
    BarKey.special('', TerminalKey.arrowRight, icon: Ic.arrowRight, spoken: 'Right', repeats: true),
    BarKey.special('Enter', TerminalKey.enter),
  ],
  [
    BarKey.hold('Shift', Modifier.shift),
    BarKey.act('Alt+Tab', 'alt-tab'),
    BarKey.act('Alt+F4', 'alt-f4'),
    BarKey.special('Ins', TerminalKey.insert, spoken: 'Insert'),
    BarKey.special('PgUp', TerminalKey.pageUp, spoken: 'Page up', repeats: true),
    BarKey.act('Print', 'print'),
    BarKey.act('Paste', 'paste'),
    //
    BarKey.act('C+A+F1', 'caf1', spoken: 'Control Alt F1'),
    BarKey.act('C+A+F2', 'caf2', spoken: 'Control Alt F2'),
    BarKey.act('C+A+F7', 'caf7', spoken: 'Control Alt F7'),
    BarKey.special('Del', TerminalKey.delete, spoken: 'Delete', repeats: true),
    BarKey.special('PgDn', TerminalKey.pageDown, spoken: 'Page down', repeats: true),
    BarKey.act('Menu', 'menu'),
    BarKey.special('Bksp', TerminalKey.backspace, spoken: 'Backspace', repeats: true),
  ],
];

/// The live screen of a virtual machine, to look at, tap and type into.
class MachineScreenPage extends StatefulWidget {
  const MachineScreenPage({super.key, required this.title, required this.connect, this.menu = const [], this.hint});

  final String title;

  /// Opens the picture. It gets who to tell when it ends.
  final Future<(RfbClient, Future<void> Function() close)> Function(void Function(Object? error) onDone) connect;
  final List<(IconData, String, void Function(BuildContext context))> menu;
  final String? hint;

  @override
  State<MachineScreenPage> createState() => _MachineScreenPageState();
}

enum _Phase { connecting, open, closed }

class _MachineScreenPageState extends State<MachineScreenPage> {
  RfbClient? _rfb;
  Future<void> Function()? _close;
  _Phase _phase = _Phase.connecting;
  Object? _error;
  int _generation = 0;

  ui.Image? _image;
  ui.Image? _pointerImage;
  RfbCursor? _drawnCursor;
  bool _painting = false, _again = false;

  final _latches = Latches();
  final _focus = FocusNode(debugLabel: 'machine screen');
  final _typing = TextEditingController(text: _mark);
  final _typeFocus = FocusNode(debugLabel: 'machine keyboard');
  GuestLayout _layout = GuestLayout.us;
  bool _hint = true;

  /// The finger moves the pointer like on a touchpad, and doesn't jump.
  bool _touchpad = false;
  Offset _at = Offset.zero;
  double _zoom = 1;
  Offset _shift = Offset.zero;

  // Of the gesture under way.
  double _zoomAt = 1;
  Offset _lastFocal = Offset.zero;
  bool _dragging = false, _moved = false;
  double _wheel = 0;

  /// Kept in the hidden field, so that a backspace has something to delete.
  static const _mark = '\u200b\u200b\u200b';

  @override
  void initState() {
    super.initState();
    _typing.addListener(_typed);
    unawaited(_connect());
  }

  @override
  void dispose() {
    _generation++;
    _rfb?.close();
    unawaited(_close?.call());
    _image?.dispose();
    _pointerImage?.dispose();
    _latches.dispose();
    _focus.dispose();
    _typing.dispose();
    _typeFocus.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final gen = ++_generation;
    _rfb?.close();
    await _close?.call();
    _rfb = null;
    _close = null;
    if (!mounted || gen != _generation) return;
    setState(() {
      _phase = _Phase.connecting;
      _error = null;
    });
    try {
      final (rfb, close) = await widget.connect((e) {
        if (!mounted || gen != _generation) return;
        _latches.clear();
        setState(() {
          _phase = _Phase.closed;
          _error = e;
        });
      });
      if (!mounted || gen != _generation) {
        rfb.close();
        await close();
        return;
      }
      _rfb = rfb;
      _close = close;
      rfb
        ..onSize = () {
          if (!mounted) return;
          setState(() {
            _phase = _Phase.open;
            _at = Offset(rfb.width / 2, rfb.height / 2);
          });
        }
        ..onFrame = _paint
        ..onClipboard = (text) {
          if (text.isEmpty || !mounted) return;
          // What runs in there may not reach the phone's clipboard by itself.
          showMessage(
            context,
            'The VM copied ${text.length} ${text.length == 1 ? 'character' : 'characters'}',
            action: SnackBarAction(
              label: 'Copy here',
              onPressed: () => unawaited(Clipboard.setData(ClipboardData(text: text))),
            ),
          );
        };
      if (rfb.ready) setState(() => _phase = _Phase.open);
    } catch (e) {
      if (mounted && gen == _generation) {
        setState(() {
          _phase = _Phase.closed;
          _error = e;
        });
      }
    }
  }

  /// Turns the pixels into a picture, one at a time: changes that come
  /// meanwhile are drawn together after it.
  void _paint() {
    if (_painting) {
      _again = true;
      return;
    }
    final r = _rfb;
    if (r == null || r.width == 0 || r.height == 0) return;
    _painting = true;
    ui.decodeImageFromPixels(r.pixels, r.width, r.height, ui.PixelFormat.bgra8888, (image) {
      _painting = false;
      if (!mounted) return image.dispose();
      final old = _image;
      setState(() => _image = image);
      old?.dispose();
      if (_again) {
        _again = false;
        _paint();
      }
    });
    final c = r.cursor;
    if (!identical(c, _drawnCursor)) {
      _drawnCursor = c;
      if (c == null) {
        _pointerImage?.dispose();
        _pointerImage = null;
      } else {
        ui.decodeImageFromPixels(c.pixels, c.width, c.height, ui.PixelFormat.bgra8888, (image) {
          if (!mounted) return image.dispose();
          _pointerImage?.dispose();
          setState(() => _pointerImage = image);
        });
      }
    }
  }

  // Keyboard ------------------------------------------------------------------

  void _press(PcKey k) {
    _rfb?.key(k.$1, k.$2, down: true);
    _rfb?.key(k.$1, k.$2, down: false);
  }

  /// Presses [keys] together, and lets go of them in reverse.
  void _chord(List<PcKey> keys) {
    for (final k in keys) {
      _rfb?.key(k.$1, k.$2, down: true);
    }
    for (final k in keys.reversed) {
      _rfb?.key(k.$1, k.$2, down: false);
    }
  }

  List<PcKey> get _held => [
    if (_latches.on(Modifier.ctrl)) ctrlKey,
    if (_latches.on(Modifier.alt)) altKey,
    if (_latches.on(Modifier.shift)) shiftKey,
    if (_latches.on(Modifier.win)) winKey,
  ];

  void _special(TerminalKey key) {
    final k = pcKeys[key];
    if (k == null) return;
    _chord([..._held, k]);
    _latches.used();
  }

  void _write(String text, {bool held = true}) {
    var missed = 0;
    for (final rune in text.runes) {
      final c = String.fromCharCode(rune);
      if (c == '\n' || c == '\r') {
        _press(pcKeys[TerminalKey.enter]!);
        continue;
      }
      if (c == '\t') {
        _press(pcKeys[TerminalKey.tab]!);
        continue;
      }
      // Control characters of the bar's own keys, like ^C.
      if (rune < 32) {
        final letter = String.fromCharCode(rune + 96), at = _layout.find(letter);
        if (rune == 27) {
          _press(pcKeys[TerminalKey.escape]!);
        } else if (at != null) {
          _chord([ctrlKey, (at.code, keysymOf(letter))]);
        }
        continue;
      }
      final at = _layout.find(c);
      if (at == null) {
        missed++;
        // Some guests take the character by itself.
        _press((0, keysymOf(c)));
        continue;
      }
      final modifiers = held ? _held : const <PcKey>[];
      _chord([
        ...modifiers,
        if (at.shift && !modifiers.contains(shiftKey)) shiftKey,
        if (at.altGr) (0xb8, 0xfe03),
        (at.code, keysymOf(c)),
      ]);
      if (held) _latches.used();
    }
    if (missed > 0 && mounted) {
      showMessage(context, 'The keyboard layout ${_layout.label} can’t type everything in this text');
    }
  }

  void _typed() {
    final now = _typing.text;
    if (now == _mark) return;
    // An unfinished word of the keyboard: wait until it is.
    if (now.startsWith(_mark)) {
      _write(now.substring(_mark.length));
    } else {
      final kept = '\u200b'.allMatches(now).length;
      for (var i = kept; i < _mark.length; i++) {
        _special(TerminalKey.backspace);
      }
      final typed = now.replaceAll('\u200b', '');
      if (typed.isNotEmpty) _write(typed);
    }
    _typing.value = const TextEditingValue(
      text: _mark,
      selection: TextSelection.collapsed(offset: _mark.length),
    );
  }

  KeyEventResult _hardware(FocusNode _, KeyEvent e) {
    final down = e is! KeyUpEvent, special = hardwareKeys[e.logicalKey];
    if (special != null) {
      _rfb?.key(special.$1, special.$2, down: down);
      return KeyEventResult.handled;
    }
    final c = e.character ?? (e.logicalKey.keyLabel.length == 1 ? e.logicalKey.keyLabel.toLowerCase() : null);
    if (c == null || c.isEmpty || !down) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) {
      final at = _layout.find(e.logicalKey.keyLabel.toLowerCase());
      if (at != null) _press((at.code, keysymOf(e.logicalKey.keyLabel.toLowerCase())));
    } else {
      // Shift is held down already, by its own event.
      final at = _layout.find(c);
      if (at != null) _press((at.code, keysymOf(c)));
    }
    return KeyEventResult.handled;
  }

  Future<void> _action(String a) async {
    const f = {'caf1': TerminalKey.f1, 'caf2': TerminalKey.f2, 'caf7': TerminalKey.f7};
    switch (a) {
      case 'cad':
        _chord([ctrlKey, altKey, deleteKey]);
      case 'alt-tab':
        _chord([altKey, pcKeys[TerminalKey.tab]!]);
      case 'alt-f4':
        _chord([altKey, pcKeys[TerminalKey.f4]!]);
      case 'print':
        _press(printKey);
      case 'menu':
        _press(menuKey);
      case 'caf1' || 'caf2' || 'caf7':
        _chord([ctrlKey, altKey, pcKeys[f[a]]!]);
      case 'hide':
        if (_typeFocus.hasFocus) {
          _typeFocus.unfocus();
        } else {
          _typeFocus.requestFocus();
        }
      case 'paste':
        final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
        if (!mounted) return;
        if (text.isEmpty) return showMessage(context, 'The clipboard has no text');
        if (_rfb?.clipboard ?? false) {
          _rfb!.copyIn(text);
          showMessage(context, 'Copied to the VM. Paste it there with Ctrl+V');
          return;
        }
        final ok = await confirmAction(
          context,
          title: 'Type ${text.length} characters?',
          message:
              'This VM shares no clipboard, so the app types the text key by key. For real copy and paste, set the clipboard of '
              'the display to VNC under Hardware and install spice-vdagent in the VM',
          confirmLabel: 'Type it',
        );
        if (ok) _write(text, held: false);
    }
  }

  // Touch ---------------------------------------------------------------------

  /// How large one pixel of the VM is on the phone at zoom 1.
  double _fit(Size room) {
    final r = _rfb;
    if (r == null || r.width == 0 || r.height == 0) return 1;
    return math.min(room.width / r.width, room.height / r.height);
  }

  Offset _origin(Size room) {
    final r = _rfb!, s = _fit(room) * _zoom;
    final w = r.width * s, h = r.height * s;
    // Centred while it is smaller than the room, and never lost outside it.
    double place(double room, double size, double shift) =>
        size <= room ? (room - size) / 2 : shift.clamp(room - size, 0);
    return Offset(place(room.width, w, _shift.dx), place(room.height, h, _shift.dy));
  }

  Offset _toScreen(Offset p, Size room) => (p - _origin(room)) / (_fit(room) * _zoom);

  void _point(int buttons, {Offset by = Offset.zero}) =>
      _rfb?.pointer(_at.dx.round(), _at.dy.round(), buttons, dx: by.dx.round(), dy: by.dy.round());

  void _click(int button) {
    _point(0);
    _point(button);
    _point(0);
  }

  void _tap(Offset p, Size room, int button) {
    if (!_touchpad) _at = _toScreen(p, room);
    setState(() {});
    if (_typeFocus.hasFocus) {
      // Stays, so typing goes on where the tap put the cursor.
    } else {
      _focus.requestFocus();
    }
    _click(button);
  }

  void _scaleStart(ScaleStartDetails d) {
    _zoomAt = _zoom;
    _lastFocal = d.localFocalPoint;
    _wheel = 0;
    _moved = false;
    _dragging = false;
  }

  void _scaleUpdate(ScaleUpdateDetails d, Size room) {
    final by = d.localFocalPoint - _lastFocal, r = _rfb;
    if (r == null) return;
    if (d.pointerCount > 1) {
      final zoom = (_zoomAt * d.scale).clamp(1.0, 8.0);
      if ((d.scale - 1).abs() > 0.06 || _zoom > 1) {
        // Zoom around the fingers.
        final before = _toScreen(d.localFocalPoint, room);
        final origin = d.localFocalPoint - before * (_fit(room) * zoom);
        setState(() {
          _zoom = zoom;
          _shift = origin + by;
        });
      } else {
        // Two fingers up and down turn the wheel.
        _wheel += by.dy;
        while (_wheel.abs() > 24) {
          _point(_wheel > 0 ? 8 : 16);
          _point(0);
          _wheel -= 24 * _wheel.sign;
        }
      }
    } else if (_touchpad) {
      final step = by * 1.6 / (_fit(room) * _zoom);
      setState(() => _at = _inside(_at + step));
      _point(_dragging ? 1 : 0, by: step);
    } else {
      // A finger that moves drags with the left button held.
      if (!_moved) {
        _at = _toScreen(_lastFocal, room);
        _point(0);
        _dragging = true;
      }
      setState(() => _at = _inside(_toScreen(d.localFocalPoint, room)));
      _point(1);
    }
    _moved = true;
    _lastFocal = d.localFocalPoint;
  }

  void _scaleEnd() {
    if (_dragging) _point(0);
    _dragging = false;
  }

  Offset _inside(Offset p) =>
      Offset(p.dx.clamp(0, math.max(0, _rfb!.width - 1)), p.dy.clamp(0, math.max(0, _rfb!.height - 1)));

  @override
  Widget build(BuildContext context) {
    final p = context.palette, open = _phase == _Phase.open;
    final described = _error == null ? null : describeError(_error!);
    final (tone, words) = switch (_phase) {
      _Phase.connecting => (Tone.busy, 'Connecting'),
      _Phase.open => (Tone.success, _image == null ? 'Waiting for the picture' : '${_rfb!.width}×${_rfb!.height}'),
      _Phase.closed => described == null ? (Tone.idle, 'Closed') : (Tone.danger, '${described.$1}. ${described.$2}'),
    };
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            Row(
              children: [
                StatusDot(tone, size: 6),
                const SizedBox(width: Space.x1),
                Flexible(
                  child: Text(words, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.bodySmall),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Keyboard',
            icon: const Icon(Ic.keyboard, size: 20),
            onPressed: open ? () => unawaited(_action('hide')) : null,
          ),
          PopupMenuButton<int>(
            tooltip: 'More',
            icon: const Icon(Ic.ellipsisVertical, size: 20),
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                value: -1,
                checked: _touchpad,
                child: const Text('Move the pointer like a touchpad'),
              ),
              const PopupMenuItem(value: -2, child: Text('Keyboard layout of the VM')),
              if (_zoom > 1) const PopupMenuItem(value: -3, child: Text('Show the whole screen')),
              const PopupMenuItem(value: -4, child: Text('Connect again')),
              for (final (i, (_, label, _)) in widget.menu.indexed) PopupMenuItem(value: i, child: Text(label)),
            ],
            onSelected: (i) async {
              switch (i) {
                case -1:
                  setState(() => _touchpad = !_touchpad);
                case -2:
                  final picked = await showModalBottomSheet<GuestLayout>(
                    context: context,
                    useSafeArea: true,
                    builder: (context) => ListView(
                      shrinkWrap: true,
                      children: [
                        for (final l in GuestLayout.values)
                          ListTile(
                            title: Text(l.label),
                            trailing: l == _layout ? const Icon(Ic.check, size: 18) : null,
                            onTap: () => Navigator.of(context).pop(l),
                          ),
                      ],
                    ),
                  );
                  if (picked != null && mounted) setState(() => _layout = picked);
                case -3:
                  setState(() {
                    _zoom = 1;
                    _shift = Offset.zero;
                  });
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
          if (widget.hint != null && _hint)
            InlineNotice(
              widget.hint!,
              tone: NoticeTone.info,
              margin: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
              action: IconButton(
                tooltip: 'Close',
                icon: const Icon(Ic.x, size: 16),
                onPressed: () => setState(() => _hint = false),
              ),
            ),
          Expanded(
            child: _phase == _Phase.closed
                ? EmptyState(
                    icon: Ic.monitorOff,
                    title: described?.$1 ?? 'The screen was closed',
                    message: described?.$2,
                    action: FilledButton(onPressed: () => unawaited(_connect()), child: const Text('Connect again')),
                  )
                : LayoutBuilder(
                    builder: (context, box) {
                      final room = box.biggest;
                      return Focus(
                        focusNode: _focus,
                        autofocus: true,
                        onKeyEvent: _hardware,
                        child: Listener(
                          onPointerSignal: (s) {
                            if (s is! PointerScrollEvent) return;
                            _point(s.scrollDelta.dy < 0 ? 8 : 16);
                            _point(0);
                          },
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapUp: open ? (d) => _tap(d.localPosition, room, 1) : null,
                            onLongPressStart: open
                                ? (d) {
                                    unawaited(HapticFeedback.mediumImpact());
                                    _tap(d.localPosition, room, 4);
                                  }
                                : null,
                            onScaleStart: open ? _scaleStart : null,
                            onScaleUpdate: open ? (d) => _scaleUpdate(d, room) : null,
                            onScaleEnd: open ? (_) => _scaleEnd() : null,
                            child: Semantics(
                              label: 'Screen of ${widget.title}',
                              child: ClipRect(
                                child: CustomPaint(
                                  size: room,
                                  painter: _image == null
                                      ? null
                                      : _ScreenPainter(
                                          _image!,
                                          _origin(room),
                                          _fit(room) * _zoom,
                                          _pointerImage,
                                          _at -
                                              Offset(
                                                (_drawnCursor?.hotX ?? 0).toDouble(),
                                                (_drawnCursor?.hotY ?? 0).toDouble(),
                                              ),
                                          p.background,
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          // Takes what the phone's keyboard types; nobody needs to see it.
          SizedBox(
            height: 1,
            child: Opacity(
              opacity: 0,
              child: ExcludeSemantics(
                child: TextField(
                  controller: _typing,
                  focusNode: _typeFocus,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.visiblePassword,
                  textInputAction: TextInputAction.none,
                  maxLines: null,
                  onSubmitted: (_) => _press(pcKeys[TerminalKey.enter]!),
                ),
              ),
            ),
          ),
          Divider(height: 1, color: p.hairline),
          KeyBar(
            enabled: open,
            latches: _latches,
            pages: [..._screenPages, terminalKeyPages[2], terminalKeyPages[3], terminalKeyPages[4]],
            onKey: _special,
            onText: _write,
            onAction: (a) => unawaited(_action(a)),
          ),
        ],
      ),
    );
  }
}

class _ScreenPainter extends CustomPainter {
  const _ScreenPainter(this.image, this.origin, this.scale, this.pointer, this.at, this.behind);

  final ui.Image image;
  final Offset origin;
  final double scale;
  final ui.Image? pointer;
  final Offset at;
  final Color behind;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawColor(behind, BlendMode.src)
      ..translate(origin.dx, origin.dy)
      ..scale(scale)
      ..drawImage(image, Offset.zero, Paint()..filterQuality = scale < 1 ? FilterQuality.medium : FilterQuality.none);
    if (pointer != null) canvas.drawImage(pointer!, at, Paint());
  }

  @override
  bool shouldRepaint(_ScreenPainter old) =>
      old.image != image || old.origin != origin || old.scale != scale || old.pointer != pointer || old.at != at;
}
