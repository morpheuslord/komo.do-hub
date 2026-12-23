import 'package:flutter/animation.dart';
import 'package:flutter/painting.dart';

/// Design tokens for Komodo Hub.
///
/// The interface is black and white. Colour appears only where it means
/// something: the state of a server, container or job, a warning or an
/// error. Everything else comes from one neutral ramp.
abstract final class Ramp {
  static const n0 = Color(0xFFFFFFFF);
  static const n50 = Color(0xFFFAFAFA);
  static const n100 = Color(0xFFF4F4F4);
  static const n150 = Color(0xFFEDEDED);
  static const n200 = Color(0xFFE3E3E3);
  static const n300 = Color(0xFFD0D0D0);
  static const n400 = Color(0xFFA3A3A3);
  static const n500 = Color(0xFF737373);
  static const n600 = Color(0xFF575757);
  static const n700 = Color(0xFF3D3D3D);
  static const n800 = Color(0xFF262626);
  static const n850 = Color(0xFF1C1C1C);
  static const n900 = Color(0xFF141414);
  static const n950 = Color(0xFF0A0A0A);
  static const n1000 = Color(0xFF000000);
}

/// Colours that carry meaning. Each has a light and a dark variant, both
/// toned down so they sit inside the neutral palette.
class Tones {
  const Tones({
    required this.success,
    required this.warning,
    required this.danger,
    required this.info,
    required this.neutral,
  });

  final Color success;
  final Color warning;
  final Color danger;
  final Color info;
  final Color neutral;

  static const light = Tones(
    success: Color(0xFF15803D),
    warning: Color(0xFFB45309),
    danger: Color(0xFFDC2626),
    info: Color(0xFF1D4ED8),
    neutral: Ramp.n500,
  );

  static const dark = Tones(
    success: Color(0xFF4ADE80),
    warning: Color(0xFFFBBF24),
    danger: Color(0xFFF87171),
    info: Color(0xFF60A5FA),
    neutral: Ramp.n400,
  );
}

/// A measured quantity that charts and usage bars draw.
enum Metric { cpu, memory, disk, swap, networkIn, networkOut }

/// One hue per [Metric], so CPU reads as the same colour on every bar,
/// chart and legend. The colour names the series; it says nothing about
/// whether the figure is good or bad (that is [Tones.warning] and
/// [Tones.danger]), so no series hue sits near amber or red where usage
/// thresholds apply, and none is purple.
///
/// Light values are the 700 step (600 for blue) and dark values the 400
/// step, which keeps every series at least 4.5:1 against the surface it is
/// drawn on in both themes, enough for lines and for figures as text.
class SeriesColors {
  const SeriesColors({
    required this.cpu,
    required this.memory,
    required this.disk,
    required this.networkIn,
    required this.networkOut,
  });

  final Color cpu;
  final Color memory;
  final Color disk;
  final Color networkIn;
  final Color networkOut;

  Color of(Metric metric) => switch (metric) {
    Metric.cpu => cpu,
    // Swap is memory paged to disk, so it shares memory's hue.
    Metric.memory || Metric.swap => memory,
    Metric.disk => disk,
    Metric.networkIn => networkIn,
    Metric.networkOut => networkOut,
  };

  // Contrast on the light surface (#FFFFFF): cpu 5.17, memory 5.36,
  // disk 5.02, network in 5.47, network out 5.18.
  static const light = SeriesColors(
    cpu: Color(0xFF2563EB),
    memory: Color(0xFF0E7490),
    disk: Color(0xFF15803D),
    networkIn: Color(0xFF0F766E),
    networkOut: Color(0xFFC2410C),
  );

  // Contrast on the dark surface (#0A0A0A): cpu 7.79, memory 10.96,
  // disk 11.36, network in 10.64, network out 8.75.
  static const dark = SeriesColors(
    cpu: Color(0xFF60A5FA),
    memory: Color(0xFF22D3EE),
    disk: Color(0xFF4ADE80),
    networkIn: Color(0xFF2DD4BF),
    networkOut: Color(0xFFFB923C),
  );
}

/// Spacing on a 4 px grid.
abstract final class Space {
  static const x1 = 4.0;
  static const x2 = 8.0;
  static const x3 = 12.0;
  static const x4 = 16.0;
  static const x5 = 20.0;
  static const x6 = 24.0;
  static const x8 = 32.0;
  static const x10 = 40.0;
  static const x12 = 48.0;
}

/// Corner radii. Inner radius = outer radius minus padding, never below 4.
abstract final class Radii {
  static const control = 8.0;
  static const card = 12.0;
  static const sheet = 20.0;
  static const pill = 999.0;

  static const controlAll = BorderRadius.all(Radius.circular(control));
  static const cardAll = BorderRadius.all(Radius.circular(card));
}

/// One easing curve and three durations for the whole app. The curve is an
/// exponential ease-out, the same family as GSAP's `power3.out`.
abstract final class Motion {
  static const ease = Cubic(0.22, 1, 0.36, 1);
  static const fast = Duration(milliseconds: 140);
  static const base = Duration(milliseconds: 240);
  static const slow = Duration(milliseconds: 360);

  /// Gap between items of a staggered entrance.
  static const stagger = Duration(milliseconds: 28);
}

abstract final class Fonts {
  static const sans = 'SpaceGrotesk';
  static const mono = 'SpaceMono';
}
