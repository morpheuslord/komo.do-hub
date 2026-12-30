import 'dart:math' as math;
import 'dart:ui';

import '../theme/tokens.dart';
import 'drawing.dart';
import 'iso.dart';

/// How Komodo sees a server.
enum Link {
  ok('connected'),

  /// Komodo can't reach it: the cable lies pulled out.
  lost('connection lost'),

  /// Turned off in Komodo: the lid is on.
  disabled('turned off in Komodo'),
  unknown('no data yet');

  const Link(this.words);
  final String words;
}

/// The readings a server drawing shows, in percent.
class ServerFigures {
  const ServerFigures({
    required this.name,
    this.link = Link.ok,
    this.cpu = 0,
    this.memory = 0,
    this.disk = 0,
    this.disks = const [],
    this.traffic = false,
  });

  final String name;
  final Link link;
  final double cpu;
  final double memory;
  final double disk;

  /// One fill for each disk.
  final List<double> disks;

  /// Whether anything goes in or out of its network.
  final bool traffic;

  bool get ok => link == Link.ok;

  Object get key =>
      (name, link, cpu.round(), memory.round(), disk.round(), Object.hashAll(disks.map((d) => d.round())), traffic);

  String get words =>
      ok ? 'CPU ${cpu.round()} percent, memory ${memory.round()} percent, disk ${disk.round()} percent' : link.words;
}

/// A server with its lid off. The fan and its ring show the CPU, the lit
/// sticks the memory, the bays the disks, and the cable the connection.
class ServerDrawing extends Drawing {
  const ServerDrawing(this.server);
  final ServerFigures server;

  static const _w = 128.0, _d = 92.0, _h = 19.0;

  @override
  Object get key => server.key;

  @override
  Rect get bounds =>
      const Rect.fromLTWH(-(_d + 14) * 0.866, -_h - 14, (_w + _d + 62) * 0.866, (_w + _d) * 0.5 + _h + 46);

  @override
  String get label => 'Drawing of ${server.name}: ${server.words}';

  /// From a slow turn when idle to two turns a second at full load.
  @override
  double get fanSpeed => server.ok ? 1 / math.max(0.5, 5 - server.cpu * 0.045) : 0;

  @override
  void draw(Pen pen) {
    final k = pen.inks, s = server, ok = s.ok;
    pen.halo(-6, -4, _w + 14, _d + 10, -5);
    for (final (x, y) in const [(6.0, _d - 5), (_w - 6, _d - 5), (_w - 6, 8.0)]) {
      pen.cylinder(x, y, -5, 4.4, 5);
    }
    final bays = s.disks.length.clamp(6, 8), bay = 88 / bays;
    pen.box(0, 0, 0, _w, _d, _h, onLeft: (f) => _front(f, k, bays, bay), onRight: (f) => _side(f, k));
    if (s.link == Link.disabled || s.link == Link.unknown) {
      _lid(pen);
    } else {
      _inside(pen, bays, bay);
    }
    _cable(pen, lid: !ok && s.link != Link.lost);
  }

  void _front(Face f, Inks k, int bays, double bay) {
    final s = server;
    f.frame(1.2, 1.2, _w - 2.4, _h - 2.4, k.low);
    for (var i = 0; i < bays; i++) {
      final u = 5 + i * bay;
      final v = i < s.disks.length ? s.disks[i] : null;
      f
        ..fill(u, 3, bay - 1.6, 13, v == null ? k.right : k.top)
        ..frame(u, 3, bay - 1.6, 13, k.low)
        ..line(u + 1.2, 4.6, u + bay - 2.8, 4.6, k.mid);
      if (v == null) {
        for (var j = 0; j < 4; j++) {
          f.line(u + 2, 7.4 + j * 2, u + bay - 3.6, 7.4 + j * 2, k.hair);
        }
      } else {
        for (var j = 0; j < 5; j++) {
          final lit = s.ok && v > j * 20;
          f.fill(u + 2, 13.4 - j * 1.75, bay - 5.6, 1.1, lit ? k.level(v, Metric.disk) : k.unlit);
        }
      }
      f.disc(u + bay - 3.2, 4.6, 0.5, k.mid);
    }
    for (var i = 0; i < 24; i++) {
      f.disc(97 + (i % 8) * 2.4, 11 + (i ~/ 8) * 2.1, 0.55, k.hole);
    }
    f
      ..ring(100, 6, 2.5, k.mid)
      ..disc(100, 6, 1, k.mid);
    if (s.ok || s.link == Link.lost) {
      f.fill(106, 4.4, 11, 3, s.ok ? k.ok : k.bad, r: 1.4);
    } else {
      f.frame(106, 4.4, 11, 3, k.low, r: 1.4);
    }
    for (final v in [4.5, 14.5]) {
      f.fill(120.4, v - 1.1, 4.4, 2.2, k.hole, r: 1.1);
    }
  }

  void _side(Face f, Inks k) {
    final ok = server.ok;
    f.frame(1.2, 1.2, _d - 2.4, _h - 2.4, k.low);
    for (final u in [10.0, 22.0]) {
      f
        ..fill(u, 5, 9, 8.4, k.hollow)
        ..frame(u, 5, 9, 8.4, k.mid)
        ..fill(u + 2.4, 5, 4.2, 1.6, k.casting)
        ..disc(u + 1.4, 15.4, 0.8, ok ? k.ok : k.unlit)
        ..disc(u + 7.6, 15.4, 0.8, ok && server.traffic ? k.ok : k.unlit);
    }
    for (var i = 0; i < 13; i++) {
      f.fill(40 + i * 3.7, 4.4, 1.6, 10.4, k.hole, r: 0.8);
    }
  }

  void _lid(Pen pen) {
    final k = pen.inks;
    final f = pen.top(0, 0, _h)..frame(3, 3, _w - 6, _d - 6, k.low, r: 2);
    for (var i = 0; i < 9; i++) {
      f.fill(20 + i * 5, 14, 2, 26, k.hole, r: 1);
    }
    for (final u in [6.0, _w / 2, _w - 6]) {
      for (final v in [6.0, _d - 6]) {
        f
          ..ring(u, v, 1.5, k.low)
          ..disc(u, v, 0.5, k.mid);
      }
    }
    f
      ..frame(84, 58, 30, 18, k.low)
      ..line(88, 63, 110, 63, k.low)
      ..line(88, 67, 104, 67, k.low)
      ..line(88, 71, 107, 71, k.low);
  }

  void _inside(Pen pen, int bays, double bay) {
    final k = pen.inks, s = server, ok = s.ok;
    const t = 2.4;
    pen.top(0, 0, _h).fill(t, t, _w - 2 * t, _d - 2 * t, k.hollow);
    final a = iso(t, t, _h), b = iso(_w - t, t, _h), c = iso(_w - t, _d - t, _h), d = iso(t, _d - t, _h);
    // The near walls hide whatever stands behind them.
    pen.canvas
      ..save()
      ..clipPath(Path()..addPolygon([d, Offset(d.dx, -200), Offset(b.dx, -200), b, c], true));
    pen.left(t, t, _h).fill(0, 0, _w - 2 * t, _h - 2, k.right);
    final back = pen.left(t, t, _h);
    for (var i = 0; i < 20; i++) {
      back.line(5 + i * 6, 0, 5 + i * 6, _h - 2, k.hair);
    }
    pen.right(t, _d - t, _h).fill(0, 0, _d - 2 * t, _h - 2, k.left);
    final board = pen.top(t, t, 2)..fill(0, 0, _w - 5, _d - 5, k.board);
    for (var i = 0; i < 7; i++) {
      board.outline(
        Path()
          ..moveTo(26 + i * 2, 66)
          ..lineTo(26 + i * 2, 54.0 - i)
          ..lineTo(66 + i * 2, 54.0 - i)
          ..lineTo(66 + i * 2, 44.0 - i),
        k.hair,
      );
    }
    for (var i = 0; i < 5; i++) {
      board.outline(
        Path()
          ..moveTo(100 + i * 3, 8)
          ..lineTo(100 + i * 3, 20 + i * 3)
          ..lineTo(122, 20 + i * 3),
        k.hair,
      );
    }
    // Power supply.
    pen.box(
      6,
      6,
      2,
      21,
      46,
      13,
      onTop: (f) {
        f
          ..ring(10.5, 12, 7, k.low)
          ..ring(10.5, 12, 4.6, k.low)
          ..disc(10.5, 12, 1.5, k.mid)
          ..frame(3.5, 24, 14, 17, k.low);
        for (final v in [28.0, 31.5, 35.0]) {
          f.line(6, v, 15, v, k.low);
        }
      },
      onLeft: (f) {
        for (var i = 0; i < 6; i++) {
          f.line(3 + i * 3, 2, 3 + i * 3, 11, k.low);
        }
      },
      onRight: (f) {
        for (var i = 0; i < 9; i++) {
          f.fill(5 + i * 4, 3, 1.6, 7, k.hole);
        }
      },
    );
    // CPU: heatsink fins, a fan and its ring.
    void fins(Face f) {
      for (var i = 0; i < 18; i++) {
        f.line(1.6 + i * 2.1, 0, 1.6 + i * 2.1, 8, k.low);
      }
    }

    pen
      ..box(35, 10, 2, 38, 38, 8, onLeft: fins, onRight: fins)
      ..cylinder(
        54,
        29,
        10,
        18,
        5,
        onTop: (f) {
          f.ring(0, 0, 16.2, k.unlit, width: 3);
          if (ok) f.arc(0, 0, 16.2, s.cpu / 100, k.level(s.cpu, Metric.cpu));
          f.disc(0, 0, 13.6, k.hollow);
        },
      );
    // Memory: eight sticks. A lit stick is used memory, the last one partly.
    for (var i = 0; i < 8; i++) {
      final x = 82 + i * 4.6;
      pen.box(
        x,
        10,
        2,
        2,
        40,
        12,
        onRight: (f) {
          for (var j = 0; j < 5; j++) {
            f.fill(3 + j * 7.2, 3, 5.2, 5.4, k.casting);
          }
        },
      );
      final lit = ok ? (s.memory / 12.5 - i).clamp(0.0, 1.0) : 0.0;
      if (lit > 0) pen.top(x, 10, 14).fill(0, 40 * (1 - lit), 2, 40 * lit, k.level(s.memory, Metric.memory));
    }
    for (final (x, y) in const [(33.0, 54.0), (39.0, 54.0), (45.0, 54.0), (76.0, 54.0)]) {
      pen.cylinder(x, y, 2, 1.9, 5, onTop: (f) => f.line(-1.2, 0, 1.2, 0, k.low));
    }
    pen
      ..box(
        86,
        53,
        2,
        13,
        9,
        2.4,
        onTop: (f) => f
          ..frame(1.5, 1.5, 10, 6, k.low)
          ..disc(3.4, 3.4, 0.6, k.mid),
      )
      ..box(
        5,
        64,
        2,
        90,
        25,
        14,
        onTop: (f) {
          for (var i = 0; i < bays; i++) {
            f
              ..frame(2 + i * bay, 2, bay - 3, 20, k.low)
              ..ring(1.5 + i * bay + bay / 2, 8, 2, k.low);
          }
        },
      )
      ..box(
        99,
        66,
        2,
        20,
        20,
        7,
        onTop: (f) {
          f.frame(2, 2, 16, 16, k.low);
          for (var i = 0; i < 4; i++) {
            f.line(4, 5 + i * 3.4, 16, 5 + i * 3.4, k.low);
          }
        },
      );
    pen.canvas.restore();
    pen.wire([a, b, c, d, a], k.mid, width: 1.2);
    void blades(Pen pen, double turn) {
      final f = pen.top(54, 29, 15);
      for (var i = 0; i < 7; i++) {
        final m = (i / 7) * 2 * math.pi + turn;
        Offset at(double u, double v) => Offset(u * math.cos(m) - v * math.sin(m), u * math.sin(m) + v * math.cos(m));
        final p = [
          at(2.6, -1.4), at(6, -5), at(10, -5.6), at(12.4, -3.6), //
          at(11, -0.6), at(7, 1.4), at(2.8, 1.2),
        ].map((o) => f.at(o.dx, o.dy)).toList();
        pen.fillPath(
          Path()
            ..moveTo(p[0].dx, p[0].dy)
            ..cubicTo(p[1].dx, p[1].dy, p[2].dx, p[2].dy, p[3].dx, p[3].dy)
            ..cubicTo(p[4].dx, p[4].dy, p[5].dx, p[5].dy, p[6].dx, p[6].dy)
            ..close(),
          pen.inks.blade,
        );
      }
      f
        ..disc(0, 0, 3.2, pen.inks.top)
        ..disc(0, 0, 1.2, pen.inks.mid);
    }

    if (ok) {
      pen.live((pen, frame) => blades(pen, frame.fan));
    } else {
      blades(pen, 0);
    }
  }

  void _cable(Pen pen, {required bool lid}) {
    final k = pen.inks;
    const x = _w, y = _d - 14.5;
    if (server.link == Link.lost) {
      final a = iso(x + 22, y + 7, -3), e = iso(x + 44, y + 2, -5);
      pen
        ..cable(a, a + const Offset(9, 7), e + const Offset(-6, -10), e)
        ..box(x + 14, y + 4, -5, 8, 6.8, 5, onTop: (f) => f.line(2, 3.4, 6, 3.4, k.bad, width: 1.4))
        ..right(_w, _d, _h).frame(9, 4, 11, 10.4, k.bad, width: 1.4);
      return;
    }
    final a = iso(x + 8, y, 9.5), e = iso(x + 42, y - 2, -5);
    pen
      ..top(x + 42, y - 2, -5).disc(0, 0, 1.4, k.mid)
      ..box(x, y - 3.4, 6.5, 8, 6.8, 6, onTop: (f) => f.line(2, 3.4, 6, 3.4, k.mid))
      ..cable(a, a + const Offset(12, 7), e + const Offset(-14, -8), e, flows: server.ok && server.traffic);
  }
}

/// Servers in one rack, a sled each, with their CPU, memory and disk on the
/// front. The picked sled is pulled out.
class RackDrawing extends Drawing {
  const RackDrawing(this.servers);

  /// The most servers one rack holds.
  static const cap = 14;

  final List<ServerFigures> servers;

  static const _w = 96.0, _d = 54.0, _unit = 15.0;
  int get _slots => math.max(6, servers.length);
  double get _height => _slots * _unit + 4;

  @override
  Object get key => Object.hashAll(servers.map((s) => s.key));

  @override
  Rect get bounds =>
      Rect.fromLTWH(-(_d + 22) * 0.866, -_height - 8, (_w + _d + 44) * 0.866, _height + (_w + _d) * 0.5 + 32);

  @override
  String get label =>
      'Rack of ${servers.length} ${servers.length == 1 ? 'server' : 'servers'}: '
      '${servers.map((s) => '${s.name} ${s.link.words}').join(', ')}';

  @override
  void draw(Pen pen) {
    final k = pen.inks, height = _height;
    pen.halo(-9, -6, _w + 18, _d + 16, -9);
    for (final (x, y) in const [(0.0, _d - 2), (_w, _d - 2), (_w, 4.0)]) {
      pen.cylinder(x, y, -9, 4.2, 5);
    }
    void holes(Face f) {
      for (var i = 0; i < _slots * 2; i++) {
        f.disc(2, 5 + i * _unit / 2, 0.8, k.hole);
      }
    }

    pen
      ..box(
        -6,
        -4,
        -4,
        _w + 12,
        _d + 8,
        4,
        onLeft: (f) {
          for (var i = 0; i < 8; i++) {
            f.fill(12 + i * 11, 1.2, 7, 1.5, k.hole, r: 0.7);
          }
        },
      )
      ..box(-4, 0, 0, 4, 4, height)
      ..box(_w, 0, 0, 4, 4, height, onRight: holes)
      ..box(-4, _d - 4, 0, 4, 4, height, onLeft: holes)
      ..box(_w, _d - 4, 0, 4, 4, height, onLeft: holes, onRight: holes);
    for (var up = 0; up < _slots; up++) {
      final i = _slots - 1 - up, z = up * _unit + 2;
      if (i >= servers.length) {
        pen.box(
          -3,
          _d,
          z,
          _w + 6,
          1.6,
          _unit - 1.6,
          onLeft: (f) {
            for (var j = 0; j < 5; j++) {
              f.line(8, 3 + j * 2, _w - 2, 3 + j * 2, k.hair);
            }
          },
        );
        continue;
      }
      pen.movable(() => _sled(pen, servers[i], z), (f) => iso(0, 5.2, 0) * f.lift(i), timed: false);
      const h = _unit;
      pen.hit([
        iso(-3, _d + 2.4, z + h),
        iso(_w + 3, _d + 2.4, z + h),
        iso(_w + 3, 0, z + h),
        iso(_w + 3, 0, z),
        iso(_w + 3, _d + 2.4, z),
        iso(-3, _d + 2.4, z),
      ], i);
    }
    pen.box(
      -4,
      0,
      height,
      _w + 8,
      _d,
      4,
      onTop: (f) {
        f.frame(3, 3, _w + 2, _d - 6, k.low);
        for (final u in [28.0, 70.0]) {
          f
            ..ring(u, 27, 15, k.low)
            ..ring(u, 27, 11, k.low)
            ..ring(u, 27, 7, k.low)
            ..line(u - 15, 27, u + 15, 27, k.low)
            ..line(u, 12, u, 42, k.low)
            ..disc(u, 27, 2.6, k.casting);
        }
      },
    );
    // The picked sled's front is outlined, above its neighbours.
    for (var i = 0; i < servers.length; i++) {
      final z = (_slots - 1 - i) * _unit + 2;
      pen.outlineWhenLifted(i, [
        iso(-3, _d + 2.4, z + _unit - 1.6),
        iso(_w + 3, _d + 2.4, z + _unit - 1.6),
        iso(_w + 3, _d + 2.4, z),
        iso(-3, _d + 2.4, z),
      ], iso(0, 5.2, 0));
    }
  }

  void _sled(Pen pen, ServerFigures s, double z) {
    final k = pen.inks, ok = s.ok;
    const h = _unit - 1.6;
    pen
      ..box(
        3,
        5,
        z + 0.6,
        _w - 6,
        _d - 5,
        h - 1.4,
        onTop: (f) {
          for (var j = 0; j < 12; j++) {
            f.fill(12 + j * 6, 10, 2.4, 20, k.hole, r: 1.2);
          }
          f.frame(3, 3, _w - 12, _d - 11, k.low);
        },
        onRight: (f) {
          for (var j = 0; j < 9; j++) {
            f.fill(5 + j * 5, 3.4, 1.7, h - 8, k.hole);
          }
        },
      )
      ..box(
        -3,
        _d,
        z,
        _w + 6,
        2.4,
        h,
        onLeft: (f) {
          f.frame(4.6, 1.4, _w - 3.2, h - 2.8, k.low);
          for (final u in [2.2, _w + 3.8]) {
            f
              ..disc(u, 3.4, 0.8, k.hole)
              ..disc(u, h - 3.4, 0.8, k.hole);
          }
          if (ok || s.link == Link.lost) {
            f.disc(9.2, h / 2, 1.7, ok ? k.ok : k.bad);
          } else {
            f.ring(9.2, h / 2, 1.6, k.mid);
          }
          final name = s.name.length > 11 ? '${s.name.substring(0, 10)}…' : s.name;
          f.text(name, 14, h / 2 + 2.5, 7, ok ? k.text : k.textDim);
          for (final (j, (v, m)) in [(s.cpu, Metric.cpu), (s.memory, Metric.memory), (s.disk, Metric.disk)].indexed) {
            for (var q = 0; q < 10; q++) {
              f.fill(66 + q * 2.8, 2.9 + j * 3, 1.9, 1.9, ok && v > q * 10 ? k.level(v, m) : k.unlit);
            }
          }
        },
      );
  }
}

/// One sled, small enough for a list row.
class ServerGlyph extends Drawing {
  const ServerGlyph(this.link);
  final Link link;

  @override
  Object get key => link;

  @override
  Rect get bounds => const Rect.fromLTWH(-38, -24, 84, 80);

  @override
  String get label => 'Server ${link.words}';

  @override
  void draw(Pen pen) {
    final k = pen.inks;
    pen.box(
      0,
      0,
      0,
      50,
      40,
      14,
      onLeft: (f) {
        for (var i = 0; i < 3; i++) {
          f.frame(4 + i * 8.5, 4, 6, 6, k.mid);
        }
        switch (link) {
          case Link.ok:
            f.fill(34, 5, 11, 4, k.ok, r: 1.5);
          case Link.lost:
            f.fill(34, 5, 11, 4, k.bad, r: 1.5);
          case Link.disabled || Link.unknown:
            f.frame(34, 5, 11, 4, k.mid, r: 1.5);
        }
      },
      onRight: (f) {
        for (var i = 0; i < 5; i++) {
          f.line(6 + i * 6, 4, 6 + i * 6, 10, k.mid);
        }
      },
      onTop: (f) => link == Link.lost
          ? (f
              ..line(12, 10, 38, 30, k.bad, width: 1.8, round: true)
              ..line(38, 10, 12, 30, k.bad, width: 1.8, round: true))
          : f.frame(6, 6, 38, 28, k.low),
    );
  }
}
