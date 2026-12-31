import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart' show TerminalKey;

/// A key of a PC keyboard: its scan code and what it means to X11.
typedef PcKey = (int code, int keysym);

const shiftKey = (0x2a, 0xffe1);
const ctrlKey = (0x1d, 0xffe3);
const altKey = (0x38, 0xffe9);
const winKey = (0xdb, 0xffeb);
const deleteKey = (0xd3, 0xffff);
const printKey = (0xb7, 0xff61);
const menuKey = (0xdd, 0xff67);

const pcKeys = <TerminalKey, PcKey>{
  TerminalKey.escape: (0x01, 0xff1b),
  TerminalKey.backspace: (0x0e, 0xff08),
  TerminalKey.tab: (0x0f, 0xff09),
  TerminalKey.enter: (0x1c, 0xff0d),
  TerminalKey.home: (0xc7, 0xff50),
  TerminalKey.arrowUp: (0xc8, 0xff52),
  TerminalKey.pageUp: (0xc9, 0xff55),
  TerminalKey.arrowLeft: (0xcb, 0xff51),
  TerminalKey.arrowRight: (0xcd, 0xff53),
  TerminalKey.end: (0xcf, 0xff57),
  TerminalKey.arrowDown: (0xd0, 0xff54),
  TerminalKey.pageDown: (0xd1, 0xff56),
  TerminalKey.insert: (0xd2, 0xff63),
  TerminalKey.delete: deleteKey,
  TerminalKey.f1: (0x3b, 0xffbe),
  TerminalKey.f2: (0x3c, 0xffbf),
  TerminalKey.f3: (0x3d, 0xffc0),
  TerminalKey.f4: (0x3e, 0xffc1),
  TerminalKey.f5: (0x3f, 0xffc2),
  TerminalKey.f6: (0x40, 0xffc3),
  TerminalKey.f7: (0x41, 0xffc4),
  TerminalKey.f8: (0x42, 0xffc5),
  TerminalKey.f9: (0x43, 0xffc6),
  TerminalKey.f10: (0x44, 0xffc7),
  TerminalKey.f11: (0x57, 0xffc8),
  TerminalKey.f12: (0x58, 0xffc9),
};

/// The keyboard layouts a guest can be set to. Each names what the keys of a
/// US keyboard type there, plain and with Shift, and with AltGr.
enum GuestLayout {
  us('US English', _us, _usShift, {}),
  uk(
    'UK English',
    "`1234567890-=qwertyuiop[]asdfghjkl;'#zxcvbnm,./\\",
    '¬!"£\$%^&*()_+QWERTYUIOP{}ASDFGHJKL:@~ZXCVBNM<>?|',
    {'€': '4'},
  ),
  de(
    'German',
    '^1234567890ß´qwertzuiopü+asdfghjklöä#yxcvbnm,.-<',
    '°!"§\$%&/()=?`QWERTZUIOPÜ*ASDFGHJKLÖÄ\'YXCVBNM;:_>',
    {'@': 'q', '€': 'e', '{': '7', '[': '8', ']': '9', '}': '0', r'\': 'ß', '~': '+', '|': '<'},
  ),
  fr(
    'French',
    '²&é"\'(-è_çà)=azertyuiop^\$qsdfghjklmù*wxcvbn,;:!<',
    '~1234567890°+AZERTYUIOP¨£QSDFGHJKLM%µWXCVBN?./§>',
    {
      '~': 'é',
      '#': '"',
      '{': "'",
      '[': '(',
      '|': '-',
      '`': 'è',
      r'\': '_',
      '^': 'ç',
      '@': 'à',
      ']': ')',
      '}': '=',
      '€': 'e',
    },
  ),
  es(
    'Spanish',
    "º1234567890'¡qwertyuiop`+asdfghjklñ´çzxcvbnm,.-<",
    'ª!"·\$%&/()=?¿QWERTYUIOP^*ASDFGHJKLÑ¨ÇZXCVBNM;:_>',
    {'@': '2', '#': '3', '€': 'e', '[': '`', ']': '+', '{': '´', '}': 'ç', r'\': 'º', '|': '1', '~': '4'},
  );

  const GuestLayout(this.label, this.plain, this.shifted, this.altGr);
  final String label;
  final String plain;
  final String shifted;

  /// Characters typed with AltGr and the key that types the other one.
  final Map<String, String> altGr;

  static const _us = "`1234567890-=qwertyuiop[]asdfghjkl;'\\zxcvbnm,./";
  static const _usShift = '~!@#\$%^&*()_+QWERTYUIOP{}ASDFGHJKL:"|ZXCVBNM<>?';

  /// Scan codes in the order the layouts are written.
  static const _codes = [
    0x29, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, //
    0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x1b,
    0x1e, 0x1f, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x2b,
    0x2c, 0x2d, 0x2e, 0x2f, 0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x56,
  ];

  /// How this layout types [char], or null when it can't.
  ({int code, bool shift, bool altGr})? find(String char) {
    if (char == ' ') return (code: 0x39, shift: false, altGr: false);
    var i = plain.indexOf(char);
    if (i >= 0) return (code: _codes[i], shift: false, altGr: false);
    i = shifted.indexOf(char);
    if (i >= 0) return (code: _codes[i], shift: true, altGr: false);
    final other = altGr[char];
    return other == null ? null : (code: _codes[plain.indexOf(other)], shift: false, altGr: true);
  }
}

/// The X11 name of a character.
int keysymOf(String char) {
  final c = char.runes.first;
  return c < 0x100 ? c : 0x1000000 + c;
}

/// The special keys of a real keyboard on the phone.
final hardwareKeys = <LogicalKeyboardKey, PcKey>{
  LogicalKeyboardKey.escape: pcKeys[TerminalKey.escape]!,
  LogicalKeyboardKey.backspace: pcKeys[TerminalKey.backspace]!,
  LogicalKeyboardKey.tab: pcKeys[TerminalKey.tab]!,
  LogicalKeyboardKey.enter: pcKeys[TerminalKey.enter]!,
  LogicalKeyboardKey.numpadEnter: (0x9c, 0xff8d),
  LogicalKeyboardKey.home: pcKeys[TerminalKey.home]!,
  LogicalKeyboardKey.end: pcKeys[TerminalKey.end]!,
  LogicalKeyboardKey.pageUp: pcKeys[TerminalKey.pageUp]!,
  LogicalKeyboardKey.pageDown: pcKeys[TerminalKey.pageDown]!,
  LogicalKeyboardKey.insert: pcKeys[TerminalKey.insert]!,
  LogicalKeyboardKey.delete: deleteKey,
  LogicalKeyboardKey.arrowUp: pcKeys[TerminalKey.arrowUp]!,
  LogicalKeyboardKey.arrowDown: pcKeys[TerminalKey.arrowDown]!,
  LogicalKeyboardKey.arrowLeft: pcKeys[TerminalKey.arrowLeft]!,
  LogicalKeyboardKey.arrowRight: pcKeys[TerminalKey.arrowRight]!,
  LogicalKeyboardKey.shiftLeft: shiftKey,
  LogicalKeyboardKey.shiftRight: (0x36, 0xffe2),
  LogicalKeyboardKey.controlLeft: ctrlKey,
  LogicalKeyboardKey.controlRight: (0x9d, 0xffe4),
  LogicalKeyboardKey.altLeft: altKey,
  LogicalKeyboardKey.altRight: (0xb8, 0xfe03),
  LogicalKeyboardKey.metaLeft: winKey,
  LogicalKeyboardKey.metaRight: (0xdc, 0xffec),
  LogicalKeyboardKey.contextMenu: menuKey,
  LogicalKeyboardKey.capsLock: (0x3a, 0xffe5),
  for (final (i, k) in const [
    LogicalKeyboardKey.f1, LogicalKeyboardKey.f2, LogicalKeyboardKey.f3, LogicalKeyboardKey.f4, //
    LogicalKeyboardKey.f5, LogicalKeyboardKey.f6, LogicalKeyboardKey.f7, LogicalKeyboardKey.f8,
    LogicalKeyboardKey.f9, LogicalKeyboardKey.f10, LogicalKeyboardKey.f11, LogicalKeyboardKey.f12,
  ].indexed)
    k: (i < 10 ? 0x3b + i : 0x57 + i - 10, 0xffbe + i),
};
