import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tokens.dart';

/// Colours of one theme that Material's [ColorScheme] has no role for.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.background,
    required this.surface,
    required this.surfaceRaised,
    required this.surfaceSunken,
    required this.hairline,
    required this.hairlineStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.ink,
    required this.onInk,
    required this.tones,
    required this.series,
    required this.isDark,
  });

  final Color background;
  final Color surface;
  final Color surfaceRaised;
  final Color surfaceSunken;
  final Color hairline;
  final Color hairlineStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;

  /// The one accent: black in the light theme, white in the dark theme.
  final Color ink;
  final Color onInk;
  final Tones tones;

  /// One hue per measured quantity, for charts and usage bars.
  final SeriesColors series;
  final bool isDark;

  /// The colour of a usage figure: [normal] until it passes [warnAt], then
  /// the warning tone, then the danger tone past [dangerAt].
  Color usage(double percent, Color normal, {double warnAt = 75, double dangerAt = 90}) {
    if (percent >= dangerAt) return tones.danger;
    if (percent >= warnAt) return tones.warning;
    return normal;
  }

  static const light = Palette(
    background: Ramp.n50,
    surface: Ramp.n0,
    surfaceRaised: Ramp.n0,
    surfaceSunken: Ramp.n100,
    hairline: Color(0x14000000),
    hairlineStrong: Color(0x29000000),
    textPrimary: Ramp.n950,
    textSecondary: Ramp.n600,
    textMuted: Ramp.n500,
    ink: Ramp.n950,
    onInk: Ramp.n0,
    tones: Tones.light,
    series: SeriesColors.light,
    isDark: false,
  );

  static const dark = Palette(
    background: Ramp.n1000,
    surface: Ramp.n950,
    surfaceRaised: Ramp.n900,
    surfaceSunken: Ramp.n900,
    hairline: Color(0x1FFFFFFF),
    hairlineStrong: Color(0x33FFFFFF),
    textPrimary: Ramp.n50,
    textSecondary: Ramp.n400,
    textMuted: Ramp.n500,
    ink: Ramp.n50,
    onInk: Ramp.n950,
    tones: Tones.dark,
    series: SeriesColors.dark,
    isDark: true,
  );

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(ThemeExtension<Palette>? other, double t) {
    if (other is! Palette) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return Palette(
      background: l(background, other.background),
      surface: l(surface, other.surface),
      surfaceRaised: l(surfaceRaised, other.surfaceRaised),
      surfaceSunken: l(surfaceSunken, other.surfaceSunken),
      hairline: l(hairline, other.hairline),
      hairlineStrong: l(hairlineStrong, other.hairlineStrong),
      textPrimary: l(textPrimary, other.textPrimary),
      textSecondary: l(textSecondary, other.textSecondary),
      textMuted: l(textMuted, other.textMuted),
      ink: l(ink, other.ink),
      onInk: l(onInk, other.onInk),
      tones: t < 0.5 ? tones : other.tones,
      series: t < 0.5 ? series : other.series,
      isDark: t < 0.5 ? isDark : other.isDark,
    );
  }
}

extension PaletteContext on BuildContext {
  Palette get palette => Theme.of(this).extension<Palette>()!;
  TextTheme get text => Theme.of(this).textTheme;
}

/// Monospace style for figures, ids, ports and logs.
TextStyle mono(BuildContext context, {double size = 13, Color? color, FontWeight weight = FontWeight.w400}) {
  return TextStyle(
    fontFamily: Fonts.mono,
    fontSize: size,
    height: 1.45,
    fontWeight: weight,
    color: color ?? context.palette.textPrimary,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}

ThemeData buildTheme(Palette p) {
  final scheme = ColorScheme(
    brightness: p.isDark ? Brightness.dark : Brightness.light,
    primary: p.ink,
    onPrimary: p.onInk,
    primaryContainer: p.surfaceSunken,
    onPrimaryContainer: p.textPrimary,
    secondary: p.textSecondary,
    onSecondary: p.surface,
    secondaryContainer: p.surfaceSunken,
    onSecondaryContainer: p.textPrimary,
    tertiary: p.textSecondary,
    onTertiary: p.surface,
    error: p.tones.danger,
    onError: p.isDark ? Ramp.n950 : Ramp.n0,
    surface: p.surface,
    onSurface: p.textPrimary,
    onSurfaceVariant: p.textSecondary,
    surfaceContainerLowest: p.background,
    surfaceContainerLow: p.surface,
    surfaceContainer: p.surface,
    surfaceContainerHigh: p.surfaceRaised,
    surfaceContainerHighest: p.surfaceSunken,
    outline: p.hairlineStrong,
    outlineVariant: p.hairline,
    shadow: Ramp.n1000,
    scrim: Ramp.n1000,
    inverseSurface: p.ink,
    onInverseSurface: p.onInk,
    inversePrimary: p.onInk,
    surfaceTint: Colors.transparent,
  );

  TextStyle t(double size, FontWeight w, Color c, {double height = 1.35, double tracking = 0}) => TextStyle(
    fontFamily: Fonts.sans,
    fontSize: size,
    fontWeight: w,
    height: height,
    letterSpacing: tracking,
    color: c,
  );

  final textTheme = TextTheme(
    displaySmall: t(32, FontWeight.w500, p.textPrimary, height: 1.15, tracking: -0.6),
    headlineMedium: t(26, FontWeight.w500, p.textPrimary, height: 1.2, tracking: -0.4),
    headlineSmall: t(22, FontWeight.w500, p.textPrimary, height: 1.25, tracking: -0.2),
    titleLarge: t(19, FontWeight.w500, p.textPrimary, height: 1.3),
    titleMedium: t(16, FontWeight.w500, p.textPrimary),
    titleSmall: t(14, FontWeight.w500, p.textPrimary),
    bodyLarge: t(16, FontWeight.w400, p.textPrimary, height: 1.5),
    bodyMedium: t(14, FontWeight.w400, p.textPrimary, height: 1.45),
    bodySmall: t(12.5, FontWeight.w400, p.textSecondary, height: 1.4),
    labelLarge: t(14, FontWeight.w500, p.textPrimary),
    labelMedium: t(12.5, FontWeight.w500, p.textSecondary),
    labelSmall: t(11.5, FontWeight.w500, p.textMuted, tracking: 0.1),
  );

  const hairlineWidth = 1.0;
  final hairlineSide = BorderSide(color: p.hairline, width: hairlineWidth);
  final overlay = WidgetStateProperty.resolveWith<Color?>((states) {
    if (states.contains(WidgetState.pressed)) return p.textPrimary.withValues(alpha: 0.10);
    if (states.contains(WidgetState.focused) || states.contains(WidgetState.hovered)) {
      return p.textPrimary.withValues(alpha: 0.05);
    }
    return null;
  });

  final overlayStyle = p.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark;

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: scheme.brightness,
    scaffoldBackgroundColor: p.background,
    canvasColor: p.background,
    fontFamily: Fonts.sans,
    textTheme: textTheme,
    extensions: [p],
    splashFactory: InkSparkle.splashFactory,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    dividerTheme: DividerThemeData(color: p.hairline, thickness: 1, space: 1),
    iconTheme: IconThemeData(color: p.textSecondary, size: 18),
    appBarTheme: AppBarTheme(
      backgroundColor: p.background,
      foregroundColor: p.textPrimary,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: Space.x4,
      systemOverlayStyle: overlayStyle.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
      ),
      titleTextStyle: textTheme.titleLarge,
      iconTheme: IconThemeData(color: p.textPrimary, size: 20),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: p.surfaceSunken,
      indicatorShape: const RoundedRectangleBorder(borderRadius: Radii.controlAll),
      height: 64,
      elevation: 0,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => textTheme.labelMedium!.copyWith(color: s.contains(WidgetState.selected) ? p.textPrimary : p.textMuted),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(size: 20, color: s.contains(WidgetState.selected) ? p.textPrimary : p.textMuted),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: p.surface,
      indicatorColor: p.surfaceSunken,
      selectedIconTheme: IconThemeData(color: p.textPrimary, size: 20),
      unselectedIconTheme: IconThemeData(color: p.textMuted, size: 20),
      selectedLabelTextStyle: textTheme.labelMedium!.copyWith(color: p.textPrimary),
      unselectedLabelTextStyle: textTheme.labelMedium!.copyWith(color: p.textMuted),
    ),
    cardTheme: CardThemeData(
      color: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: Radii.cardAll, side: hairlineSide),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: p.textSecondary,
      textColor: p.textPrimary,
      titleTextStyle: textTheme.titleSmall,
      subtitleTextStyle: textTheme.bodySmall,
      contentPadding: const EdgeInsets.symmetric(horizontal: Space.x4),
      minVerticalPadding: Space.x3,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? p.textPrimary.withValues(alpha: 0.12) : p.ink,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? p.textMuted : p.onInk,
        ),
        overlayColor: WidgetStateProperty.all(p.onInk.withValues(alpha: 0.08)),
        minimumSize: WidgetStateProperty.all(const Size(64, 48)),
        padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: Space.x5)),
        shape: WidgetStateProperty.all(const RoundedRectangleBorder(borderRadius: Radii.controlAll)),
        textStyle: WidgetStateProperty.all(textTheme.labelLarge),
        elevation: WidgetStateProperty.all(0),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? p.textMuted : p.textPrimary,
        ),
        overlayColor: overlay,
        side: WidgetStateProperty.all(BorderSide(color: p.hairlineStrong)),
        minimumSize: WidgetStateProperty.all(const Size(64, 48)),
        padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: Space.x4)),
        shape: WidgetStateProperty.all(const RoundedRectangleBorder(borderRadius: Radii.controlAll)),
        textStyle: WidgetStateProperty.all(textTheme.labelLarge),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.all(p.textPrimary),
        overlayColor: overlay,
        minimumSize: WidgetStateProperty.all(const Size(48, 48)),
        shape: WidgetStateProperty.all(const RoundedRectangleBorder(borderRadius: Radii.controlAll)),
        textStyle: WidgetStateProperty.all(textTheme.labelLarge),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? p.textMuted.withValues(alpha: 0.5) : p.textPrimary,
        ),
        overlayColor: overlay,
        minimumSize: WidgetStateProperty.all(const Size(48, 48)),
        shape: WidgetStateProperty.all(const RoundedRectangleBorder(borderRadius: Radii.controlAll)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      isDense: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x4),
      labelStyle: textTheme.bodyMedium!.copyWith(color: p.textSecondary),
      floatingLabelStyle: textTheme.labelMedium!.copyWith(color: p.textPrimary),
      hintStyle: textTheme.bodyMedium!.copyWith(color: p.textMuted),
      helperStyle: textTheme.bodySmall,
      errorStyle: textTheme.bodySmall!.copyWith(color: p.tones.danger),
      prefixIconColor: p.textMuted,
      suffixIconColor: p.textMuted,
      border: OutlineInputBorder(
        borderRadius: Radii.controlAll,
        borderSide: BorderSide(color: p.hairlineStrong),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: Radii.controlAll,
        borderSide: BorderSide(color: p.hairlineStrong),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: Radii.controlAll,
        borderSide: BorderSide(color: p.ink, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: Radii.controlAll,
        borderSide: BorderSide(color: p.tones.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: Radii.controlAll,
        borderSide: BorderSide(color: p.tones.danger, width: 1.5),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.ink : p.surface),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.onInk : p.textSecondary,
        ),
        side: WidgetStateProperty.all(BorderSide(color: p.hairlineStrong)),
        shape: WidgetStateProperty.all(const RoundedRectangleBorder(borderRadius: Radii.controlAll)),
        textStyle: WidgetStateProperty.all(textTheme.labelMedium),
        minimumSize: WidgetStateProperty.all(const Size(0, 44)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: p.surface,
      selectedColor: p.ink,
      disabledColor: p.surfaceSunken,
      side: BorderSide(color: p.hairlineStrong),
      shape: const RoundedRectangleBorder(borderRadius: Radii.controlAll),
      labelStyle: textTheme.labelMedium!.copyWith(color: p.textPrimary),
      secondaryLabelStyle: textTheme.labelMedium!.copyWith(color: p.onInk),
      checkmarkColor: p.onInk,
      padding: const EdgeInsets.symmetric(horizontal: Space.x2),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.onInk : p.textMuted),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.ink : p.surfaceSunken),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? p.ink : p.hairlineStrong,
      ),
    ),
    radioTheme: RadioThemeData(fillColor: WidgetStateProperty.all(p.ink)),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.ink : Colors.transparent),
      checkColor: WidgetStateProperty.all(p.onInk),
      side: BorderSide(color: p.hairlineStrong, width: 1.5),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(4))),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: p.ink,
      linearTrackColor: p.surfaceSunken,
      circularTrackColor: Colors.transparent,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.ink,
      contentTextStyle: textTheme.bodyMedium!.copyWith(color: p.onInk),
      actionTextColor: p.onInk,
      elevation: 0,
      insetPadding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x4),
      shape: const RoundedRectangleBorder(borderRadius: Radii.controlAll),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: p.surface,
      elevation: 0,
      modalElevation: 0,
      showDragHandle: true,
      dragHandleColor: p.hairlineStrong,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet))),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: const BorderRadius.all(Radius.circular(16)), side: hairlineSide),
      titleTextStyle: textTheme.titleLarge,
      contentTextStyle: textTheme.bodyMedium!.copyWith(color: p.textSecondary),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      elevation: 2,
      shadowColor: Ramp.n1000.withValues(alpha: 0.2),
      shape: RoundedRectangleBorder(borderRadius: Radii.controlAll, side: hairlineSide),
      textStyle: textTheme.bodyMedium,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: p.ink, borderRadius: Radii.controlAll),
      textStyle: textTheme.bodySmall!.copyWith(color: p.onInk),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: p.textPrimary,
      unselectedLabelColor: p.textMuted,
      labelStyle: textTheme.labelLarge,
      unselectedLabelStyle: textTheme.labelLarge,
      indicatorColor: p.ink,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: p.hairline,
      overlayColor: overlay,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.ink,
      selectionColor: p.textPrimary.withValues(alpha: 0.18),
      selectionHandleColor: p.ink,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(p.textMuted.withValues(alpha: 0.5)),
      radius: const Radius.circular(4),
      thickness: WidgetStateProperty.all(4),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: PredictiveBackPageTransitionsBuilder()},
    ),
  );
}
