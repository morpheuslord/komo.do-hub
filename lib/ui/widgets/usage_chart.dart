import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../theme/theme.dart';
import '../theme/tokens.dart';

/// One series of a [UsageChart].
class UsageSeries {
  const UsageSeries(this.label, this.points, {this.primary = false});

  final String label;

  /// (unix ms, percent 0 to 100), oldest first.
  final List<(int, double)> points;

  /// The series drawn in ink. The others are drawn in a neutral grey.
  final bool primary;
}

/// Usage over time on a muted grid, one series in ink and the rest quiet.
class UsageChart extends StatelessWidget {
  const UsageChart({super.key, required this.series, this.height = 180});

  final List<UsageSeries> series;
  final double height;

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

    LineChartBarData bar(UsageSeries s) => LineChartBarData(
          spots: [for (final (t, v) in s.points) FlSpot(t.toDouble(), v.clamp(0, 100))],
          isCurved: true,
          curveSmoothness: 0.2,
          preventCurveOverShooting: true,
          color: s.primary ? p.ink : p.textMuted.withValues(alpha: 0.7),
          barWidth: s.primary ? 1.75 : 1.25,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(
            show: s.primary,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [p.ink.withValues(alpha: 0.12), p.ink.withValues(alpha: 0)],
            ),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: Space.x4,
          children: [
            for (final s in series)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 2,
                    color: s.primary ? p.ink : p.textMuted,
                  ),
                  const SizedBox(width: Space.x1 + 2),
                  Text(s.label, style: context.text.labelSmall),
                ],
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
                lineBarsData: [for (final s in series.where((s) => !s.primary)) bar(s), for (final s in series.where((s) => s.primary)) bar(s)],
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
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipColor: (_) => p.ink,
                    tooltipBorderRadius: Radii.controlAll,
                    fitInsideHorizontally: true,
                    getTooltipItems: (spots) => [
                      for (final s in spots)
                        LineTooltipItem(
                          '${s.y.toStringAsFixed(0)}%  ${DateFormat.Hm().format(DateTime.fromMillisecondsSinceEpoch(s.x.toInt()))}',
                          mono(context, size: 11, color: p.onInk),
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
