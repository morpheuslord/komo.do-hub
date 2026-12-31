import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/security/secret_clipboard.dart';
import '../icons.dart';
import '../theme/theme.dart';
import '../theme/tokens.dart';

/// A bordered surface: hairline edge, no shadow.
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Space.x4),
    this.onTap,
    this.onLongPress,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: color ?? p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: Radii.cardAll,
        side: BorderSide(color: p.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// A heading above a group, with an optional trailing control.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing, this.padding});

  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding ?? const EdgeInsets.fromLTRB(Space.x4, Space.x6, Space.x4, Space.x2),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: context.text.titleSmall!.copyWith(color: context.palette.textSecondary)),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// A label and a value on one line. Long values wrap below.
class KeyValueRow extends StatelessWidget {
  const KeyValueRow(this.label, this.value, {super.key, this.mono = false, this.copyable = false, this.valueWidget});

  final String label;
  final String value;
  final bool mono;
  final bool copyable;
  final Widget? valueWidget;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final valueStyle = mono ? monoStyle(context, size: 12.5) : context.text.bodyMedium;
    return InkWell(
      onLongPress: copyable ? () => copyToClipboard(context, value, what: label) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 112,
              child: Text(label, style: context.text.bodyMedium!.copyWith(color: p.textSecondary)),
            ),
            const SizedBox(width: Space.x3),
            Expanded(
              child: valueWidget ?? Text(value.isEmpty ? '–' : value, style: valueStyle, textAlign: TextAlign.start),
            ),
            if (copyable && value.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: Space.x2),
                child: InkResponse(
                  radius: 20,
                  onTap: () => copyToClipboard(context, value, what: label),
                  child: Icon(Ic.copy, size: 16, color: p.textMuted, semanticLabel: 'Copy $label'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

TextStyle monoStyle(BuildContext context, {double size = 13, Color? color}) => mono(context, size: size, color: color);

/// Copies [value] and says so. A [secret] is kept out of Android's preview
/// of what was copied, and taken off the clipboard again after [clearAfter].
Future<void> copyToClipboard(
  BuildContext context,
  String value, {
  String what = 'Value',
  bool secret = false,
  Duration? clearAfter,
}) async {
  if (secret) {
    await SecretClipboard.copy(value, clearAfter: clearAfter);
  } else {
    await Clipboard.setData(ClipboardData(text: value));
  }
  if (!context.mounted) return;
  unawaited(HapticFeedback.selectionClick());
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text('$what copied'), duration: const Duration(seconds: 2)));
}

/// A thin usage bar with its label and figure. The bar and icon take the
/// [metric]'s series colour, and turn amber past [warnAt] and red past
/// [dangerAt] so high usage stands out from the series hue.
class MetricBar extends StatelessWidget {
  const MetricBar({
    super.key,
    required this.label,
    required this.percent,
    this.detail,
    this.warnAt = 75,
    this.dangerAt = 90,
    this.icon,
    this.metric,
  });

  /// Marks the coloured fill, so tests can measure it.
  static const fillKey = ValueKey('metric-bar-fill');

  /// Marks the track the fill runs along.
  static const trackKey = ValueKey('metric-bar-track');

  final String label;
  final double percent;
  final String? detail;
  final double warnAt;
  final double dangerAt;
  final IconData? icon;

  /// What the bar measures, which picks its colour. Without one the bar is
  /// drawn in ink.
  final Metric? metric;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final v = percent.isNaN ? 0.0 : percent.clamp(0, 100).toDouble();
    final high = v >= warnAt;
    final seriesColor = metric == null ? p.ink : p.series.of(metric!);
    final barColor = p.usage(v, seriesColor, warnAt: warnAt, dangerAt: dangerAt);
    return Semantics(
      label: '$label ${v.toStringAsFixed(0)} percent${detail == null ? '' : ', $detail'}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: metric == null ? p.textMuted : barColor),
                const SizedBox(width: Space.x1 + 2),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(label, style: context.text.labelMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(width: Space.x2),
              Expanded(
                child: detail == null
                    ? const SizedBox.shrink()
                    : Text(
                        detail!,
                        style: monoStyle(context, size: 11.5, color: p.textMuted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                      ),
              ),
              const SizedBox(width: Space.x2),
              Text(
                '${v.toStringAsFixed(0)}%',
                style: monoStyle(context, size: 12.5, color: high ? barColor : p.textPrimary),
              ),
            ],
          ),
          const SizedBox(height: Space.x1 + 2),
          ClipRRect(
            borderRadius: const BorderRadius.all(Radius.circular(2)),
            child: SizedBox(
              key: MetricBar.trackKey,
              height: 4,
              child: Stack(
                // Expand so the fill gets the track's full height; a loose
                // child would size the empty ColoredBox to nothing. The
                // FractionallySizedBox itself fills the track, but it lays its
                // child out at widthFactor x the track width and aligns it to
                // the start, so the fill stays percent wide (see
                // test/widgets/metric_bar_test.dart).
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: p.surfaceSunken),
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: v / 100),
                    duration: MediaQuery.of(context).disableAnimations ? Duration.zero : Motion.slow,
                    curve: Motion.ease,
                    builder: (context, f, _) => FractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: f,
                      child: ColoredBox(key: MetricBar.fillKey, color: barColor),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown when a list has nothing in it.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Space.x8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                border: Border.all(color: p.hairlineStrong),
                borderRadius: Radii.cardAll,
              ),
              child: Icon(icon, size: 22, color: p.textSecondary),
            ),
            const SizedBox(height: Space.x4),
            Text(title, style: context.text.titleMedium, textAlign: TextAlign.center),
            if (message != null) ...[
              const SizedBox(height: Space.x2),
              Text(
                message!,
                style: context.text.bodyMedium!.copyWith(color: p.textSecondary),
                textAlign: TextAlign.center,
              ),
            ],
            if (action != null) ...[const SizedBox(height: Space.x5), action!],
          ],
        ),
      ),
    );
  }
}

/// Grey placeholder rows while the first load runs.
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.rows = 6});

  final int rows;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: const BorderRadius.all(Radius.circular(4))),
    );
    return ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(Space.x4),
      itemCount: rows,
      separatorBuilder: (_, _) => const SizedBox(height: Space.x2),
      itemBuilder: (context, i) => Semantics(
        label: i == 0 ? 'Loading' : null,
        child: Panel(
          child: Row(
            children: [
              bar(8, 8),
              const SizedBox(width: Space.x3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    bar(140.0 + (i % 3) * 30, 12),
                    const SizedBox(height: Space.x2),
                    bar(90, 10),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Rack Hub mark, drawn in the ink colour of the theme.
class AppMark extends StatelessWidget {
  const AppMark({super.key, this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: ColorFiltered(
        colorFilter: ColorFilter.mode(context.palette.ink, BlendMode.srcIn),
        child: Image.asset(
          'assets/images/logo-mark.png',
          width: size,
          height: size,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );
  }
}
