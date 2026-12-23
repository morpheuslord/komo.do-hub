import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../theme/theme.dart';
import '../theme/tokens.dart';

/// One series of a [UsageChart].
class UsageSeries {
  const UsageSeries(this.label, this.points, {this.metric, this.primary = false});

  final String label;

  /// (unix ms, percent 0 to 100), oldest first.
  final List<(int, double)> points;

  /// What the series measures, which picks its colour. Without one the
  /// series is drawn in ink if [primary] and in grey otherwise.
  final Metric? metric;

  /// Drawn on top of the others, with a slightly heavier line.
  final bool primary;
}

/// Usage over time on a muted grid. Each series takes its metric's colour
/// with a soft fill below it; the legend shows each latest figure, which
/// turns amber or red when it is high.
class UsageChart extends StatelessWidget {
  const UsageChart({super.key, required this.series, this.height = 180, this.warnAt = 75, this.dangerAt = 90});

  final List<UsageSeries> series;
  final double height;
  final double warnAt;
  final double dangerAt;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final all = series.expand((s) => s.points).toList();
    if (all.length < 2) {
      return SizedBox(
        height: height,
        child: Center(child: Text('Not enough history yet', style: context.text.bodySmall)),
      );
    }
    final minX = all.map((e) => e.$1).reduce((a, b) => a < b ? a : b).toDouble();
    final maxX = all.map((e) => e.$1).reduce((a, b) => a > b ? a : b).toDouble();
    final span = Duration(milliseconds: (maxX - minX).toInt());
    final timeFormat = span.inHours >= 36 ? DateFormat.MMMd() : DateFormat.Hm();
    final labelStyle = mono(context, size: 10, color: p.textMuted);

    Color colorOf(UsageSeries s) {
      if (s.metric != null) return p.series.of(s.metric!);
      return s.primary ? p.ink : p.textMuted;
    }

    // Primary series last, so it draws on top.
    final ordered = [...series.where((s) => !s.primary), ...series.where((s) => s.primary)];

    LineChartBarData bar(UsageSeries s) {
      final c = colorOf(s);
      final fill = s.metric != null || s.primary;
      return LineChartBarData(
        spots: [for (final (t, v) in s.points) FlSpot(t.toDouble(), v.clamp(0, 100))],
        isCurved: true,
        curveSmoothness: 0.2,
        preventCurveOverShooting: true,
        color: s.metric == null && !s.primary ? c.withValues(alpha: 0.7) : c,
        barWidth: s.primary ? 1.75 : 1.5,
        dotData: const FlDotData(show: false),
        belowBarData: BarAreaData(
          show: fill,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              c.withValues(alpha: p.isDark ? 0.22 : 0.16),
              c.withValues(alpha: 0),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: Space.x5,
          runSpacing: Space.x2,
          children: [
            for (final s in series)
              _LegendEntry(
                series: s,
                color: colorOf(s),
                showDot: series.length > 1,
                warnAt: warnAt,
                dangerAt: dangerAt,
              ),
          ],
        ),
        const SizedBox(height: Space.x3),
        SizedBox(
          height: height,
          child: Semantics(
            label: 'Chart of ${series.map((s) => s.label).join(' and ')} over ${span.inHours} hours',
            child: LineChart(
              LineChartData(
                minX: minX,
                maxX: maxX,
                minY: 0,
                maxY: 100,
                clipData: const FlClipData.all(),
                lineBarsData: [for (final s in ordered) bar(s)],
                gridData: FlGridData(
                  drawVerticalLine: false,
                  horizontalInterval: 25,
                  getDrawingHorizontalLine: (_) => FlLine(color: p.hairline, strokeWidth: 1),
                ),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 32,
                      interval: 50,
                      getTitlesWidget: (v, meta) => Text('${v.toInt()}%', style: labelStyle),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      interval: (maxX - minX) / 3,
                      getTitlesWidget: (v, meta) {
                        if (v == meta.min || v == meta.max) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(top: Space.x1),
                          child: Text(
                            timeFormat.format(DateTime.fromMillisecondsSinceEpoch(v.toInt())),
                            style: labelStyle,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                lineTouchData: LineTouchData(
                  getTouchedSpotIndicator: (barData, indexes) => [
                    for (final _ in indexes)
                      TouchedSpotIndicatorData(
                        FlLine(color: p.hairlineStrong, strokeWidth: 1),
                        FlDotData(
                          getDotPainter: (spot, _, bar, _) => FlDotCirclePainter(
                            radius: 3.5,
                            color: bar.color ?? p.ink,
                            strokeWidth: 2,
                            strokeColor: p.surface,
                          ),
                        ),
                      ),
                  ],
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipColor: (_) => p.surfaceRaised,
                    tooltipBorder: BorderSide(color: p.hairlineStrong),
                    tooltipBorderRadius: Radii.controlAll,
                    fitInsideHorizontally: true,
                    getTooltipItems: (spots) => [
                      for (final (i, s) in spots.indexed)
                        LineTooltipItem(
                          i == 0 ? '${DateFormat.Hm().format(DateTime.fromMillisecondsSinceEpoch(s.x.toInt()))}\n' : '',
                          mono(context, size: 10.5, color: p.textMuted),
                          textAlign: TextAlign.start,
                          children: [
                            TextSpan(
                              text: '● ',
                              style: TextStyle(color: colorOf(ordered[s.barIndex])),
                            ),
                            TextSpan(
                              text: '${ordered[s.barIndex].label} ${s.y.toStringAsFixed(0)}%',
                              style: mono(context, size: 11, color: p.textPrimary),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              duration: Motion.base,
              curve: Motion.ease,
            ),
          ),
        ),
      ],
    );
  }
}

/// A series' dot, label and latest figure above the chart.
class _LegendEntry extends StatelessWidget {
  const _LegendEntry({
    required this.series,
    required this.color,
    required this.showDot,
    required this.warnAt,
    required this.dangerAt,
  });

  final UsageSeries series;
  final Color color;
  final bool showDot;
  final double warnAt;
  final double dangerAt;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final latest = series.points.isEmpty ? null : series.points.last.$2.clamp(0, 100).toDouble();
    final valueColor = latest == null
        ? p.textMuted
        : p.usage(latest, series.metric == null ? p.textPrimary : color, warnAt: warnAt, dangerAt: dangerAt);
    return Semantics(
      label: latest == null ? series.label : '${series.label} now ${latest.toStringAsFixed(0)} percent',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: Space.x1 + 2),
          ],
          Text(series.label, style: context.text.labelMedium),
          if (latest != null) ...[
            const SizedBox(width: Space.x2),
            Text(
              '${latest.toStringAsFixed(0)}%',
              style: mono(context, size: 14, color: valueColor, weight: FontWeight.w700),
            ),
          ],
        ],
      ),
    );
  }
}
