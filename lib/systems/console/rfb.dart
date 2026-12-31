import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/api/api_exception.dart';
import 'des.dart';

/// The picture, keyboard and mouse of a virtual machine, over the VNC
/// protocol (RFB 3.8) as QEMU speaks it.
class RfbClient {
  RfbClient(Stream<List<int>> input, this._send, {required this.password, this.onDone}) : _in = _Reader(input) {
    unawaited(_run());
  }

  final _Reader _in;
  final void Function(List<int> bytes) _send;
  final String password;
  final void Function(Object? error)? onDone;

  /// Called after the picture changed.
  void Function()? onFrame;

  /// Called when the picture got another size.
  void Function()? onSize;
  void Function()? onBell;
  void Function(String text)? onClipboard;

  int width = 0;
  int height = 0;
  String name = '';

  /// Four bytes for each pixel: blue, green, red and an alpha of 255.
  Uint8List pixels = Uint8List(0);

  /// The pointer as the guest draws it, or null for none.
  RfbCursor? cursor;

  /// The guest's pointer takes positions. Without that it only takes moves.
  bool absolute = true;
  bool ready = false;

  /// It takes scan codes, so that every key works in every layout.
  bool _scancodes = false;

  /// Its clipboard can be read and written.
  bool clipboard = false;
  String _clip = '';

  bool _over = false;
  Timer? _idle;
  final _inflate = RawZLibFilter.inflateFilter();
  final _busy = Stopwatch()..start();

  void close() {
    _over = true;
    _idle?.cancel();
    _in.close();
  }

  Future<void> _run() async {
    Object? error;
    try {
      await _hello();
      ready = true;
      onSize?.call();
      _ask(all: true);
      // The server ends a picture nobody asks for after a quarter of an hour.
      _idle = Timer.periodic(const Duration(seconds: 60), (_) => _ask());
      while (!_over) {
        await _message();
        await _breathe();
      }
    } on _Ended {
      error = ready ? null : const ProtocolException('The screen closed before it opened');
    } catch (e) {
      error = e;
    }
    _idle?.cancel();
    if (!_over) {
      _over = true;
      onDone?.call(error);
    }
  }

  /// Lets the app draw and answer touches between areas. What is here already
  /// is read without a pause otherwise, however much it is.
  Future<void> _breathe() async {
    if (_busy.elapsedMilliseconds < 10) return;
    await Future<void>.delayed(Duration.zero);
    _busy.reset();
  }

  Future<void> _hello() async {
    final theirs = ascii.decode(await _in.take(12), allowInvalid: true);
    if (!theirs.startsWith('RFB ')) throw const ProtocolException('That is no VNC screen');
    _send(ascii.encode('RFB 003.008\n'));
    final n = (await _in.take(1))[0];
    if (n == 0) throw ProtocolException(await _reason());
    final kinds = await _in.take(n);
    if (kinds.contains(2)) {
      _send([2]);
      _send(vncResponse(await _in.take(16), latin1.encode(password)));
    } else if (kinds.contains(1)) {
      _send([1]);
    } else {
      throw const ProtocolException('The screen wants a sign-in the app doesn’t know');
    }
    if (await _in.u32() != 0) throw AuthException(await _reason(), status: 401);
    // Share the screen: others who watch it stay connected.
    _send([1]);
    final w = await _in.u16(), h = await _in.u16();
    await _in.take(16);
    name = await _words();
    _size(w, h);
    // 32 bits, blue first, which is how QEMU has it itself.
    _send([0, 0, 0, 0, 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0]);
    const encodings = [16, 5, 0, 1, -308, -223, -239, -258, -261, -257, -1063131698];
    final b = ByteData(4 + encodings.length * 4)
      ..setUint8(0, 2)
      ..setUint16(2, encodings.length);
    for (final (i, e) in encodings.indexed) {
      b.setInt32(4 + i * 4, e);
    }
    _send(b.buffer.asUint8List());
  }

  Future<String> _reason() async {
    final text = await _words();
    return text.isEmpty ? 'The screen refused the connection' : text;
  }

  /// A short text with its length in front. What is longer is left out.
  Future<String> _words() async {
    final n = await _in.u32(), kept = math.min(n, 300);
    final text = utf8.decode(await _in.take(kept), allowMalformed: true);
    await _in.skip(n - kept);
    return text;
  }

  /// The most of the guest's clipboard that is taken. The app tells QEMU the
  /// same number.
  static const _maxClip = 1 << 20;

  /// The largest pointer that is drawn.
  static const _maxCursor = 512;

  void _size(int w, int h) {
    if (w == width && h == height && pixels.isNotEmpty) return;
    // Nothing real is larger, and a broken stream shouldn't fill the memory.
    if (w > 16384 || h > 16384 || w * h > 16 * 1024 * 1024) throw const ProtocolException('The screen is too large');
    width = w;
    height = h;
    pixels = Uint8List(w * h * 4);
    for (var i = 3; i < pixels.length; i += 4) {
      pixels[i] = 255;
    }
    if (ready) onSize?.call();
  }

  void _ask({bool all = false}) {
    if (_over || !ready) return;
    final b = ByteData(10)
      ..setUint8(0, 3)
      ..setUint8(1, all ? 0 : 1)
      ..setUint16(6, width)
      ..setUint16(8, height);
    _send(b.buffer.asUint8List());
  }

  Future<void> _message() async {
    switch (await _in.u8()) {
      case 0:
        await _in.take(1);
        final n = await _in.u16();
        final w = width, h = height;
        for (var i = 0; i < n; i++) {
          if (!await _rect()) break;
          await _breathe();
        }
        onFrame?.call();
        _ask(all: w != width || h != height);
      case 1:
        await _in.take(3);
        await _in.take(await _in.u16() * 6);
      case 2:
        onBell?.call();
      case 3:
        await _in.take(3);
        final n = (await _in.u32()).toSigned(32);
        if (n.abs() > _maxClip + 64 * 1024) {
          await _in.skip(n.abs());
        } else if (n >= 0) {
          onClipboard?.call(latin1.decode(await _in.take(n)));
        } else {
          _extended(await _in.take(-n));
        }
      case final t:
        throw ProtocolException('The screen sent something unknown ($t)');
    }
  }

  /// Reads one changed area. False after the last one of an update.
  Future<bool> _rect() async {
    final x = await _in.u16(), y = await _in.u16(), w = await _in.u16(), h = await _in.u16();
    final kind = (await _in.u32()).toSigned(32);
    if (kind >= 0 && (x + w > width || y + h > height)) {
      throw const ProtocolException('The screen sent a picture outside its size');
    }
    switch (kind) {
      case 0:
        _blit(await _in.take(w * h * 4), x, y, w, h);
      case 1:
        _copy(await _in.u16(), await _in.u16(), x, y, w, h);
      case 5:
        await _hextile(x, y, w, h);
      case 16:
        final packed = await _in.u32(), most = _zrleMost(w, h);
        // Compression never makes it much larger than it was.
        if (packed > most + most ~/ 100 + 1024) throw const ProtocolException('The screen sent a broken picture');
        _zrle(await _in.take(packed), x, y, w, h);
      case -224:
        return false;
      case -223:
        _size(w, h);
      case -308:
        final screens = await _in.u8();
        await _in.take(3 + screens * 16);
        // y tells whether a wish for another size was refused.
        if (y == 0 || x != 1) _size(w, h);
      case -239:
        if (w > _maxCursor || h > _maxCursor) throw const ProtocolException('The screen sent a pointer too large');
        final data = await _in.take(w * h * 4), mask = await _in.take(((w + 7) ~/ 8) * h);
        cursor = w == 0 || h == 0 ? null : RfbCursor._(data, mask, w, h, x, y);
      case -257:
        absolute = x != 0;
      case -258:
        _scancodes = true;
      case -261:
        await _in.take(1);
      case _:
        throw ProtocolException('The screen sent a picture in an unknown form ($kind)');
    }
    return true;
  }

  void _blit(Uint8List data, int x, int y, int w, int h) {
    for (var row = 0; row < h; row++) {
      final to = ((y + row) * width + x) * 4;
      pixels.setRange(to, to + w * 4, data, row * w * 4);
      for (var i = to + 3; i < to + w * 4; i += 4) {
        pixels[i] = 255;
      }
    }
  }

  void _copy(int fx, int fy, int x, int y, int w, int h) {
    if (fx + w > width || fy + h > height) return;
    final rows = [for (var i = 0; i < h; i++) i];
    // From the bottom when the target is lower, so nothing is overwritten
    // before it is read.
    for (final r in y > fy ? rows.reversed : rows) {
      final from = ((fy + r) * width + fx) * 4, to = ((y + r) * width + x) * 4;
      pixels.setRange(to, to + w * 4, Uint8List.fromList(Uint8List.sublistView(pixels, from, from + w * 4)));
    }
  }

  void _fill(int x, int y, int w, int h, int b, int g, int r) {
    if (x + w > width || y + h > height) return;
    for (var row = y; row < y + h; row++) {
      var i = (row * width + x) * 4;
      for (var c = 0; c < w; c++) {
        pixels[i++] = b;
        pixels[i++] = g;
        pixels[i++] = r;
        pixels[i++] = 255;
      }
    }
  }

  Future<void> _hextile(int x, int y, int w, int h) async {
    var back = Uint8List(4), fore = Uint8List(4);
    for (var ty = y; ty < y + h; ty += 16) {
      for (var tx = x; tx < x + w; tx += 16) {
        final tw = math.min(16, x + w - tx), th = math.min(16, y + h - ty);
        final f = await _in.u8();
        if (f & 1 != 0) {
          _blit(await _in.take(tw * th * 4), tx, ty, tw, th);
          continue;
        }
        if (f & 2 != 0) back = await _in.take(4);
        if (f & 4 != 0) fore = await _in.take(4);
        _fill(tx, ty, tw, th, back[0], back[1], back[2]);
        if (f & 8 == 0) continue;
        final n = await _in.u8(), coloured = f & 16 != 0;
        final data = await _in.take(n * (coloured ? 6 : 2));
        for (var i = 0; i < n; i++) {
          var at = i * (coloured ? 6 : 2);
          var c = fore;
          if (coloured) {
            c = Uint8List.sublistView(data, at, at + 4);
            at += 4;
          }
          _fill(
            tx + (data[at] >> 4),
            ty + (data[at] & 15),
            (data[at + 1] >> 4) + 1,
            (data[at + 1] & 15) + 1,
            c[0],
            c[1],
            c[2],
          );
        }
      }
    }
  }

  /// The most bytes an area can take before compression: a colour and a
  /// length for every pixel, and a palette for each square.
  static int _zrleMost(int w, int h) => w * h * 4 + ((w + 63) ~/ 64) * ((h + 63) ~/ 64) * 400;

  /// Squares of 64 pixels, each packed in the way that is smallest, and all
  /// of them in one compressed stream that lasts for the whole connection.
  void _zrle(Uint8List packed, int x, int y, int w, int h) {
    final d = _unpack(_inflate, packed, _zrleMost(w, h));
    if (d == null) throw const ProtocolException('The screen sent a broken picture');
    var at = 0;
    for (var ty = y; ty < y + h; ty += 64) {
      for (var tx = x; tx < x + w; tx += 64) {
        final tw = math.min(64, x + w - tx), th = math.min(64, y + h - ty), n = tw * th;
        final kind = d[at++];
        if (kind == 0) {
          for (var row = 0; row < th; row++) {
            var i = ((ty + row) * width + tx) * 4;
            for (var c = 0; c < tw; c++) {
              pixels[i++] = d[at++];
              pixels[i++] = d[at++];
              pixels[i++] = d[at++];
              pixels[i++] = 255;
            }
          }
        } else if (kind == 1) {
          _fill(tx, ty, tw, th, d[at], d[at + 1], d[at + 2]);
          at += 3;
        } else if (kind <= 16) {
          final palette = at;
          at += kind * 3;
          final bits = kind == 2
              ? 1
              : kind <= 4
              ? 2
              : 4;
          for (var row = 0; row < th; row++) {
            var i = ((ty + row) * width + tx) * 4, left = 0, byte = 0;
            for (var c = 0; c < tw; c++) {
              if (left == 0) {
                byte = d[at++];
                left = 8;
              }
              left -= bits;
              final p = palette + (byte >> left & ((1 << bits) - 1)) * 3;
              pixels[i++] = d[p];
              pixels[i++] = d[p + 1];
              pixels[i++] = d[p + 2];
              pixels[i++] = 255;
            }
          }
        } else if (kind >= 128) {
          // Runs of one colour, straight or from a palette.
          final palette = at, size = kind - 128;
          at += size * 3;
          for (var done = 0; done < n;) {
            var p = at, run = 1, long = true;
            if (size == 0) {
              at += 3;
            } else {
              final index = d[at++];
              p = palette + (index & 127) * 3;
              long = index & 128 != 0;
            }
            if (long) {
              int more;
              do {
                more = d[at++];
                run += more;
              } while (more == 255);
            }
            for (var i = 0; i < run && done < n; i++, done++) {
              final to = ((ty + done ~/ tw) * width + tx + done % tw) * 4;
              pixels[to] = d[p];
              pixels[to + 1] = d[p + 1];
              pixels[to + 2] = d[p + 2];
              pixels[to + 3] = 255;
            }
          }
        } else {
          throw const ProtocolException('The screen sent a broken picture');
        }
      }
    }
  }

  /// What [filter] makes of [packed], or null when that is more than [most]
  /// bytes. A few bytes can stand for gigabytes.
  static Uint8List? _unpack(RawZLibFilter filter, Uint8List packed, int most) {
    filter.process(packed, 0, packed.length);
    final parts = BytesBuilder(copy: false);
    for (List<int>? out; (out = filter.processed(flush: true)) != null;) {
      parts.add(out!);
      if (parts.length > most) return null;
    }
    return parts.takeBytes();
  }

  // Keyboard and mouse --------------------------------------------------------

  /// Presses or lets go of a key: [code] is its place on the keyboard,
  /// [keysym] what it means.
  void key(int code, int keysym, {required bool down}) {
    if (!ready || _over) return;
    if (_scancodes && code != 0) {
      final b = ByteData(12)
        ..setUint8(0, 255)
        ..setUint16(2, down ? 1 : 0)
        ..setUint32(4, keysym)
        ..setUint32(8, code);
      _send(b.buffer.asUint8List());
    } else {
      final b = ByteData(8)
        ..setUint8(0, 4)
        ..setUint8(1, down ? 1 : 0)
        ..setUint32(4, keysym);
      _send(b.buffer.asUint8List());
    }
  }

  /// Moves the pointer to a place and holds [buttons]: 1 left, 2 middle,
  /// 4 right, 8 and 16 the wheel.
  void pointer(int x, int y, int buttons, {int dx = 0, int dy = 0}) {
    if (!ready || _over) return;
    final b = ByteData(6)
      ..setUint8(0, 5)
      ..setUint8(1, buttons)
      ..setUint16(2, absolute ? x.clamp(0, math.max(0, width - 1)) : 0x7fff + dx.clamp(-1000, 1000))
      ..setUint16(4, absolute ? y.clamp(0, math.max(0, height - 1)) : 0x7fff + dy.clamp(-1000, 1000));
    _send(b.buffer.asUint8List());
  }

  // Clipboard -----------------------------------------------------------------

  static const _text = 1, _caps = 1 << 24, _request = 1 << 25, _notify = 1 << 27, _provide = 1 << 28;

  void _extended(Uint8List data) {
    if (data.length < 4) return;
    final flags = ByteData.sublistView(data).getUint32(0);
    if (flags & _caps != 0) {
      clipboard = true;
      _clipMessage(
        _caps | _text | _request | _notify | _provide,
        (ByteData(4)..setUint32(0, _maxClip)).buffer.asUint8List(),
      );
    } else if (flags & _notify != 0) {
      if (flags & _text != 0) _clipMessage(_request | _text);
    } else if (flags & _request != 0) {
      final body = utf8.encode('${_clip.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n')}\u0000');
      _clipMessage(
        _provide | _text,
        zlib.encode([...(ByteData(4)..setUint32(0, body.length)).buffer.asUint8List(), ...body]),
      );
    } else if (flags & _provide != 0 && flags & _text != 0) {
      final Uint8List? plain;
      try {
        plain = _unpack(RawZLibFilter.inflateFilter(), Uint8List.sublistView(data, 4), _maxClip + 4);
      } on FormatException {
        return;
      }
      if (plain == null || plain.length < 4) return;
      final n = ByteData.sublistView(plain).getUint32(0);
      if (n > plain.length - 4) return;
      onClipboard?.call(
        utf8.decode(plain.sublist(4, 4 + n), allowMalformed: true).replaceAll('\u0000', '').replaceAll('\r\n', '\n'),
      );
    }
  }

  void _clipMessage(int flags, [List<int> body = const []]) {
    final b = ByteData(12)
      ..setUint8(0, 6)
      ..setInt32(4, -(4 + body.length))
      ..setUint32(8, flags);
    _send([...b.buffer.asUint8List(), ...body]);
  }

  /// Puts [text] into the guest's clipboard.
  void copyIn(String text) {
    _clip = text;
    if (clipboard) _clipMessage(_notify | _text);
  }
}

class RfbCursor {
  RfbCursor._(Uint8List data, Uint8List mask, this.width, this.height, this.hotX, this.hotY)
    : pixels = Uint8List.fromList(data) {
    final line = (width + 7) ~/ 8;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final i = (y * width + x) * 4, on = mask[y * line + x ~/ 8] >> (7 - x % 8) & 1 == 1;
        if (on) {
          pixels[i + 3] = 255;
        } else {
          pixels.fillRange(i, i + 4, 0);
        }
      }
    }
  }

  final Uint8List pixels;
  final int width, height, hotX, hotY;
}

class _Ended implements Exception {}

/// Takes exact numbers of bytes from a stream that comes in any pieces.
class _Reader {
  _Reader(Stream<List<int>> input) {
    _sub = input.listen(
      (d) {
        if (d.isEmpty) return;
        _pieces.add(d is Uint8List ? d : Uint8List.fromList(d));
        _held += d.length;
        // Held back at the server while the app is busy with what is here.
        if (_held > _most && _waiting == null) _sub.pause();
        _wake();
      },
      onDone: () {
        _done = true;
        _wake();
      },
      onError: (Object e) {
        _error = e;
        _wake();
      },
      cancelOnError: true,
    );
  }

  /// How much may wait here before the stream is paused.
  static const _most = 8 * 1024 * 1024;

  late final StreamSubscription<List<int>> _sub;
  final _pieces = <Uint8List>[];
  int _at = 0, _held = 0;
  bool _done = false;
  Object? _error;
  Completer<void>? _waiting;

  void _wake() {
    _waiting?.complete();
    _waiting = null;
  }

  void close() {
    _done = true;
    unawaited(_sub.cancel());
    _wake();
  }

  Future<Uint8List> take(int n) async {
    if (n > 256 * 1024 * 1024) throw const ProtocolException('The screen sent too much at once');
    while (_held < n) {
      if (_error != null) throw _error!;
      if (_done) throw _Ended();
      while (_sub.isPaused) {
        _sub.resume();
      }
      await (_waiting = Completer<void>()).future;
    }
    if (n == 0) return Uint8List(0);
    final first = _pieces.first;
    if (first.length - _at >= n) {
      final out = Uint8List.sublistView(first, _at, _at + n);
      _advance(n);
      return out;
    }
    final out = Uint8List(n);
    for (var filled = 0; filled < n;) {
      final p = _pieces.first, part = math.min(n - filled, p.length - _at);
      out.setRange(filled, filled + part, p, _at);
      filled += part;
      _advance(part);
    }
    return out;
  }

  /// Drops [n] bytes as they come.
  Future<void> skip(int n) async {
    for (var left = n; left > 0;) {
      final part = math.min(left, 64 * 1024);
      await take(part);
      left -= part;
    }
  }

  void _advance(int n) {
    _at += n;
    _held -= n;
    if (_at >= _pieces.first.length) {
      _pieces.removeAt(0);
      _at = 0;
    }
  }

  Future<int> u8() async => (await take(1))[0];
  Future<int> u16() async => ByteData.sublistView(await take(2)).getUint16(0);
  Future<int> u32() async => ByteData.sublistView(await take(4)).getUint32(0);
}
