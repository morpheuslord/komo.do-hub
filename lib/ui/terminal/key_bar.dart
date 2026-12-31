import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart' show TerminalKey;

import '../icons.dart';
import '../theme/theme.dart';
import '../theme/tokens.dart';
import 'keys.dart';

/// One key of the bar.
class BarKey {
  const BarKey.special(this.label, this.key, {this.icon, this.spoken, this.repeats = false})
    : text = null,
      modifier = null,
      action = null;

  /// Types [text], with the held modifiers on it.
  const BarKey.text(this.label, {String? types, this.spoken})
    : text = types ?? label,
      key = null,
      modifier = null,
      icon = null,
      repeats = false,
      action = null;

  const BarKey.hold(this.label, this.modifier)
    : text = null,
      key = null,
      icon = null,
      spoken = null,
      repeats = false,
      action = null;

  const BarKey.act(this.label, this.action, {this.icon, this.spoken})
    : text = null,
      key = null,
      modifier = null,
      repeats = false;

  final String label;
  final String? spoken;
  final IconData? icon;
  final TerminalKey? key;
  final String? text;
  final Modifier? modifier;

  /// Named, so that the screen decides what it does: `paste`, `hide`.
  final String? action;
  final bool repeats;
}

const _esc = BarKey.special('Esc', TerminalKey.escape, spoken: 'Escape');
const _up = BarKey.special('', TerminalKey.arrowUp, icon: Ic.arrowUp, spoken: 'Up', repeats: true);
const _down = BarKey.special('', TerminalKey.arrowDown, icon: Ic.arrowDown, spoken: 'Down', repeats: true);
const _left = BarKey.special('', TerminalKey.arrowLeft, icon: Ic.arrowLeft, spoken: 'Left', repeats: true);
const _right = BarKey.special('', TerminalKey.arrowRight, icon: Ic.arrowRight, spoken: 'Right', repeats: true);

/// The pages of a terminal's key bar: two rows of seven each.
const terminalKeyPages = <List<BarKey>>[
  [
    _esc,
    BarKey.text('/', spoken: 'Slash'),
    BarKey.text('-', spoken: 'Dash'),
    BarKey.special('Home', TerminalKey.home),
    _up,
    BarKey.special('End', TerminalKey.end),
    BarKey.special('PgUp', TerminalKey.pageUp, spoken: 'Page up', repeats: true),
    //
    BarKey.special('Tab', TerminalKey.tab),
    BarKey.hold('Ctrl', Modifier.ctrl),
    BarKey.hold('Alt', Modifier.alt),
    _left,
    _down,
    _right,
    BarKey.special('PgDn', TerminalKey.pageDown, spoken: 'Page down', repeats: true),
  ],
  [
    BarKey.text('^C', types: '\x03', spoken: 'Control C, stop'),
    BarKey.text('^D', types: '\x04', spoken: 'Control D, end'),
    BarKey.text('^Z', types: '\x1a', spoken: 'Control Z, suspend'),
    BarKey.text('^R', types: '\x12', spoken: 'Control R, search'),
    BarKey.text('^L', types: '\x0c', spoken: 'Control L, clear'),
    BarKey.act('Paste', 'paste'),
    BarKey.act('', 'hide', icon: Ic.keyboardOff, spoken: 'Hide keyboard'),
    //
    BarKey.text('^O', types: '\x0f', spoken: 'Control O, save in nano'),
    BarKey.text('^X', types: '\x18', spoken: 'Control X, leave nano'),
    BarKey.text('^W', types: '\x17', spoken: 'Control W, find in nano'),
    BarKey.text('^K', types: '\x0b', spoken: 'Control K, cut'),
    BarKey.text('^U', types: '\x15', spoken: 'Control U, paste in nano'),
    BarKey.text(':w', types: '\x1b:w\r', spoken: 'Save in vim'),
    BarKey.text(':q', types: '\x1b:q\r', spoken: 'Leave vim'),
  ],
  [
    BarKey.text('|', spoken: 'Pipe'),
    BarKey.text('~', spoken: 'Tilde'),
    BarKey.text('`', spoken: 'Backtick'),
    BarKey.text(r'\', spoken: 'Backslash'),
    BarKey.text('_', spoken: 'Underscore'),
    BarKey.text('=', spoken: 'Equals'),
    BarKey.text('*', spoken: 'Star'),
    //
    BarKey.text(':', spoken: 'Colon'),
    BarKey.text(';', spoken: 'Semicolon'),
    BarKey.text("'", spoken: 'Quote'),
    BarKey.text('"', spoken: 'Double quote'),
    BarKey.text(r'$', spoken: 'Dollar'),
    BarKey.text('&', spoken: 'And'),
    BarKey.hold('Shift', Modifier.shift),
  ],
  [
    BarKey.text('<', spoken: 'Less than'),
    BarKey.text('>', spoken: 'Greater than'),
    BarKey.text('(', spoken: 'Open bracket'),
    BarKey.text(')', spoken: 'Close bracket'),
    BarKey.text('[', spoken: 'Open square bracket'),
    BarKey.text(']', spoken: 'Close square bracket'),
    BarKey.special('Ins', TerminalKey.insert, spoken: 'Insert'),
    //
    BarKey.text('{', spoken: 'Open brace'),
    BarKey.text('}', spoken: 'Close brace'),
    BarKey.text('#', spoken: 'Hash'),
    BarKey.text('%', spoken: 'Percent'),
    BarKey.text('!', spoken: 'Exclamation mark'),
    BarKey.text('+', spoken: 'Plus'),
    BarKey.special('Del', TerminalKey.delete, spoken: 'Delete', repeats: true),
  ],
  [
    BarKey.special('F1', TerminalKey.f1),
    BarKey.special('F2', TerminalKey.f2),
    BarKey.special('F3', TerminalKey.f3),
    BarKey.special('F4', TerminalKey.f4),
    BarKey.special('F5', TerminalKey.f5),
    BarKey.special('F6', TerminalKey.f6),
    _esc,
    //
    BarKey.special('F7', TerminalKey.f7),
    BarKey.special('F8', TerminalKey.f8),
    BarKey.special('F9', TerminalKey.f9),
    BarKey.special('F10', TerminalKey.f10),
    BarKey.special('F11', TerminalKey.f11),
    BarKey.special('F12', TerminalKey.f12),
    BarKey.special('Tab', TerminalKey.tab),
  ],
];

/// The keys a phone keyboard lacks, in two rows above it. A swipe sideways
/// brings the next ones.
class KeyBar extends StatefulWidget {
  const KeyBar({
    super.key,
    required this.enabled,
    required this.latches,
    required this.onKey,
    required this.onText,
    required this.onAction,
    this.pages = terminalKeyPages,
  });

  final bool enabled;
  final Latches latches;
  final void Function(TerminalKey key) onKey;
  final void Function(String text) onText;
  final void Function(String action) onAction;
  final List<List<BarKey>> pages;

  static const rowHeight = 46.0;

  @override
  State<KeyBar> createState() => _KeyBarState();
}

class _KeyBarState extends State<KeyBar> {
  final _pages = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _press(BarKey k) {
    if (k.modifier != null) return widget.latches.tap(k.modifier!);
    if (k.key != null) return widget.onKey(k.key!);
    if (k.text != null) return widget.onText(k.text!);
    if (k.action != null) widget.onAction(k.action!);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Sideways there is little height: one row, and the rest by swiping.
    final low = MediaQuery.sizeOf(context).height < 480;
    final pages = low
        ? [
            for (final page in widget.pages) ...[page.sublist(7), page.sublist(0, 7)],
          ]
        : widget.pages;
    return Material(
      color: p.surface,
      child: SafeArea(
        top: false,
        // The bar never takes focus, so the keyboard stays with the terminal.
        child: ExcludeFocus(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: low ? KeyBar.rowHeight : KeyBar.rowHeight * 2,
                child: PageView.builder(
                  controller: _pages,
                  itemCount: pages.length,
                  onPageChanged: (i) => setState(() => _page = i),
                  itemBuilder: (context, i) => Column(
                    children: [
                      for (var at = 0; at < pages[i].length; at += 7)
                        Expanded(
                          child: Row(
                            children: [
                              for (final k in pages[i].skip(at).take(7))
                                Expanded(
                                  child: _Key(
                                    k,
                                    enabled: widget.enabled,
                                    latches: widget.latches,
                                    onPress: () => _press(k),
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < pages.length; i++)
                        Container(
                          width: 5,
                          height: 5,
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i == _page ? p.textPrimary : p.hairline,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Key extends StatefulWidget {
  const _Key(this.k, {required this.enabled, required this.latches, required this.onPress});

  final BarKey k;
  final bool enabled;
  final Latches latches;
  final VoidCallback onPress;

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> {
  Timer? _repeat;
  bool _down = false;

  @override
  void didUpdateWidget(_Key old) {
    super.didUpdateWidget(old);
    if (!widget.enabled) _stop();
  }

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  void _start() {
    setState(() => _down = true);
    if (!widget.k.repeats) return;
    _repeat = Timer(const Duration(milliseconds: 400), () {
      _repeat = Timer.periodic(const Duration(milliseconds: 60), (_) => widget.onPress());
    });
  }

  void _stop() {
    _repeat?.cancel();
    _repeat = null;
    if (_down && mounted) setState(() => _down = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, k = widget.k;
    return ListenableBuilder(
      listenable: widget.latches,
      builder: (context, _) {
        final latch = k.modifier == null ? Latch.off : widget.latches[k.modifier!];
        final on = latch != Latch.off;
        final fg = !widget.enabled ? p.textMuted : (on ? p.onInk : p.textPrimary);
        return Semantics(
          button: true,
          enabled: widget.enabled,
          toggled: k.modifier == null ? null : on,
          label: '${k.spoken ?? k.label}${latch == Latch.locked ? ', locked' : ''}',
          onTap: widget.enabled ? widget.onPress : null,
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.enabled ? (_) => _start() : null,
            onTapCancel: _stop,
            onTapUp: widget.enabled
                ? (_) {
                    _stop();
                    unawaited(HapticFeedback.selectionClick());
                    widget.onPress();
                  }
                : null,
            // Held long enough to repeat, the tap itself is over.
            onLongPress: widget.enabled && k.repeats ? () {} : null,
            onLongPressEnd: k.repeats ? (_) => _stop() : null,
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: on ? p.ink : (_down ? p.hairline : p.surface),
                  borderRadius: Radii.controlAll,
                  border: Border.all(color: p.hairline),
                ),
                child: Center(
                  child: k.icon != null
                      ? Icon(k.icon, size: 16, color: fg)
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              k.label,
                              maxLines: 1,
                              textScaler: TextScaler.noScaling,
                              style: mono(context, size: 12.5, color: fg),
                            ),
                            if (latch == Latch.locked) Icon(Ic.lock, size: 9, color: fg),
                          ],
                        ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
