import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/surfaces.dart';
import '../proxmox/charts.dart';
import '../proxmox/tasks/task_words.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';

/// What uses most on all servers together, over time.
class BusiestScreen extends ConsumerStatefulWidget {
  const BusiestScreen({super.key, required this.system});
  final String system;

  @override
  ConsumerState<BusiestScreen> createState() => _BusiestScreenState();
}

class _BusiestScreenState extends ConsumerState<BusiestScreen> {
  static const _spans = {'hour': 'Hour', 'day': 'Day', 'week': 'Week', 'month': 'Month', 'year': 'Year'};
  static const _kinds = {
    'guest-cpu': 'CPU of guests',
    'guest-memory': 'Memory of guests',
    'node-cpu': 'CPU of nodes',
    'node-memory': 'Memory of nodes',
    'storage-usage': 'Storage in use',
  };
  String _span = 'day';

  @override
  Widget build(BuildContext context) {
    final query = {'timeframe': _span, 'leaderboard-type': _kinds.keys.toList()};
    final value = watchGet(ref, widget.system, '/resources/top-entities', query);
    return Scaffold(
      appBar: AppBar(title: const Text('What uses most')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x2),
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
              ],
            ),
          ),
          Expanded(
            child: SystemBody(
              system: widget.system,
              value: value,
              onRetry: () => refreshGet(ref, widget.system, '/resources/top-entities', query),
              builder: (context, data) {
                final j = J.of(data);
                final parts = [for (final k in _kinds.entries) (k.value, _Busy.list(j.objs(k.key)))];
                if (parts.every((p) => p.$2.isEmpty)) {
                  return const EmptyState(icon: Ic.chartLine, title: 'Not enough history yet');
                }
                return ListView(
                  padding: pagePadding,
                  children: [
                    for (final (title, all) in parts)
                      if (all.isNotEmpty) ...[
                        PageHeader(title),
                        ?_chart(context, title, all),
                        const SizedBox(height: Space.x2),
                        LinkPanel([
                          for (final b in all)
                            LinkRow(
                              null,
                              b.name,
                              null,
                              subtitle: dots([b.where, 'highest ${b.most.round()}%']),
                              trailing: '${b.mean.round()}%',
                            ),
                        ]),
                      ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  static Widget? _chart(BuildContext context, String title, List<_Busy> all) {
    final top = all.take(3).toList();
    final samples = <int, Map<String, Object?>>{};
    for (final (i, b) in top.indexed) {
      for (final (t, v) in b.points) {
        (samples[t] ??= {'time': t})['$i'] = v;
      }
    }
    final times = samples.keys.toList()..sort();
    return chartPanel(
      context,
      RrdChart('The first three', [
        for (final (i, b) in top.indexed)
          RrdLine(
            b.name,
            (s) => s.numberOrNull('$i'),
            metric: const [Metric.cpu, Metric.memory, Metric.disk][i],
            primary: i == 0,
          ),
      ]),
      [for (final t in times) J(samples[t]!)],
    );
  }
}

class _Busy {
  _Busy(this.name, this.where, this.points);

  final String name;
  final String where;

  /// Seconds and percent.
  final List<(int, double)> points;

  late final double most = points.fold(0, (m, p) => math.max(m, p.$2));
  late final double mean = points.isEmpty ? 0 : points.fold<double>(0, (a, p) => a + p.$2) / points.length;

  /// Highest first, though the server lists them the other way round.
  static List<_Busy> list(List<J> rows) => [
    for (final r in rows)
      () {
        final o = r.obj('resource'), data = r.obj('rrd-data');
        final start = data.integer('start'), step = data.integer('resolution');
        final raw = data.raw['data'];
        return _Busy(
          o.str('name', o.str('storage', o.str('node', o.str('id')))),
          dots([r.str('remote'), o.str('node')]),
          [
            if (raw is List)
              for (final (i, v) in raw.indexed)
                if (v is num) (start + i * step, v.toDouble() * 100),
          ],
        );
      }(),
  ].where((b) => b.points.isNotEmpty).toList()..sort((a, b) => b.mean.compareTo(a.mean));
}

/// How the tasks of the last days ended, by what they did and by server.
class TaskCountsScreen extends ConsumerStatefulWidget {
  const TaskCountsScreen({super.key, required this.system});
  final String system;

  @override
  ConsumerState<TaskCountsScreen> createState() => _TaskCountsScreenState();
}

class _TaskCountsScreenState extends ConsumerState<TaskCountsScreen> {
  int _days = 7;

  /// Fixed while the page is open, or every refresh would be a new question.
  final _now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  @override
  Widget build(BuildContext context) {
    final query = {'since': _now - _days * 86400, 'limit': 0};
    final value = watchGet(ref, widget.system, '/remotes/tasks/statistics', query);
    return Scaffold(
      appBar: AppBar(title: const Text('How tasks ended')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x2),
            child: Wrap(
              spacing: Space.x2,
              children: [
                for (final d in const [1, 7, 30])
                  ChoiceChip(
                    label: Text(d == 1 ? 'Last day' : 'Last $d days'),
                    selected: _days == d,
                    onSelected: (_) => setState(() => _days = d),
                  ),
              ],
            ),
          ),
          Expanded(
            child: SystemBody(
              system: widget.system,
              value: value,
              onRetry: () => refreshGet(ref, widget.system, '/remotes/tasks/statistics', query),
              builder: (context, data) {
                final kinds = _rows(J.of(data).obj('by-type')), servers = _rows(J.of(data).obj('by-remote'));
                if (kinds.isEmpty && servers.isEmpty) {
                  return const EmptyState(icon: Ic.listChecks, title: 'No tasks in this time');
                }
                return ListView(
                  padding: pagePadding,
                  children: [
                    if (servers.isNotEmpty) ...[
                      const PageHeader('By server'),
                      LinkPanel([for (final (k, v) in servers) _row(k, v)]),
                    ],
                    if (kinds.isNotEmpty) ...[
                      const PageHeader('By what they did'),
                      LinkPanel([for (final (k, v) in kinds) _row(taskWords(k, ''), v)]),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// The ones with most failures first.
  static List<(String, J)> _rows(J j) =>
      [for (final e in j.raw.entries) (e.key, J.of(e.value))]
        ..sort((a, b) => b.$2.integer('error').compareTo(a.$2.integer('error')));

  static LinkRow _row(String name, J v) {
    final bad = v.integer('error'), warned = v.integer('warning');
    return LinkRow(
      null,
      name,
      null,
      subtitle: dots([if (bad > 0) '$bad failed', if (warned > 0) many(warned, 'warning')]).ifEmpty('All fine'),
      trailing: '${v.integer('ok')} fine',
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
