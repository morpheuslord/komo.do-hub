import 'dart:math' as math;
import 'dart:ui';

import '../theme/tokens.dart';
import 'drawing.dart';
import 'iso.dart';

/// One storage, datastore, volume or bucket of space.
class StoreFigure {
  const StoreFigure({required this.name, this.percent, this.ok = true, this.shared = false});

  final String name;

  /// How full it is, or null when nobody knows.
  final double? percent;

  /// Whether it can be reached.
  final bool ok;

  /// Reached over the network: a cable runs to it.
  final bool shared;

  Object get key => (name, percent?.round(), ok, shared);

  String get words => !ok
      ? '$name can’t be reached'
      : percent == null
      ? name
      : '$name ${percent!.round()} percent full';
}

/// Storages as tanks: the level on the side is how full each one is.
class StoresDrawing extends Drawing {
  const StoresDrawing(this.stores);
  final List<StoreFigure> stores;

  static const cap = 8;
  static const _r = 17.0, _cell = 54.0, _h = 40.0;

  List<StoreFigure> get _shown => stores.length > cap ? stores.sublist(0, cap) : stores;
  int get _cols => switch (_shown.length) {
    <= 4 => math.max(1, _shown.length),
    <= 6 => 3,
    _ => 4,
  };
  int get _rows => (_shown.length / _cols).ceil();

  @override
  Object get key => Object.hashAll(stores.map((s) => s.key));

  @override
  Rect get bounds => Rect.fromLTRB(
    -(_rows * _cell + 8) * 0.866,
    -_h - 6 + (_shown.length == 1 ? 8 : 0),
    (_cols * _cell + 8) * 0.866,
    (_cols + _rows) * _cell * 0.5 + 12,
  );

  @override
  String get label => 'Storage: ${stores.map((s) => s.words).join(', ')}';

  @override
  void draw(Pen pen) {
    final k = pen.inks, w = _cols * _cell, d = _rows * _cell;
    pen
      ..halo(0, 0, w, d, -4)
      ..box(0, 0, -4, w, d, 4, onTop: (f) => f.frame(2.5, 2.5, w - 5, d - 5, k.hair));
    for (final (i, s) in _shown.indexed) {
      final x = (i % _cols) * _cell + _cell / 2, y = (i ~/ _cols) * _cell + _cell / 2 - 4;
      _tank(pen, s, x, y);
    }
  }

  void _tank(Pen pen, StoreFigure s, double x, double y) {
    final k = pen.inks, level = s.percent?.clamp(0, 100).toDouble();
    if (s.shared) {
      final from = iso(x - _r, y, 6);
      pen.cable(from, from + const Offset(-6, 4), iso(x - _r - 6, y - 10, 0), iso(x - _r - 4, y - 18, 0), width: 2);
    }
    pen.cylinder(
      x,
      y,
      0,
      _r,
      _h,
      onTop: (f) => f
        ..ring(0, 0, _r - 4, k.low)
        ..disc(0, 0, 3, s.ok ? k.ok : k.bad),
    );
    // The gauge stands on the side that faces the viewer.
    final foot = iso(x, y, 0) + const Offset(0, _r * 0.7071);
    const steps = 10, gw = 9.0;
    for (var i = 0; i < steps; i++) {
      final lit = s.ok && level != null && level > i * (100 / steps);
      final rect = Rect.fromLTWH(foot.dx - gw / 2, foot.dy - 6 - i * 3.1, gw, 2.1);
      pen.canvas.drawRect(rect, Paint()..color = lit ? k.level(level, Metric.disk) : k.unlit);
    }
    // Bands of the tank.
    for (final z in [_h - 3, 3.0]) {
      final o = iso(x, y, z);
      pen.strokePath(
        Path()..addArc(Rect.fromCenter(center: o, width: _r * 2.4494, height: _r * 1.4142), 0, math.pi),
        k.low,
        0.8,
      );
    }
    final name = s.name.length > 12 ? '${s.name.substring(0, 11)}…' : s.name;
    pen
        .top(x - _cell / 2, y - _cell / 2 + 4, 0)
        .text(name, _cell / 2, _cell - 3.4, 5, s.ok ? k.text : k.bad, center: true);
  }
}
