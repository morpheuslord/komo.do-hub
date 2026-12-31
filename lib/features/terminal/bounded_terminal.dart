import 'dart:math' as math;

import 'package:xterm/xterm.dart';

/// A [Terminal] for output the app can't vouch for.
///
/// Whatever runs in a shell decides what is printed: a log, a file or a
/// program someone else wrote. The terminal takes counts and sizes from that
/// output as they come, and a very large one keeps the app busy for minutes
/// or uses up its memory. This bounds them by the size of the screen, where
/// larger ones have no further effect.
class BoundedTerminal extends Terminal {
  BoundedTerminal({super.maxLines, super.platform, super.inputHandler});

  /// The longest title or other control string that is passed on.
  static const maxString = 4096;

  static const _esc = 0x1b, _bell = 0x07;

  bool _writing = false;
  _Scan _scan = _Scan.text;
  int _length = 0;

  @override
  void write(String data) {
    _writing = true;
    try {
      super.write(_closeStrings(data));
    } on Error {
      // A sequence the terminal can't carry out. The next output goes on.
    } finally {
      _writing = false;
    }
  }

  /// Ends a control string (`ESC ]`) that runs past [maxString]. The parser
  /// holds one back until its end comes, and reads it anew with every chunk.
  String _closeStrings(String data) {
    StringBuffer? out;
    var from = 0;
    for (var i = 0; i < data.length; i++) {
      final c = data.codeUnitAt(i);
      switch (_scan) {
        case _Scan.text:
          if (c == _esc) _scan = _Scan.escape;
        case _Scan.escape:
          _scan = c == 0x5d ? _Scan.string : (c == _esc ? _Scan.escape : _Scan.text);
          _length = 0;
        case _Scan.string:
          if (c == _bell) {
            _scan = _Scan.text;
          } else if (c == _esc) {
            _scan = _Scan.stringEscape;
          } else if (++_length > maxString) {
            (out ??= StringBuffer())
              ..write(data.substring(from, i))
              ..writeCharCode(_bell);
            from = i;
            _scan = _Scan.text;
          }
        case _Scan.stringEscape:
          _scan = _Scan.text;
      }
    }
    if (out == null) return data;
    out.write(data.substring(from));
    return out.toString();
  }

  int _rows(int n) => n.clamp(0, viewHeight);
  int _columns(int n) => n.clamp(0, viewWidth);

  /// The screen sets its own size. Output asking for another is ignored.
  @override
  void resize(int newWidth, int newHeight, [int? pixelWidth, int? pixelHeight]) {
    if (!_writing) super.resize(newWidth, newHeight, pixelWidth, pixelHeight);
  }

  @override
  void repeatPreviousCharacter(int count) =>
      super.repeatPreviousCharacter(math.min(math.max(count, 0), viewWidth * viewHeight));

  @override
  void insertLines(int amount) => super.insertLines(_rows(amount));

  @override
  void deleteLines(int amount) => super.deleteLines(_rows(amount));

  @override
  void scrollUp(int amount) => super.scrollUp(_rows(amount));

  @override
  void scrollDown(int amount) => super.scrollDown(_rows(amount));

  @override
  void deleteChars(int amount) => super.deleteChars(_columns(amount));

  @override
  void eraseChars(int amount) => super.eraseChars(_columns(amount));

  @override
  void insertBlankChars(int amount) => super.insertBlankChars(_columns(amount));
}

enum _Scan { text, escape, string, stringEscape }
