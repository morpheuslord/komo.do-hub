import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../theme/theme.dart';
import '../theme/tokens.dart';
import 'iso.dart';

/// Something that can be drawn from data. Two drawings with an equal [key]
/// look the same, so the recorded picture is reused.
abstract class Drawing {
  const Drawing();

  Object get key;

  /// The part of the world to show.
  Rect get bounds;

  /// What the drawing says, for screen readers.
  String get label;

  /// Turns per second of the fan, for a drawing that has one.
  double get fanSpeed => 0;

  void draw(Pen pen);
}

/// Shows a [Drawing] as wide as there is room for, up to [maxWidth] and
/// [maxHeight].
///
/// Still parts are recorded once per change of data, theme or size. Moving
/// parts repaint about 30 times a second, and rest when the person has turned
/// animations off.
class DrawingView extends StatefulWidget {
  const DrawingView(
    this.drawing, {
    super.key,
    this.maxWidth = 380,
    this.maxHeight = double.infinity,
    this.picked,
    this.onPick,
  });

  final Drawing drawing;
  final double maxWidth;
  final double maxHeight;

  /// The item pulled out of the drawing, if it has items to pick.
  final int? picked;
  final ValueChanged<int>? onPick;

  @override
  State<DrawingView> createState() => _DrawingViewState();
}

class _DrawingViewState extends State<DrawingView> with TickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  late final AnimationController _pull = AnimationController(vsync: this, duration: Motion.slow, value: 1);
  final _clock = ValueNotifier<double>(0);

  Scene? _scene;
  Object? _builtFor;
  double _fan = 0;
  Duration _last = Duration.zero;
  int? _previous;
  bool _still = false;

  void _tick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    if (dt < 1 / 32) return;
    _last = elapsed;
    // A long gap means the screen was off: carry on from where it was.
    final step = dt > 0.1 ? 0.1 : dt;
    _fan += step * widget.drawing.fanSpeed * 2 * math.pi;
    _clock.value += step;
  }

  void _sync(bool moving) {
    if (moving && !_still) {
      if (!_ticker.isActive) {
        _last = Duration.zero;
        _ticker.start();
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void didUpdateWidget(DrawingView old) {
    super.didUpdateWidget(old);
    if (old.picked != widget.picked) {
      _previous = old.picked;
      if (_still) {
        _pull.value = 1;
      } else {
        _pull.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _pull.dispose();
    _clock.dispose();
    _scene?.dispose();
    super.dispose();
  }

  Scene _sceneAt(double scale, Palette palette) {
    final want = (widget.drawing.key, widget.drawing.runtimeType, scale, palette.isDark);
    if (_scene == null || _builtFor != want) {
      _scene?.dispose();
      final pen = Pen(Inks.of(palette), scale);
      widget.drawing.draw(pen);
      _scene = pen.finish();
      _builtFor = want;
    }
    return _scene!;
  }

  double _lift(int i) {
    final v = Motion.ease.transform(_pull.value);
    if (i == widget.picked) return v;
    if (i == _previous) return 1 - v;
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    _still = MediaQuery.disableAnimationsOf(context);
    final palette = context.palette;
    final b = widget.drawing.bounds;
    return LayoutBuilder(
      builder: (context, room) {
        final wide = room.maxWidth < widget.maxWidth ? room.maxWidth : widget.maxWidth;
        final scale = math.min(wide / b.width, widget.maxHeight / b.height);
        final scene = _sceneAt(scale, palette);
        _sync(scene.moving);
        Widget view = CustomPaint(
          size: b.size * scale,
          painter: _ScenePainter(scene, b.topLeft, scale, _frame, Listenable.merge([_clock, _pull])),
        );
        if (widget.onPick != null) {
          view = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              final i = scene.hit(d.localPosition / scale + b.topLeft);
              if (i != null) widget.onPick!(i);
            },
            child: view,
          );
        }
        return Semantics(
          image: true,
          label: widget.drawing.label,
          excludeSemantics: true,
          child: Center(heightFactor: 1, child: RepaintBoundary(child: view)),
        );
      },
    );
  }

  Frame _frame() => Frame(seconds: _clock.value, fan: _fan, still: _still, lift: _lift);
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.scene, this.origin, this.scale, this.frame, Listenable repaint) : super(repaint: repaint);

  final Scene scene;
  final Offset origin;
  final double scale;
  final Frame Function() frame;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..scale(scale)
      ..translate(-origin.dx, -origin.dy);
    scene.paint(canvas, frame());
  }

  @override
  bool shouldRepaint(_ScenePainter old) => old.scene != scene || old.scale != scale;
}
