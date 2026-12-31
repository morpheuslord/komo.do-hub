import 'dart:math' as math;
import 'dart:ui';

import '../theme/tokens.dart';
import 'drawing.dart';
import 'iso.dart';

enum DriveState {
  used('in use'),

  /// Nothing on it: its label is blank.
  free('not used'),

  /// It says itself that it is failing.
  failing('failing');

  const DriveState(this.words);
  final String words;
}

class DriveFigure {
  const DriveFigure({required this.name, required this.state, this.spinning = false, this.life, this.size = ''});

  final String name;
  final DriveState state;

  /// A hard disk with platters.
  final bool spinning;

  /// What is left of it, in percent, if it says.
  final double? life;
  final String size;

  Object get key => (name, state, spinning, life?.round(), size);
}

/// Drives side by side in a tray. The platter of a hard disk turns, the
/// lamp shows the health, and the bar the life that is left.
class DrivesDrawing extends Drawing {
  const DrivesDrawing(this.drives);
  final List<DriveFigure> drives;

  static const cap = 16;
  static const _w = 34.0, _d = 48.0, _gap = 8.0, _h = 9.0;

  List<DriveFigure> get _shown => drives.length > cap ? drives.sublist(0, cap) : drives;
  int get _cols => switch (_shown.length) {
    <= 4 => math.max(1, _shown.length),
    <= 6 => 3,
    _ => 4,
  };
  int get _rows => (_shown.length / _cols).ceil();
  double get _x => _cols * (_w + _gap) + _gap;
  double get _y => _rows * (_d + _gap) + _gap;

  @override
  Object get key => Object.hashAll(drives.map((d) => d.key));

  @override
  Rect get bounds => Rect.fromLTRB(-(_y + 8) * 0.866, -_h - 10, (_x + 8) * 0.866, (_x + _y) * 0.5 + 16);

  @override
  String get label =>
      '${drives.length == 1 ? 'One drive' : '${drives.length} drives'}: '
      '${drives.map((d) => '${d.name} ${d.state.words}').join(', ')}';

  @override
  void draw(Pen pen) {
    final k = pen.inks;
    pen
      ..halo(0, 0, _x, _y, -4)
      ..box(0, 0, -4, _x, _y, 4, onTop: (f) => f.frame(3, 3, _x - 6, _y - 6, k.hair));
    for (final (i, d) in _shown.indexed) {
      final x = _gap + (i % _cols) * (_w + _gap), y = _gap + (i ~/ _cols) * (_d + _gap);
      _drive(pen, d, x, y);
    }
  }

  void _drive(Pen pen, DriveFigure d, double x, double y) {
    final k = pen.inks, ink = d.state == DriveState.free ? k.textDim : k.text;
    final name = d.name.length > 8 ? '${d.name.substring(0, 7)}…' : d.name;
    pen.box(
      x,
      y,
      0,
      _w,
      _d,
      _h,
      onTop: (f) {
        for (final (u, v) in const [(2.6, 2.6), (_w - 2.6, 2.6), (2.6, _d - 2.6), (_w - 2.6, _d - 2.6)]) {
          f.disc(u, v, 1, k.hole);
        }
        if (d.spinning) {
          f
            ..disc(_w / 2, 18, 13.4, k.casting)
            ..ring(_w / 2, 18, 13.4, k.outline)
            ..ring(_w / 2, 18, 9.6, k.low)
            ..disc(_w / 2, 18, 3.2, k.mid);
        } else {
          f.frame(4, 5, _w - 8, 25, k.low, r: 1.5);
          for (var j = 0; j < 4; j++) {
            f.fill(7 + (j % 2) * 11, 8 + (j ~/ 2) * 10.5, 9, 8.5, d.state == DriveState.free ? k.right : k.board, r: 1);
          }
        }
        f.text(name, _w / 2, 39, 5.6, ink, center: true);
        if (d.size.isNotEmpty) f.text(d.size, _w / 2, 45, 4.2, k.textDim, center: true);
        if (d.state == DriveState.failing) {
          f.frame(1.4, 1.4, _w - 2.8, _d - 2.8, k.bad, r: 1.5, width: 1.8);
        }
      },
      onLeft: (f) {
        f.disc(4.4, _h / 2, 1.5, switch (d.state) {
          DriveState.used => k.ok,
          DriveState.failing => k.bad,
          DriveState.free => k.unlit,
        });
        final life = d.life;
        if (life == null) return;
        for (var j = 0; j < 10; j++) {
          f.fill(9 + j * 2.2, _h / 2 - 1.4, 1.5, 2.8, life > j * 10 ? k.level(100 - life, Metric.disk) : k.unlit);
        }
      },
    );
    if (d.spinning && d.state != DriveState.free) {
      // A mark that goes round with the platter.
      pen.live((live, f) {
        final turn = f.still ? 0.6 : f.seconds * 2.4;
        live.top(x, y, _h).disc(_w / 2 + math.cos(turn) * 7, 18 + math.sin(turn) * 7, 1.3, k.text);
      });
    }
  }
}
