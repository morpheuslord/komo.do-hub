import 'dart:math' as math;
import 'dart:ui';

import '../theme/tokens.dart';
import 'drawing.dart';
import 'iso.dart';

/// How a container looks in a drawing.
enum Look {
  running('running'),

  /// Running, but failing its health check: the door hangs open.
  unhealthy('unhealthy'),
  paused('paused'),

  /// There, with its lamp off.
  stopped('stopped'),

  /// Deploying, starting or restarting: it rolls into place.
  busy('in progress'),

  /// Gone on purpose, or never deployed: an empty, tidy space.
  down('down'),

  /// Gone because of an outage or a lost server: the space is barred.
  lost('down from an outage'),
  unknown('no data yet');

  const Look(this.words);

  final String words;

  bool get gone => this == down || this == lost;
}

const _w = 66.0, _d = 26.0, _h = 27.0;

/// One service of a stack, as its container is drawn.
class Unit {
  const Unit(this.name, this.look);
  final String name;
  final Look look;

  @override
  bool operator ==(Object other) => other is Unit && other.name == name && other.look == look;

  @override
  int get hashCode => Object.hash(name, look);
}

String _short(String s, int max) => s.length > max ? '${s.substring(0, max - 1)}…' : s;

/// The lamp in the door end: lit in the colour of the state, or empty.
void _lamp(Face f, Look look, Inks k, {double x = 4.4, double y = 1, double w = _d - 8.8, double h = 2.6}) {
  final color = switch (look) {
    Look.running => k.ok,
    Look.unhealthy => k.bad,
    Look.busy => k.busy,
    Look.paused => k.warn,
    _ => null,
  };
  if (color == null) {
    f.frame(x, y, w, h, k.low, r: 1.2);
  } else {
    f.fill(x, y, w, h, color, r: 1.2);
  }
}

/// Rolls a container in from the front, or rests it half way when motion is
/// off.
Offset _roll(Frame f) {
  if (f.still) return iso(12, 0, 0);
  final t = (f.seconds % 3.2) / 3.2;
  return t >= 0.6 ? Offset.zero : iso(28 * (1 - Motion.ease.transform(t / 0.6)), 0, 0);
}

/// Lowers a container onto its stand.
Offset _land(Frame f) {
  if (f.still) return const Offset(0, -8);
  final t = (f.seconds % 3.2) / 3.2;
  return t >= 0.6 ? Offset.zero : Offset(0, -16 * (1 - Motion.ease.transform(t / 0.6)));
}

/// A shipping container. The door end carries the state and number, the long
/// side the name and, with [cpu] and [memory], two rows of lights.
void _container(
  Pen pen,
  double x,
  double y,
  double z,
  Look look, {
  String name = '',
  int? number,
  double? cpu,
  double? memory,
  Offset Function(Frame f) arrive = _roll,
}) {
  final k = pen.inks;
  final blank = look == Look.unknown;
  final dim = look == Look.stopped || blank;

  void draw() {
    pen.box(
      x,
      y,
      z,
      _w,
      _d,
      _h,
      onLeft: blank
          ? null
          : (f) {
              final shown = _short(name, 11);
              final plate = name.isEmpty ? 0.0 : math.min(_w - 14, math.max(20.0, shown.length * 4.15 + 6));
              for (var u = 5.0; u < _w - 4; u += 3) {
                void rib(double a, double b) {
                  f
                    ..fill(u, a, 1.5, b - a, k.rib)
                    ..line(u, a, u, b, k.hair);
                }

                if (plate > 0 && u > 5.5 && u < 7 + plate) {
                  rib(3, 6);
                  rib(15.5, _h - 3);
                } else {
                  rib(3, _h - 3);
                }
              }
              if (plate > 0) {
                f
                  ..fill(6.5, 6, plate, 9.5, k.left)
                  ..text(shown, 9, 13.1, 6.9, dim ? k.textDim : k.text);
              }
              f
                ..line(0, 3, _w, 3, k.low)
                ..line(0, _h - 3, _w, _h - 3, k.low)
                ..line(3.4, 0, 3.4, _h, k.low)
                ..line(_w - 3.4, 0, _w - 3.4, _h, k.low);
              for (final (i, (v, m)) in [(cpu, Metric.cpu), (memory, Metric.memory)].indexed) {
                if (v == null) continue;
                final row = 17.6 + i * 3.1;
                f.fill(6.5, row - 0.6, 53, 3.1, k.left);
                for (var j = 0; j < 20; j++) {
                  f.fill(7.5 + j * 2.55, row, 1.7, 1.9, j < (v / 5).round() ? k.level(v, m) : k.unlit);
                }
              }
              for (final u in [0.0, _w - 3.4]) {
                for (final v in [0.0, _h - 3]) {
                  f
                    ..fill(u, v, 3.4, 3, k.casting)
                    ..disc(u + 1.7, v + 1.5, 0.7, k.hole);
                }
              }
            },
      onRight: (f) {
        if (blank) {
          f.text('?', _d / 2, 18.5, 12, k.textDim, center: true);
          _lamp(f, look, k);
          return;
        }
        // Doors: seam, four locking bars with cams, handles and hinges.
        f
          ..frame(2.6, 6, _d - 5.2, _h - 9, k.low)
          ..line(_d / 2, 6, _d / 2, _h - 3, k.mid);
        for (final u in [5.4, 9.6, _d - 9.6, _d - 5.4]) {
          f
            ..line(u, 6.6, u, _h - 3.6, k.mid)
            ..disc(u, 7, 0.6, k.mid)
            ..disc(u, _h - 4, 0.6, k.mid);
        }
        f
          ..line(5.4, 18, 9.6, 18, k.mid)
          ..line(_d - 9.6, 18, _d - 5.4, 18, k.mid);
        for (final v in [9.0, 14.0, 20.0]) {
          f
            ..disc(2.6, v, 0.5, k.mid)
            ..disc(_d - 2.6, v, 0.5, k.mid);
        }
        if (number != null) {
          final u = look == Look.unhealthy ? 7.4 : _d / 2;
          f
            ..fill(u - 4.2, 8.8, 8.4, 7.4, k.right)
            ..text('$number', u, 14.8, 6.2, dim ? k.textDim : k.text, center: true);
        }
        for (final u in [0.0, _d - 3]) {
          for (final v in [0.0, _h - 3]) {
            f
              ..fill(u, v, 3, 3, k.casting)
              ..disc(u + 1.5, v + 1.5, 0.7, k.hole);
          }
        }
        _lamp(f, look, k);
      },
      onTop: blank
          ? null
          : (f) {
              for (var u = 8.0; u < _w - 4; u += 7) {
                f
                  ..line(u, 2, u, _d - 2, k.low)
                  ..line(u + 1.4, 2, u + 1.4, _d - 2, k.hair);
              }
              f.frame(2, 2, _w - 4, _d - 4, k.low);
            },
    );
    if (look != Look.unhealthy) return;
    // The far door hangs open and the inside shows.
    pen.right(x + _w, y + _d, z + _h)
      ..fill(_d / 2, 6, _d / 2 - 2.6, _h - 9, k.hollow)
      ..line(_d - 5, 6, _d - 5, _h - 3, k.bad, width: 1.4);
    final a = iso(x + _w, y + 2.6, z + 3), b = iso(x + _w + 11, y + 0.6, z + 3);
    const up = Offset(0, -(_h - 9));
    pen.polygon([a, b, b + up, a + up], k.left);
    for (final t in [4 / 11, 8 / 11]) {
      final p = Offset.lerp(a, b, t)!;
      pen.line(p, p + up, k.mid);
    }
    pen.wire([a + up, b + up, b], k.bad, width: 1.4);
  }

  if (look == Look.busy) {
    pen.movable(draw, arrive);
  } else {
    draw();
  }
}

/// The colour of an empty space: grey when it is meant to be empty.
Color _spaceInk(Look look, Inks k) => look == Look.lost ? k.bad : k.mid;

/// A stack: a frame of cells, one container for each service. Cell 1 is at
/// the top of the near side, and the numbers match the services list.
class StackDrawing extends Drawing {
  StackDrawing(this.name, List<Unit> units) : units = units.take(cap).toList(), _all = units.length;

  /// The most services one frame shows.
  static const cap = 24;

  final String name;
  final List<Unit> units;
  final int _all;

  int get _n => math.max(1, units.length);
  int get tiers => _n <= 3 ? _n : (_n <= 8 ? 2 : (_n <= 15 ? 3 : 4));
  int get bays => (_n / tiers).ceil();

  static const _bay = _d + 5, _tier = _h + 5;
  double get _depth => bays * _bay + 3;
  double get _height => tiers * _tier + 4;

  @override
  Object get key => Object.hash(name, Object.hashAll(units));

  @override
  Rect get bounds => Rect.fromLTWH(
    -(_depth + 12) * 0.866 - 2,
    -_height - 8,
    (_w + _depth + 32) * 0.866 + 6,
    _height + (_w + _depth + 18) * 0.5 + 22,
  );

  @override
  String get label {
    final list = units.map((u) => '${u.name} ${u.look.words}').join(', ');
    final more = _all > cap ? ', and ${_all - cap} more' : '';
    return 'Drawing of $name: ${list.isEmpty ? 'no services' : '$list$more'}';
  }

  @override
  void draw(Pen pen) {
    final k = pen.inks, depth = _depth, height = _height;
    void holes(Face f) {
      for (var i = 0; i < tiers * 4; i++) {
        f.disc(1.5, 4 + i * 8, 0.55, k.hole);
      }
    }

    void post(double x, double y) => pen.box(x, y, 0, 3, 3, height, onLeft: holes, onRight: holes);

    pen.halo(-8, -6, _w + 22, depth + 12, -7);
    for (final (x, y) in [(-2.0, depth - 2), (_w + 6, depth - 2), (_w + 6, 2.0)]) {
      pen.cylinder(x, y, -7, 3.6, 3);
    }
    pen.box(
      -7,
      -5,
      -4,
      _w + 20,
      depth + 10,
      4,
      onLeft: (f) {
        for (var i = 0; i < 23; i++) {
          final u = 2 + i * 3.5, major = i % 5 == 0;
          f.line(u, 0, u, major ? 2.6 : 1.4, major ? k.mid : k.low);
        }
      },
      onTop: (f) {
        f.frame(3, 3, _w + 14, depth + 4, k.low, r: 2);
        for (final u in [5.5, _w + 14.5]) {
          for (final v in [5.5, depth + 4.5]) {
            f
              ..ring(u, v, 1.1, k.low)
              ..disc(u, v, 0.4, k.mid);
          }
        }
      },
    );
    for (var b = 0; b < bays; b++) {
      final y0 = b * _bay + 3;
      post(-3, y0 - 3);
      post(_w - 1, y0 - 3);
      for (var t = 0; t < tiers; t++) {
        final i = (bays - 1 - b) * tiers + (tiers - 1 - t), z = t * _tier;
        pen.box(
          -1,
          y0,
          z,
          _w + 2,
          _d + 2,
          2,
          onTop: (f) => f
            ..line(3, 5, _w - 1, 5, k.low)
            ..line(3, _d - 3, _w - 1, _d - 3, k.low),
        );
        if (i >= units.length) continue;
        final u = units[i];
        if (u.look.gone) {
          _space(pen, y0, z, u.look, i + 1);
        } else {
          _container(pen, 0, y0 + 1, z + 2, u.look, name: b == bays - 1 ? u.name : '', number: i + 1);
        }
      }
    }
    post(-3, depth - 3);
    post(_w - 1, depth - 3);
    pen
      ..box(-3, depth - 3, height, _w + 5, 3, 2.4)
      ..box(_w - 1, 0, height, 3, depth, 2.4);
  }

  void _space(Pen pen, double y0, double z, Look look, int number) {
    final k = pen.inks, ink = _spaceInk(look, k), y = y0 + 1, floor = z + 2;
    final f = pen.top(0, y, floor);
    for (final u in [3.0, _w - 3]) {
      for (final v in [3.0, _d - 3]) {
        f
          ..disc(u, v, 1.5, k.casting)
          ..disc(u, v, 0.7, ink);
      }
    }
    f.frame(7, 7, _w - 14, _d - 14, k.hair);
    final sill = pen.right(_w + 1, y0 + _d + 2, floor);
    final front = pen.right(_w + 1, y + _d, floor + _h);
    if (look == Look.lost) {
      sill.fill(4, 0, _d - 6, 1.9, k.bad);
      front
        ..line(1, 1.5, _d - 1, _h - 1, k.bad, width: 2.2, round: true)
        ..line(_d - 1, 1.5, 1, _h - 1, k.bad, width: 2.2, round: true)
        ..fill(_d / 2 - 5, _h / 2 - 4.6, 10, 9, k.right)
        ..text('$number', _d / 2, _h / 2 + 2.4, 6.6, k.bad, center: true);
    } else {
      sill.frame(4, 0, _d - 6, 1.9, k.low);
      front.text('$number', _d / 2, _h / 2 + 5, 6.6, k.textDim, center: true);
    }
  }
}

/// A deployment: one container on a stand, a cable for each published port
/// and a drum for each volume. The drums stay when the container is gone.
class DeploymentDrawing extends Drawing {
  const DeploymentDrawing({
    required this.name,
    required this.look,
    this.cpu,
    this.memory,
    this.ports = 0,
    this.volumes = 0,
  });

  final String name;
  final Look look;
  final double? cpu;
  final double? memory;
  final int ports;
  final int volumes;

  @override
  Object get key => (name, look, cpu?.round(), memory?.round(), ports, volumes);

  @override
  Rect get bounds =>
      const Rect.fromLTWH(-(_d + 34) * 0.866, -_h - 12, (_w + _d + 82) * 0.866, _h + (_w + _d + 50) * 0.5 + 26);

  @override
  String get label {
    String count(int n, String one) => '$n $one${n == 1 ? '' : 's'}';
    return 'Drawing of $name: ${look.words}, ${count(ports, 'published port')}, ${count(volumes, 'volume')}';
  }

  @override
  void draw(Pen pen) {
    final k = pen.inks;
    pen.halo(-10, -8, _w + 34, _d + 40, -9);
    for (final (x, y) in [(-4.0, _d + 26), (_w + 14, _d + 26), (_w + 14, 0.0)]) {
      pen.cylinder(x, y, -9, 4, 4);
    }
    pen.box(
      -10,
      -7,
      -5,
      _w + 30,
      _d + 36,
      5,
      onLeft: (f) {
        for (var i = 0; i < 26; i++) {
          final u = 4 + i * 3.4, major = i % 5 == 0;
          f.line(u, 0, u, major ? 2.8 : 1.5, major ? k.mid : k.low);
        }
      },
      onTop: (f) {
        f.frame(3, 3, _w + 24, _d + 30, k.low, r: 2);
        for (final u in [6.0, _w + 24]) {
          for (final v in [6.0, _d + 30]) {
            f
              ..ring(u, v, 1.2, k.low)
              ..disc(u, v, 0.4, k.mid);
          }
        }
      },
    );
    pen
      ..box(3, 0, 0, 5, _d, 4)
      ..box(_w - 8, 0, 0, 5, _d, 4);
    if (look.gone) {
      final ink = _spaceInk(look, k);
      for (final x in [3.5, _w - 7.5]) {
        for (final y in [2.0, _d - 6]) {
          pen.box(x, y, 4, 4, 4, 1.6, onTop: (f) => f.disc(2, 2, 1.2, ink));
        }
      }
      final floor = pen.top(0, 0, 0)..frame(11, 3, _w - 22, _d - 6, k.low);
      if (look == Look.lost) {
        floor
          ..line(11, 3, _w - 11, _d - 3, k.bad, width: 2.2, round: true)
          ..line(_w - 11, 3, 11, _d - 3, k.bad, width: 2.2, round: true);
      }
    } else {
      final live = look == Look.running || look == Look.unhealthy;
      _container(pen, 0, 0, 4, look, name: name, cpu: live ? cpu : null, memory: live ? memory : null, arrive: _land);
    }
    for (var i = 0; i < math.min(4, volumes); i++) {
      pen.cylinder(
        8 + i * 15,
        _d + 15,
        0,
        5.6,
        9,
        onTop: (f) => f
          ..ring(0, 0, 3.8, k.low)
          ..disc(0, 0, 1.2, k.mid),
      );
    }
    pen.box(
      _w + 9,
      2,
      0,
      4,
      34,
      9,
      onRight: (f) {
        for (var i = 0; i < 4; i++) {
          f
            ..fill(3 + i * 8, 2, 5.4, 5, i < ports ? k.hollow : k.right)
            ..frame(3 + i * 8, 2, 5.4, 5, k.low);
        }
      },
    );
    if (look != Look.running && look != Look.unhealthy) return;
    for (var i = math.min(4, ports) - 1; i >= 0; i--) {
      final y = 36 - 5.7 - i * 8;
      final a = iso(_w + 13, y, 4.5), e = iso(_w + 39, y, -9);
      pen
        ..top(_w + 39, y, -9).disc(0, 0, 1.2, k.mid)
        ..cable(a, a + const Offset(9, 5), e + const Offset(-10, -7), e, width: 1.8, flows: true);
    }
  }
}

/// A container small enough for a list row.
class ContainerGlyph extends Drawing {
  const ContainerGlyph(this.look);
  final Look look;

  @override
  Object get key => look;

  @override
  Rect get bounds => const Rect.fromLTWH(-25, -30, 84, 80);

  @override
  String get label => 'Container ${look.words}';

  @override
  void draw(Pen pen) {
    final k = pen.inks;
    if (look.gone) {
      final ink = _spaceInk(look, k);
      final f = pen.top(0, 0, 0)..frame(0, 0, _w, _d, k.mid);
      for (final u in [3.0, _w - 3]) {
        for (final v in [3.0, _d - 3]) {
          f.disc(u, v, 2.4, ink);
        }
      }
      if (look == Look.lost) {
        f
          ..line(3, 3, _w - 3, _d - 3, k.bad, width: 1.8, round: true)
          ..line(_w - 3, 3, 3, _d - 3, k.bad, width: 1.8, round: true);
      }
      return;
    }
    void body() => pen.box(
      0,
      0,
      0,
      _w,
      _d,
      _h,
      onLeft: look == Look.unknown
          ? null
          : (f) {
              for (var u = 8.0; u < _w - 3; u += 8) {
                f.line(u, 3, u, _h - 3, k.mid);
              }
            },
      onRight: (f) {
        f.line(_d / 2, 7, _d / 2, _h - 2, k.mid);
        if (look == Look.unhealthy) {
          f
            ..fill(_d / 2, 7, _d / 2 - 2, _h - 9, k.hollow)
            ..frame(_d / 2, 7, _d / 2 - 2, _h - 9, k.bad, width: 1.4);
        }
        _lamp(f, look, k, x: 3, y: 1.6, w: _d - 6, h: 4);
      },
    );
    if (look == Look.busy) {
      pen.movable(body, (f) => _roll(f) * 0.5);
    } else {
      body();
    }
  }
}
