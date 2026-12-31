import 'dart:ui';

import 'drawing.dart';
import 'iso.dart';

/// What a kind of system looks after, as one object.
enum MarkShape {
  /// A server with what runs on it.
  server,

  /// A machine with a screen, on another one.
  machine,

  /// A tank that keeps what is put into it.
  store,

  /// Several racks side by side.
  sites,

  /// Containers, stacked.
  containers,
}

/// The mark of a kind of system: an object of its own, not the maker's logo.
/// It reports nothing, so it has no state colours.
class SystemMark extends Drawing {
  const SystemMark(this.shape);

  final MarkShape shape;

  @override
  Object get key => shape;

  @override
  Rect get bounds => Rect.fromLTWH(
    -40,
    switch (shape) {
      MarkShape.server => -31,
      MarkShape.machine => -38,
      MarkShape.store => -41,
      MarkShape.sites => -36,
      MarkShape.containers => -40,
    },
    88,
    88,
  );

  @override
  String get label => '';

  @override
  void draw(Pen pen) {
    final k = pen.inks;
    switch (shape) {
      case MarkShape.server:
        _sled(pen, k, 0);
        _crate(pen, k, 5, 5, 13, 18, 30, 12);
        _crate(pen, k, 27, 5, 13, 18, 30, 12);
      case MarkShape.machine:
        _sled(pen, k, 0);
        pen.box(
          6,
          5,
          13,
          38,
          30,
          25,
          onLeft: (f) => f
            ..fill(4, 4, 30, 15, k.hollow, r: 1.5)
            ..frame(4, 4, 30, 15, k.mid, r: 1.5)
            ..line(8, 9, 17, 9, k.edge, width: 1.4)
            ..line(8, 13.5, 24, 13.5, k.mid, width: 1.4),
          onRight: (f) {
            for (var i = 0; i < 3; i++) {
              f.line(6, 6 + i * 5, 24, 6 + i * 5, k.mid);
            }
          },
          onTop: (f) => f.frame(5, 5, 28, 20, k.low),
        );
      case MarkShape.store:
        for (final z in [0.0, 14.0, 28.0]) {
          pen.cylinder(
            25,
            20,
            z,
            23,
            12,
            onTop: z < 28
                ? null
                : (f) => f
                    ..ring(0, 0, 17, k.low)
                    ..ring(0, 0, 6, k.mid, width: 1.2)
                    ..disc(0, 0, 2, k.mid),
          );
        }
      case MarkShape.sites:
        pen.box(-3, -3, -3, 56, 46, 3);
        for (final (x, y, h) in [(4.0, 1.0, 38.0), (29.0, 1.0, 26.0), (4.0, 22.0, 26.0), (29.0, 22.0, 14.0)]) {
          pen.box(
            x,
            y,
            0,
            18,
            16,
            h,
            onLeft: (f) {
              for (var v = 4.0; v < h - 2; v += 6) {
                f.fill(3, v, 12, 2.4, k.mid, r: 1);
              }
            },
          );
        }
      case MarkShape.containers:
        _crate(pen, k, 0, 0, 0, 23, 40, 18);
        _crate(pen, k, 27, 0, 0, 23, 40, 18);
        _crate(pen, k, 0, 0, 19, 23, 40, 18);
    }
  }

  static void _sled(Pen pen, Inks k, double z) => pen.box(
    0,
    0,
    z,
    50,
    40,
    12,
    onLeft: (f) {
      for (var i = 0; i < 3; i++) {
        f.frame(4 + i * 8.5, 3, 6, 6, k.mid);
      }
      f.fill(34, 4.4, 11, 3.2, k.mid, r: 1.5);
    },
    onRight: (f) {
      for (var i = 0; i < 5; i++) {
        f.line(6 + i * 6, 3, 6 + i * 6, 9, k.mid);
      }
    },
  );

  static void _crate(Pen pen, Inks k, double x, double y, double z, double w, double d, double h) => pen.box(
    x,
    y,
    z,
    w,
    d,
    h,
    onLeft: (f) {
      for (var u = 4.0; u < w - 2; u += 5) {
        f.line(u, 2.5, u, h - 2.5, k.mid);
      }
    },
    onRight: (f) {
      for (var u = 5.0; u < d - 2; u += 5) {
        f.line(u, 2.5, u, h - 2.5, k.low);
      }
    },
  );
}
