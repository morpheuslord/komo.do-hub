import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import '../../ui/widgets/usage_chart.dart';
import '../state/system_api.dart';

/// One chart: its series by the names the figures have.
class RrdChart {
  const RrdChart(this.title, this.lines, {this.unit = RrdUnit.percent});
  final String title;
  final List<RrdLine> lines;
  final RrdUnit unit;
}

enum RrdUnit { percent, bytes, rate, plain }

class RrdLine {
  const RrdLine(this.label, this.value, {this.metric, this.primary = false});
  final String label;

  /// The figure in one sample, or null when it has none.
  final double? Function(J sample) value;
  final Metric? metric;
  final bool primary;
}

double? _percentOf(J s, String part, String whole) {
  final a = s.numberOrNull(part), b = s.numberOrNull(whole);
  return a == null || b == null || b <= 0 ? null : a / b * 100;
}

double? _times100(J s, String k) => s.has(k) ? s.number(k) * 100 : null;

/// The charts of a node in any of the products.
final nodeCharts = <RrdChart>[
  RrdChart('CPU', [
    RrdLine('CPU', (s) => _times100(s, 'cpu'), metric: Metric.cpu, primary: true),
    RrdLine('Waiting for drives', (s) => _times100(s, 'iowait') ?? _times100(s, 'cpu-iowait')),
  ]),
  RrdChart('Memory', [
    RrdLine(
      'Memory',
      (s) => _percentOf(s, 'memused', 'memtotal') ?? _percentOf(s, 'mem-used', 'mem-total'),
      metric: Metric.memory,
      primary: true,
    ),
    RrdLine('Swap', (s) => _percentOf(s, 'swapused', 'swaptotal') ?? _percentOf(s, 'swap-used', 'swap-total')),
  ]),
  RrdChart('Load', [
    RrdLine('Load', (s) => s.numberOrNull('loadavg') ?? s.numberOrNull('cpu-avg1'), primary: true),
  ], unit: RrdUnit.plain),
  RrdChart('Network', [
    RrdLine('In', (s) => s.numberOrNull('netin') ?? s.numberOrNull('net-in'), metric: Metric.networkIn, primary: true),
    RrdLine('Out', (s) => s.numberOrNull('netout') ?? s.numberOrNull('net-out'), metric: Metric.networkOut),
  ], unit: RrdUnit.rate),
  RrdChart('Drives', [
    RrdLine('Read', (s) => s.numberOrNull('disk-read'), metric: Metric.networkIn, primary: true),
    RrdLine('Written', (s) => s.numberOrNull('disk-write'), metric: Metric.networkOut),
  ], unit: RrdUnit.rate),
  RrdChart('System drive', [
    RrdLine(
      'Used',
      (s) => _percentOf(s, 'rootused', 'roottotal') ?? _percentOf(s, 'disk-used', 'disk-total'),
      metric: Metric.disk,
      primary: true,
    ),
  ]),
  RrdChart('Time lost waiting', [
    RrdLine('For drives', (s) => s.numberOrNull('pressureiosome'), metric: Metric.disk, primary: true),
    RrdLine('For CPU', (s) => s.numberOrNull('pressurecpusome'), metric: Metric.cpu),
    RrdLine('For memory', (s) => s.numberOrNull('pressurememorysome'), metric: Metric.memory),
  ]),
];

final guestCharts = <RrdChart>[
  RrdChart('CPU', [
    RrdLine('CPU', (s) => _times100(s, 'cpu') ?? _times100(s, 'cpu-current'), metric: Metric.cpu, primary: true),
  ]),
  RrdChart('Memory', [
    RrdLine(
      'Memory',
      (s) => _percentOf(s, 'mem', 'maxmem') ?? _percentOf(s, 'mem-used', 'mem-total'),
      metric: Metric.memory,
      primary: true,
    ),
  ]),
  RrdChart('Network', [
    RrdLine('In', (s) => s.numberOrNull('netin') ?? s.numberOrNull('net-in'), metric: Metric.networkIn, primary: true),
    RrdLine('Out', (s) => s.numberOrNull('netout') ?? s.numberOrNull('net-out'), metric: Metric.networkOut),
  ], unit: RrdUnit.rate),
  RrdChart('Disks', [
    RrdLine(
      'Read',
      (s) => s.numberOrNull('diskread') ?? s.numberOrNull('disk-read'),
      metric: Metric.networkIn,
      primary: true,
    ),
    RrdLine('Written', (s) => s.numberOrNull('diskwrite') ?? s.numberOrNull('disk-write'), metric: Metric.networkOut),
  ], unit: RrdUnit.rate),
  RrdChart('Time lost waiting', [
    RrdLine('For drives', (s) => s.numberOrNull('pressureiosome'), metric: Metric.disk, primary: true),
    RrdLine('For CPU', (s) => s.numberOrNull('pressurecpusome'), metric: Metric.cpu),
    RrdLine('For memory', (s) => s.numberOrNull('pressurememorysome'), metric: Metric.memory),
  ]),
];

final storageCharts = <RrdChart>[
  RrdChart('Used', [
    RrdLine(
      'Used',
      (s) => _percentOf(s, 'used', 'total') ?? _percentOf(s, 'disk-used', 'disk-total'),
      metric: Metric.disk,
      primary: true,
    ),
  ]),
  RrdChart('Drives', [
    RrdLine(
      'Read',
      (s) => s.numberOrNull('disk-read') ?? s.numberOrNull('read-bytes'),
      metric: Metric.networkIn,
      primary: true,
    ),
    RrdLine('Written', (s) => s.numberOrNull('disk-write') ?? s.numberOrNull('write-bytes'), metric: Metric.networkOut),
  ], unit: RrdUnit.rate),
];

/// Time a drive took for each request, from the time it was busy.
double? _delay(J s) {
  final ops = s.number('read_ios') + s.number('write_ios');
  return s.numberOrNull('io_ticks') == null || ops <= 0 ? null : s.number('io_ticks') * 1000 / ops;
}

final datastoreCharts = <RrdChart>[
  RrdChart('Used', [
    RrdLine('Used', (s) => s.numberOrNull('used'), metric: Metric.disk),
    RrdLine('Whole size', (s) => s.numberOrNull('total'), primary: false),
  ], unit: RrdUnit.bytes),
  RrdChart('Drives', [
    RrdLine('Read', (s) => s.numberOrNull('read_bytes'), metric: Metric.networkIn),
    RrdLine('Written', (s) => s.numberOrNull('write_bytes'), metric: Metric.networkOut),
  ], unit: RrdUnit.rate),
  RrdChart('Requests per second', [
    RrdLine('Reads', (s) => s.numberOrNull('read_ios'), metric: Metric.networkIn),
    RrdLine('Writes', (s) => s.numberOrNull('write_ios'), metric: Metric.networkOut),
  ], unit: RrdUnit.plain),
  const RrdChart('Wait for each request, in ms', [
    RrdLine('Wait for each request, in ms', _delay, metric: Metric.disk),
  ], unit: RrdUnit.plain),
];

/// One chart of [samples], each with its `time` in seconds, or null without
/// enough of them.
Widget? chartPanel(BuildContext context, RrdChart c, List<J> samples) {
  final series = [
    for (final l in c.lines)
      UsageSeries(
        l.label,
        [
          for (final s in samples)
            if (l.value(s) case final v?) (s.integer('time') * 1000, v),
        ],
        metric: l.metric,
        primary: l.primary,
      ),
  ].where((s) => s.points.length > 1).toList();
  if (series.isEmpty) return null;
  final most = series.expand((s) => s.points).fold<double>(0, (m, p) => math.max(m, p.$2));
  return Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (c.lines.length > 1) ...[
          Text(c.title, style: context.text.labelMedium!.copyWith(color: context.palette.textSecondary)),
          const SizedBox(height: Space.x2),
        ],
        UsageChart(
          height: 130,
          series: series,
          top: c.unit == RrdUnit.percent ? math.max(100, most) : (most <= 0 ? 1 : most * 1.15),
          format: switch (c.unit) {
            RrdUnit.percent => null,
            RrdUnit.bytes => (v) => Fmt.bytes(v),
            RrdUnit.rate => (v) => '${Fmt.bytes(v, decimals: 0)}/s',
            RrdUnit.plain => (v) => v.toStringAsFixed(v < 10 ? 1 : 0),
          },
        ),
      ],
    ),
  );
}

/// Figures over time with a choice of span, and of the average or the peak.
class RrdPanel extends ConsumerStatefulWidget {
  const RrdPanel({super.key, required this.system, required this.path, required this.charts});

  final String system;

  /// Ends in `rrddata`.
  final String path;
  final List<RrdChart> charts;

  @override
  ConsumerState<RrdPanel> createState() => _RrdPanelState();
}

class _RrdPanelState extends ConsumerState<RrdPanel> {
  static const _spans = {'hour': 'Hour', 'day': 'Day', 'week': 'Week', 'month': 'Month', 'year': 'Year'};
  String _span = 'hour';
  bool _peak = false;

  @override
  Widget build(BuildContext context) {
    final value = watchGet(ref, widget.system, widget.path, {'timeframe': _span, 'cf': _peak ? 'MAX' : 'AVERAGE'});
    final samples = jList(value.value);
    final shown = [for (final c in widget.charts) ?chartPanel(context, c, samples)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final e in _spans.entries)
                Padding(
                  padding: const EdgeInsets.only(right: Space.x2),
                  child: ChoiceChip(
                    label: Text(e.value),
                    selected: _span == e.key,
                    onSelected: (_) => setState(() => _span = e.key),
                  ),
                ),
              FilterChip(
                label: const Text('Peaks'),
                selected: _peak,
                showCheckmark: false,
                onSelected: (v) => setState(() => _peak = v),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.x2),
        if (value.hasError && !value.hasValue)
          Text(describeError(value.error!).$2, style: context.text.bodySmall)
        else if (!value.hasValue)
          const LinearProgressIndicator(minHeight: 2)
        else if (shown.isEmpty)
          Text('Not enough history yet', style: context.text.bodySmall),
        for (final w in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.x2),
            child: w,
          ),
      ],
    );
  }
}
