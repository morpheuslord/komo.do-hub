import 'package:flutter/foundation.dart';
import 'package:xterm/xterm.dart';

/// Ctrl with a character: letters and `@[\]^_` map to their control codes
/// (`code & 0x1f`), `?` to DEL and `/` to `^_`, as in xterm.
int? ctrlCode(int c) {
  if (c >= 0x61 && c <= 0x7a) return c & 0x1f; // a-z
  if (c >= 0x40 && c <= 0x5f) return c & 0x1f; // @, A-Z, [ \ ] ^ _
  if (c == 0x20) return 0; // space
  if (c == 0x3f) return 0x7f; // ?
  if (c == 0x2f) return 0x1f; // /
  return null;
}

/// What a special key sends to a program that expects an xterm, with its
/// modifiers. [app] is the cursor key mode that vim, nano and less turn on.
/// Null for keys that type a character.
String? keySequence(TerminalKey key, {bool shift = false, bool alt = false, bool ctrl = false, bool app = false}) {
  final m = 1 + (shift ? 1 : 0) + (alt ? 2 : 0) + (ctrl ? 4 : 0);
  final letter = switch (key) {
    TerminalKey.arrowUp => 'A',
    TerminalKey.arrowDown => 'B',
    TerminalKey.arrowRight => 'C',
    TerminalKey.arrowLeft => 'D',
    TerminalKey.home => 'H',
    TerminalKey.end => 'F',
    _ => null,
  };
  if (letter != null) return m > 1 ? '\x1b[1;$m$letter' : (app ? '\x1bO$letter' : '\x1b[$letter');
  final function = switch (key) {
    TerminalKey.f1 => 'P',
    TerminalKey.f2 => 'Q',
    TerminalKey.f3 => 'R',
    TerminalKey.f4 => 'S',
    _ => null,
  };
  if (function != null) return m > 1 ? '\x1b[1;$m$function' : '\x1bO$function';
  final number = switch (key) {
    TerminalKey.insert => 2,
    TerminalKey.delete => 3,
    TerminalKey.pageUp => 5,
    TerminalKey.pageDown => 6,
    TerminalKey.f5 => 15,
    TerminalKey.f6 => 17,
    TerminalKey.f7 => 18,
    TerminalKey.f8 => 19,
    TerminalKey.f9 => 20,
    TerminalKey.f10 => 21,
    TerminalKey.f11 => 23,
    TerminalKey.f12 => 24,
    _ => null,
  };
  if (number != null) return m > 1 ? '\x1b[$number;$m~' : '\x1b[$number~';
  final before = alt ? '\x1b' : '';
  return switch (key) {
    TerminalKey.tab => shift ? '\x1b[Z' : '$before\t',
    TerminalKey.escape => '$before\x1b',
    TerminalKey.enter => '$before\r',
    TerminalKey.backspace => '$before${ctrl ? '\b' : '\x7f'}',
    _ => null,
  };
}

/// Sends the right sequences for keys of a keyboard, also a real one, where
/// xterm's own table has some wrong.
class AppInputHandler implements TerminalInputHandler {
  const AppInputHandler();

  @override
  String? call(TerminalKeyboardEvent e) =>
      keySequence(e.key, shift: e.shift, alt: e.alt, ctrl: e.ctrl, app: e.state.cursorKeysMode) ??
      const CascadeInputHandler([CtrlInputHandler(), AltInputHandler()])(e);
}

enum Latch { off, once, locked }

/// The last one, the Windows key, is only on the bar of a screen.
enum Modifier { shift, ctrl, alt, win }

/// Ctrl, Alt and Shift of the key bar: one tap holds a key for the next one,
/// two quick taps until it is tapped again.
class Latches extends ChangeNotifier {
  final _state = {for (final m in Modifier.values) m: Latch.off};
  Modifier? _last;
  DateTime _at = DateTime(0);

  Latch operator [](Modifier m) => _state[m]!;
  bool on(Modifier m) => _state[m] != Latch.off;

  void tap(Modifier m, {DateTime? now}) {
    final at = now ?? DateTime.now();
    final again = _last == m && at.difference(_at) < const Duration(milliseconds: 400);
    _state[m] = switch (_state[m]!) {
      Latch.off => Latch.once,
      Latch.once => again ? Latch.locked : Latch.off,
      Latch.locked => Latch.off,
    };
    _last = m;
    _at = at;
    notifyListeners();
  }

  /// Lets go of what was only held for one key.
  void used() {
    if (!_state.containsValue(Latch.once)) return;
    _state.updateAll((_, v) => v == Latch.once ? Latch.off : v);
    notifyListeners();
  }

  void clear() {
    _state.updateAll((_, _) => Latch.off);
    notifyListeners();
  }

  /// [typed] with the held modifiers on its first character. Keyboards can
  /// hand over a whole word at once.
  String apply(String typed) {
    if (typed.isEmpty || typed.startsWith('\x1b') || !_state.values.any((v) => v != Latch.off)) return typed;
    var head = typed.substring(0, 1);
    final rest = typed.substring(1);
    if (on(Modifier.shift)) head = head.toUpperCase();
    if (on(Modifier.ctrl)) {
      final code = ctrlCode(head.codeUnitAt(0));
      if (code != null) head = String.fromCharCode(code);
    }
    if (on(Modifier.alt)) head = '\x1b$head';
    used();
    return head + rest;
  }
}
