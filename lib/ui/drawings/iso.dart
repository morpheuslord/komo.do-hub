import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../theme/theme.dart';
import '../theme/tokens.dart';

/// The inks of the drawings: one neutral ramp for the solids, and the app's
/// own state and series colours for what they report.
class Inks {
  const Inks._({
    required this.palette,
    required this.top,
    required this.left,
    required this.right,
    required this.outline,
    required this.edge,
    required this.low,
    required this.mid,
    required this.hair,
    required this.rib,
    required this.hollow,
    required this.casting,
    required this.hole,
    required this.unlit,
    required this.board,
    required this.halo,
    required this.blade,
    required this.cable,
  });

  factory Inks.of(Palette p) => p.isDark
      ? Inks._(
          palette: p,
          top: const Color(0xFF2E2E2E),
          left: const Color(0xFF1D1D1D),
          right: const Color(0xFF121212),
          outline: const Color(0xFF474747),
          edge: const Color(0xFF9A9A9A),
          low: const Color(0xFF474747),
          mid: const Color(0xFF737373),
          hair: const Color(0xFF303030),
          rib: const Color(0xFF151515),
          hollow: const Color(0xFF050505),
          casting: const Color(0xFF3B3B3B),
          hole: const Color(0xFF050505),
          unlit: const Color(0xFF363636),
          board: const Color(0xFF101010),
          halo: const Color(0x09FFFFFF),
          blade: const Color(0xFF4A4A4A),
          cable: const Color(0xFF8A8A8A),
        )
      : Inks._(
          palette: p,
          top: const Color(0xFFFFFFFF),
          left: const Color(0xFFEDEDED),
          right: const Color(0xFFD6D6D6),
          outline: const Color(0xFF8F8F8F),
          edge: const Color(0xFFFFFFFF),
          low: const Color(0xFFB4B4B4),
          mid: const Color(0xFF7D7D7D),
          hair: const Color(0xFFD9D9D9),
          rib: const Color(0xFFDCDCDC),
          hollow: const Color(0xFF3A3A3A),
          casting: const Color(0xFFBDBDBD),
          hole: const Color(0xFF8C8C8C),
          unlit: const Color(0xFFC4C4C4),
          board: const Color(0xFFE4E4E4),
          halo: const Color(0x09000000),
          blade: const Color(0xFFC9C9C9),
          cable: const Color(0xFF575757),
        );

  final Palette palette;

  /// The three visible faces of a solid.
  final Color top, left, right;
  final Color outline, edge, low, mid, hair, rib, hollow, casting, hole, unlit, board, halo, blade, cable;

  Color get text => palette.textPrimary;
  Color get textDim => palette.textMuted;
  Color get ok => palette.tones.success;
  Color get bad => palette.tones.danger;
  Color get warn => palette.tones.warning;
  Color get busy => palette.tones.info;

  /// The colour of a reading, by the same rule as the usage bars.
  Color level(double percent, Metric metric) => palette.usage(percent, palette.series.of(metric));
}

/// What the moving parts of a drawing read on each frame.
class Frame {
  const Frame({this.seconds = 0, this.fan = 0, this.still = false, this.lift = _none});

  static double _none(int _) => 0;

  final double seconds;

  /// How far the fan has turned, in radians.
  final double fan;

  /// Motion is off: parts rest where they still tell their state.
  final bool still;

  /// How far item `i` is pulled out, from 0 to 1.
  final double Function(int i) lift;
}

typedef Layer = void Function(Canvas canvas, Frame frame);

/// A finished drawing: still layers recorded once, moving ones painted live.
class Scene {
  Scene._(this.layers, this.hits, this._pictures, {required this.moving});

  final List<Layer> layers;

  /// Outlines that react to a tap, with the item each belongs to.
  final List<(Path, int)> hits;
  final List<ui.Picture> _pictures;

  /// Whether any layer changes with time.
  final bool moving;

  void paint(Canvas canvas, Frame frame) {
    for (final l in layers) {
      l(canvas, frame);
    }
  }

  /// The item whose outline holds [p], the front one where two overlap.
  int? hit(Offset p) {
    for (final (path, i) in hits.reversed) {
      if (path.contains(p)) return i;
    }
    return null;
  }

  void dispose() {
    for (final p in _pictures) {
      p.dispose();
    }
  }
}

const _cos = 0.866;
const _sin = 0.5;

/// Where a point of the world lands: x runs down to the right, y down to the
/// left, z up.
Offset iso(double x, double y, double z) => Offset((x - y) * _cos, (x + y) * _sin - z);

/// One flat face of the world to draw on, in its own coordinates.
class Face {
  Face._(this._pen, this._a, this._b, this._c, this._d, this._at);

  final Pen _pen;
  final double _a, _b, _c, _d;
  final Offset _at;

  Float64List get _matrix => Float64List.fromList([
    _a, _b, 0, 0, //
    _c, _d, 0, 0, //
    0, 0, 1, 0, //
    _at.dx, _at.dy, 0, 1,
  ]);

  Offset at(double u, double v) => Offset(_a * u + _c * v + _at.dx, _b * u + _d * v + _at.dy);

  Path _quad(double x, double y, double w, double h) =>
      Path()..addPolygon([at(x, y), at(x + w, y), at(x + w, y + h), at(x, y + h)], true);

  Path _shape(double x, double y, double w, double h, double r) => r <= 0
      ? _quad(x, y, w, h)
      : (Path()..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)))).transform(_matrix);

  Path _round(double x, double y, double r) =>
      (Path()..addOval(Rect.fromCircle(center: Offset(x, y), radius: r))).transform(_matrix);

  void fill(double x, double y, double w, double h, Color color, {double r = 0}) =>
      _pen.fillPath(_shape(x, y, w, h, r), color);

  void frame(double x, double y, double w, double h, Color color, {double r = 0, double width = 0.8}) =>
      _pen.strokePath(_shape(x, y, w, h, r), color, width);

  void line(double x1, double y1, double x2, double y2, Color color, {double width = 0.8, bool round = false}) =>
      _pen.line(at(x1, y1), at(x2, y2), color, width: width, round: round);

  void disc(double x, double y, double r, Color color) => _pen.fillPath(_round(x, y, r), color);

  void ring(double x, double y, double r, Color color, {double width = 0.8}) =>
      _pen.strokePath(_round(x, y, r), color, width);

  /// Part of a ring from the top, clockwise. [turn] is 0 to 1.
  void arc(double x, double y, double r, double turn, Color color, {double width = 3}) {
    if (turn <= 0) return;
    final oval = Rect.fromCircle(center: Offset(x, y), radius: r);
    final path = turn >= 1 ? (Path()..addOval(oval)) : (Path()..addArc(oval, -math.pi / 2, turn * 2 * math.pi));
    _pen.strokePath(path.transform(_matrix), color, width);
  }

  void outline(Path local, Color color, {double width = 0.8}) =>
      _pen.strokePath(local.transform(_matrix), color, width);

  /// Text painted on the face, with [y] as its baseline.
  void text(String s, double x, double y, double size, Color color, {bool center = false}) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(fontFamily: Fonts.mono, fontWeight: FontWeight.w700, fontSize: size, color: color, height: 1),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    _pen.canvas
      ..save()
      ..transform(_matrix);
    tp.paint(
      _pen.canvas,
      Offset(center ? x - tp.width / 2 : x, y - tp.computeDistanceToActualBaseline(TextBaseline.alphabetic)),
    );
    _pen.canvas.restore();
    tp.dispose();
  }
}

/// Draws solids back to front into layers. Line widths are in logical pixels
/// of the screen, whatever size the drawing is shown at.
class Pen {
  Pen(this.inks, this.scale) {
    _open();
  }

  final Inks inks;

  /// Logical pixels per world unit.
  final double scale;

  late Canvas canvas;
  late ui.PictureRecorder _recorder;
  final _layers = <Layer>[];
  final _pictures = <ui.Picture>[];
  final _hits = <(Path, int)>[];
  bool _moving = false;

  void _open() {
    _recorder = ui.PictureRecorder();
    canvas = Canvas(_recorder);
  }

  void _close() {
    final picture = _recorder.endRecording();
    _pictures.add(picture);
    _layers.add((c, _) => c.drawPicture(picture));
  }

  Scene finish() {
    _close();
    return Scene._(_layers, _hits, _pictures, moving: _moving);
  }

  /// A layer painted on every frame, above everything drawn so far.
  void live(void Function(Pen pen, Frame frame) paint) {
    _close();
    _layers.add((c, f) => paint(Pen._on(c, inks, scale), f));
    _moving = true;
    _open();
  }

  Pen._on(this.canvas, this.inks, this.scale);

  /// Draws a part once and shows it moved by [offset] on every frame.
  void movable(void Function() draw, Offset Function(Frame frame) offset, {bool timed = true}) {
    _close();
    _open();
    draw();
    final picture = _recorder.endRecording();
    _pictures.add(picture);
    _layers.add((c, f) {
      final o = offset(f);
      c
        ..save()
        ..translate(o.dx, o.dy)
        ..drawPicture(picture)
        ..restore();
    });
    _moving = _moving || timed;
    _open();
  }

  /// An outline that fades in as item [i] is pulled out by [offset].
  void outlineWhenLifted(int i, List<Offset> outline, Offset offset) {
    _close();
    final path = Path()..addPolygon(outline, true);
    _layers.add((c, f) {
      final v = f.lift(i);
      if (v > 0) {
        Pen._on(c, inks, scale).strokePath(path.shift(offset * v), inks.text.withValues(alpha: v), 1.4);
      }
    });
    _open();
  }

  void hit(List<Offset> outline, int item) => _hits.add((Path()..addPolygon(outline, true), item));

  void fillPath(Path path, Color color) => canvas.drawPath(path, Paint()..color = color);

  void strokePath(Path path, Color color, double width, {bool round = false}) => canvas.drawPath(
    path,
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width / scale
      ..strokeCap = round ? StrokeCap.round : StrokeCap.butt
      ..strokeJoin = StrokeJoin.round,
  );

  void line(Offset a, Offset b, Color color, {double width = 0.8, bool round = false}) => canvas.drawLine(
    a,
    b,
    Paint()
      ..color = color
      ..strokeWidth = width / scale
      ..strokeCap = round ? StrokeCap.round : StrokeCap.butt,
  );

  void wire(List<Offset> points, Color color, {double width = 0.8}) =>
      strokePath(Path()..addPolygon(points, false), color, width);

  void polygon(List<Offset> points, Color color) => fillPath(Path()..addPolygon(points, true), color);

  /// The top face at height [z]: u runs along x, v along y.
  Face top(double x, double y, double z) => Face._(this, _cos, _sin, -_cos, _sin, iso(x, y, z));

  /// A face turned to the viewer's left: u runs along x, v down from [z].
  Face left(double x, double y, double z) => Face._(this, _cos, _sin, 0, 1, iso(x, y, z));

  /// A face turned to the viewer's right: u runs back from the near edge, v
  /// down from [z].
  Face right(double x, double y, double z) => Face._(this, _cos, -_sin, 0, 1, iso(x, y, z));

  /// A box. [onLeft], [onRight] and [onTop] draw on its visible faces.
  void box(
    double x,
    double y,
    double z,
    double w,
    double d,
    double h, {
    void Function(Face f)? onLeft,
    void Function(Face f)? onRight,
    void Function(Face f)? onTop,
  }) {
    void side(Face f, double w, double h, Color color, void Function(Face f)? draw) {
      final q = f._quad(0, 0, w, h);
      fillPath(q, color);
      strokePath(q, inks.outline, 0.7);
      draw?.call(f);
    }

    side(left(x, y + d, z + h), w, h, inks.left, onLeft);
    side(right(x + w, y + d, z + h), d, h, inks.right, onRight);
    side(top(x, y, z + h), w, d, inks.top, onTop);
    wire([iso(x, y + d, z + h), iso(x + w, y + d, z + h), iso(x + w, y, z + h)], inks.edge);
  }

  /// An upright cylinder in flat tone strips. [onTop] draws around its centre.
  void cylinder(double x, double y, double z, double r, double h, {void Function(Face f)? onTop}) {
    final o = iso(x, y, z);
    final rx = r * 1.2247, ry = r * 0.7071;
    const n = 10;
    Offset q(int i) {
      final t = math.pi * (1 - i / n);
      return o + Offset(rx * math.cos(t), ry * math.sin(t));
    }

    final up = Offset(0, -h);
    for (var i = 0; i < n; i++) {
      final a = q(i), b = q(i + 1);
      final color = i < 2 || (i >= 4 && i < 6) ? inks.left : (i < 4 ? inks.top : inks.right);
      final strip = Path()..addPolygon([a, b, b + up, a + up], true);
      fillPath(strip, color);
      strokePath(strip, color, 0.3);
    }
    strokePath(
      Path()
        ..moveTo(o.dx - rx, o.dy - h)
        ..lineTo(o.dx - rx, o.dy)
        ..arcTo(Rect.fromCenter(center: o, width: rx * 2, height: ry * 2), math.pi, -math.pi, false)
        ..lineTo(o.dx + rx, o.dy - h),
      inks.outline,
      0.8,
    );
    final f = top(x, y, z + h);
    f
      ..disc(0, 0, r, inks.top)
      ..ring(0, 0, r, inks.outline, width: 0.7);
    onTop?.call(f);
  }

  /// The soft ground under an object.
  void halo(double x, double y, double w, double d, double z) => top(x, y, z)
    ..fill(-5, -5, w + 10, d + 10, inks.halo, r: 9)
    ..fill(-2, -2, w + 4, d + 4, inks.halo, r: 5);

  /// A cable from [from] to [to], with dots running along it while [flows].
  void cable(Offset from, Offset c1, Offset c2, Offset to, {double width = 2.6, bool flows = false}) {
    final path = Path()
      ..moveTo(from.dx, from.dy)
      ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, to.dx, to.dy);
    strokePath(path, inks.cable, width, round: true);
    if (!flows) return;
    final metric = path.computeMetrics().first;
    live((pen, f) {
      final gap = 13 / pen.scale, start = f.still ? gap / 2 : (f.seconds * 16 / pen.scale) % gap;
      for (var d = start; d < metric.length; d += gap) {
        final t = metric.getTangentForOffset(d);
        if (t != null) pen.canvas.drawCircle(t.position, 1.1 / pen.scale, Paint()..color = pen.inks.text);
      }
    });
  }
}
