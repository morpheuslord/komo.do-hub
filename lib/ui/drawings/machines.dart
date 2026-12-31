import 'dart:math' as math;
import 'dart:ui';

import '../theme/theme.dart';
import '../theme/tokens.dart';
import 'containers.dart';
import 'drawing.dart';
import 'iso.dart';

/// What a block on a floor stands for.
enum BlockKind {
  machine('virtual machine'),
  container('container'),
  backup('backup'),
  pod('pod');

  const BlockKind(this.words);
  final String words;
}

class Block {
  const Block(this.name, this.look, {this.kind = BlockKind.machine});
  final String name;
  final Look look;
  final BlockKind kind;

  Object get key => (name, look, kind);
}

/// What a lit screen shows, which is dark in both themes.
final _glow = Palette.dark.tones.success;

Color? _lampInk(Look look, Inks k) => switch (look) {
  Look.running => k.ok,
  Look.unhealthy || Look.lost => k.bad,
  Look.busy => k.busy,
  Look.paused => k.warn,
  _ => null,
};

/// What runs on one machine: every guest or container as a block on its
/// floor. A dark lamp is off on purpose, a red one is an outage.
class FloorDrawing extends Drawing {
  const FloorDrawing(this.name, this.blocks);

  final String name;
  final List<Block> blocks;

  static const cap = 24;
  static const _cell = 34.0, _d = 30.0;

  List<Block> get _shown => blocks.length > cap ? blocks.sublist(0, cap) : blocks;
  int get _cols => switch (_shown.length) {
    <= 4 => math.max(2, _shown.length),
    <= 8 => 4,
    <= 15 => 5,
    _ => 6,
  };
  int get _rows => math.max(1, (_shown.length / _cols).ceil());
  double get _x => _cols * _cell + 6;
  double get _y => _rows * _d + 14;

  @override
  Object get key => (name, blocks.length, Object.hashAll(_shown.map((b) => b.key)));

  @override
  Rect get bounds => Rect.fromLTRB(-(_y + 7) * 0.866, -26, (_x + 7) * 0.866, (_x + _y) * 0.5 + 14);

  @override
  String get label {
    final on = blocks.where((b) => b.look == Look.running).length;
    return '$name: $on of ${blocks.length} running';
  }

  @override
  void draw(Pen pen) {
    final k = pen.inks;
    pen
      ..halo(0, 0, _x, _y, -5)
      ..box(
        0,
        0,
        -5,
        _x,
        _y,
        5,
        onTop: (f) {
          f.frame(2.5, 2.5, _x - 5, _y - 5, k.hair);
          final short = name.length > 26 ? '${name.substring(0, 25)}…' : name;
          f.text(short, 6, _y - 4.4, 6, k.textDim);
        },
      );
    for (final (i, b) in _shown.indexed) {
      final x = 6 + (i % _cols) * _cell, y = 5 + (i ~/ _cols) * _d;
      final h = b.kind == BlockKind.machine ? 18.0 : 12.0, w = _cell - 7, d = _d - 9;
      void body() => _block(pen, b, x, y, w, d, h);
      if (b.look == Look.busy) {
        pen.movable(body, (f) => f.still ? Offset.zero : Offset(0, -1.2 - math.sin(f.seconds * 3) * 1.2));
      } else {
        body();
      }
      pen.hit([
        iso(x, y + d, h),
        iso(x, y, h),
        iso(x + w, y, h),
        iso(x + w, y, 0),
        iso(x + w, y + d, 0),
        iso(x, y + d, 0),
      ], i);
    }
  }

  void _block(Pen pen, Block b, double x, double y, double w, double d, double h) {
    final k = pen.inks, lamp = _lampInk(b.look, k);
    if (b.look.gone) {
      final f = pen.top(x, y, 0)..frame(0, 0, w, d, b.look == Look.lost ? k.bad : k.mid);
      if (b.look == Look.lost) {
        f
          ..line(3, 3, w - 3, d - 3, k.bad, width: 1.4, round: true)
          ..line(w - 3, 3, 3, d - 3, k.bad, width: 1.4, round: true);
      }
      return;
    }
    pen.box(
      x,
      y,
      0,
      w,
      d,
      h,
      onLeft: (f) {
        switch (b.kind) {
          case BlockKind.machine:
            // A screen, lit while it runs.
            f
              ..fill(3, 3, w - 6, h - 8, b.look == Look.running ? k.hollow : k.right, r: 1)
              ..frame(3, 3, w - 6, h - 8, k.low, r: 1);
            if (b.look == Look.running) {
              f
                ..line(5.4, 6, 12, 6, _glow, width: 1)
                ..line(5.4, 8.4, 16, 8.4, k.mid, width: 1);
            }
          case BlockKind.container || BlockKind.pod:
            for (var u = 4.0; u < w - 2; u += 4) {
              f.line(u, 2, u, h - 2, k.low);
            }
          case BlockKind.backup:
            f
              ..frame(3, 2.4, w - 6, h - 4.8, k.low, r: 1)
              ..ring(w / 2 - 5, h / 2, 2.2, k.mid)
              ..ring(w / 2 + 5, h / 2, 2.2, k.mid);
        }
      },
      onRight: (f) {
        if (lamp != null) {
          f.fill(3, 2.4, d - 6, 2.4, lamp, r: 1.1);
        } else {
          f.frame(3, 2.4, d - 6, 2.4, k.low, r: 1.1);
        }
      },
      onTop: (f) {
        final short = b.name.length > 7 ? '${b.name.substring(0, 6)}…' : b.name;
        f.text(short, w / 2, d / 2 + 2, 5, b.look == Look.stopped ? k.textDim : k.text, center: true);
      },
    );
  }
}

/// The readings of one guest.
class MachineFigures {
  const MachineFigures({
    required this.name,
    required this.look,
    this.container = false,
    this.cores = 1,
    this.cpu = 0,
    this.memory = 0,
    this.disks = const [],
    this.nets = 1,
    this.traffic = false,
    this.busyDisks = false,
  });

  final String name;
  final Look look;
  final bool container;
  final int cores;
  final double cpu;
  final double memory;

  /// Name and fill of each disk, or null where the fill isn't known.
  final List<(String, double?)> disks;
  final int nets;
  final bool traffic;

  /// Whether anything is read or written right now.
  final bool busyDisks;

  bool get on => look == Look.running || look == Look.busy || look == Look.unhealthy;

  Object get key => (
    name,
    look,
    container,
    cores,
    cpu.round(),
    memory.round(),
    Object.hashAll(disks.map((d) => (d.$1, d.$2?.round()))),
    nets,
    traffic,
    busyDisks,
  );
}

/// One virtual machine or container with its parts: cores, memory, disks
/// and network, each showing what it does now.
class MachineDrawing extends Drawing {
  const MachineDrawing(this.m);
  final MachineFigures m;

  static const _w = 78.0, _d = 56.0, _h = 34.0;
  int get _disks => m.disks.length.clamp(0, 5);

  @override
  Object get key => m.key;

  @override
  Rect get bounds => Rect.fromLTRB(-(_d + 26) * 0.866, -_h - 10, (_w + 46 + 8) * 0.866, (_w + _d + 44) * 0.5 + 14);

  @override
  String get label =>
      '${m.container ? 'Container' : 'Virtual machine'} ${m.name}, ${m.look.words}'
      '${m.on ? ': CPU ${m.cpu.round()} percent, memory ${m.memory.round()} percent' : ''}';

  @override
  void draw(Pen pen) {
    final k = pen.inks;
    pen.halo(-4, -4, _w + 48, _d + 8, 0);
    // The disks stand behind the case, to its right.
    for (var i = 0; i < _disks; i++) {
      final (name, fill) = m.disks[i];
      final x = _w + 16 + (i % 2) * 22, y = 8 + (i ~/ 2) * 20.0;
      pen.cylinder(
        x,
        y,
        0,
        7.4,
        14,
        onTop: (f) => f
          ..ring(0, 0, 4.6, k.low)
          ..disc(0, 0, 1.6, m.on ? k.ok : k.unlit),
      );
      final foot = iso(x, y, 0) + const Offset(0, 7.4 * 0.7071);
      for (var j = 0; j < 5; j++) {
        final lit = fill != null && fill > j * 20;
        pen.canvas.drawRect(
          Rect.fromLTWH(foot.dx - 2.4, foot.dy - 3.4 - j * 2.2, 4.8, 1.4),
          Paint()..color = lit ? k.level(fill, Metric.disk) : k.unlit,
        );
      }
      final short = name.length > 7 ? '${name.substring(0, 6)}…' : name;
      pen.top(x - 11, y, 0).text(short, 11, 13, 4, k.textDim, center: true);
    }
    if (m.look.gone) {
      final ink = m.look == Look.lost ? k.bad : k.mid;
      pen.top(0, 0, 0)
        ..frame(0, 0, _w, _d, ink)
        ..line(4, 4, _w - 4, _d - 4, ink, width: 1.4)
        ..line(_w - 4, 4, 4, _d - 4, ink, width: 1.4);
      return;
    }
    pen.box(
      0,
      0,
      0,
      _w,
      _d,
      _h,
      onLeft: (f) {
        if (m.container) {
          for (var u = 6.0; u < _w - 3; u += 6) {
            f.line(u, 3, u, _h - 3, k.low);
          }
          f.fill(10, 11, _w - 20, 12, k.left);
          final short = m.name.length > 14 ? '${m.name.substring(0, 13)}…' : m.name;
          f.text(short, _w / 2, 20, 7, m.on ? k.text : k.textDim, center: true);
        } else {
          f
            ..fill(5, 4, _w - 10, _h - 11, m.on ? k.hollow : k.right, r: 2)
            ..frame(5, 4, _w - 10, _h - 11, k.low, r: 2);
          final short = m.name.length > 14 ? '${m.name.substring(0, 13)}…' : m.name;
          f.text(short, 9, 13.4, 6, m.on ? _glow : k.textDim);
          if (m.on) {
            f
              ..line(9, 18, 34, 18, k.mid, width: 1)
              ..line(9, 21.6, 26, 21.6, k.mid, width: 1);
          }
          f.fill(_w / 2 - 8, _h - 4.6, 16, 1.6, k.low, r: 0.8);
        }
      },
      onRight: (f) {
        final lamp = _lampInk(m.look, k);
        if (lamp != null) {
          f.fill(5, 4.4, 12, 3, lamp, r: 1.4);
        } else {
          f.frame(5, 4.4, 12, 3, k.low, r: 1.4);
        }
        for (var i = 0; i < m.nets.clamp(0, 4); i++) {
          f
            ..fill(6 + i * 11, _h - 12, 8, 6.4, k.hole, r: 0.8)
            ..fill(7 + i * 11, _h - 13.6, 2, 1, m.on ? k.ok : k.unlit);
        }
        for (var i = 0; i < 9; i++) {
          f.line(22 + i * 3.4, 4, 22 + i * 3.4, 15, k.low);
        }
      },
      onTop: (f) {
        // Cores on the left, sticks of memory on the right.
        f.frame(4, 4, 36, _d - 8, k.hair, r: 2);
        final n = m.cores.clamp(1, 16), cols = n <= 4 ? 2 : 4, rows = (n / cols).ceil();
        final cw = 32 / cols, ch = math.min(cw, (_d - 12) / rows);
        for (var i = 0; i < n; i++) {
          final busy = m.on && m.cpu > i * (100 / n);
          f
            ..fill(
              6 + (i % cols) * cw,
              6 + (i ~/ cols) * ch,
              cw - 2,
              ch - 2,
              busy ? k.level(m.cpu, Metric.cpu) : k.board,
              r: 1,
            )
            ..frame(6 + (i % cols) * cw, 6 + (i ~/ cols) * ch, cw - 2, ch - 2, k.low, r: 1);
        }
        for (var s = 0; s < 4; s++) {
          final u = 45 + s * 7.6;
          f.frame(u, 5, 5, _d - 10, k.low, r: 0.8);
          for (var j = 0; j < 10; j++) {
            final lit = m.on && m.memory > (s * 10 + j) * 2.5;
            f.fill(u + 1, _d - 9 - j * 4.4, 3, 3.2, lit ? k.level(m.memory, Metric.memory) : k.unlit);
          }
        }
      },
    );
    if (_disks > 0 && m.busyDisks) {
      pen.cable(iso(_w, 14, 8), iso(_w + 5, 14, 2), iso(_w + 8, 12, 2), iso(_w + 10, 10, 4), width: 2, flows: true);
    }
    if (m.nets > 0) {
      final from = iso(_w, _d - 10, 8);
      pen.cable(
        from,
        from + const Offset(10, 8),
        iso(_w + 12, _d + 4, 0),
        iso(_w + 6, _d + 30, 0),
        width: 2.2,
        flows: m.on && m.traffic,
      );
    }
  }
}
