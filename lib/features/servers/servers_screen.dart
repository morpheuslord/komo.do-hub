import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/resources.dart';
import '../../core/util/format.dart';
import '../../router.dart';
import '../../state/data.dart';
import '../../ui/drawings/looks.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';

class ServersScreen extends ConsumerStatefulWidget {
  const ServersScreen({super.key});

  @override
  ConsumerState<ServersScreen> createState() => _ServersScreenState();
}

class _ServersScreenState extends ConsumerState<ServersScreen> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(resourcesProvider(ResourceKind.server));
    Future<void> refresh() => ref.read(queryProvider(Query(ResourceKind.server.listRequest)).notifier).refresh();

    return Scaffold(
      appBar: AppBar(title: const Text('Servers')),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: AsyncBody(
          value: value,
          onRetry: refresh,
          builder: (context, all, notice) {
            final list = filterItems(all, _filter);
            return CustomScrollView(
              slivers: [
                if (notice != null) SliverToBoxAdapter(child: notice),
                SliverToBoxAdapter(
                  child: ListFilterField(hint: 'Filter servers', onChanged: (v) => setState(() => _filter = v)),
                ),
                if (all.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Ic.server,
                      title: 'No servers yet',
                      message: 'Connect a server to Komodo Core and it shows up here',
                    ),
                  )
                else if (list.isEmpty)
                  const SliverFillRemaining(hasScrollBody: false, child: NoMatches())
                else
                  SliverPadding(
                    padding: listPadding,
                    sliver: SliverList.separated(
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const SizedBox(height: Space.x2),
                      itemBuilder: (context, i) => ServerTile(server: list[i]),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A server with its state and a compact line of CPU, memory and disk.
class ServerTile extends StatelessWidget {
  const ServerTile({super.key, required this.server});

  final ResourceItem server;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final stats = server.info.has('stats') ? SystemStatsView(server.info.obj('stats')) : null;
    final version = server.info.strOrNull('version');
    final region = server.info.str('region');
    final sub = [if (region.isNotEmpty) region, if (version != null) 'v$version'].join(' · ');
    return Panel(
      onTap: () => context.push(Routes.server(server.id)),
      padding: const EdgeInsets.all(Space.x3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              RowGlyph.server(linkOf(server)),
              const SizedBox(width: Space.x3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(server.name, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                    if (sub.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(sub, style: context.text.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ],
                  ],
                ),
              ),
              StatusLabel(server.state, dense: true),
              const SizedBox(width: Space.x1),
              Icon(Ic.chevronRight, size: 18, color: p.textMuted),
            ],
          ),
          if (stats != null && server.state == 'Ok') ...[
            const SizedBox(height: Space.x3),
            Row(
              children: [
                Expanded(
                  child: _Mini(label: 'CPU', metric: Metric.cpu, percent: stats.cpu),
                ),
                const SizedBox(width: Space.x3),
                Expanded(
                  child: _Mini(label: 'Mem', metric: Metric.memory, percent: stats.memPercent),
                ),
                const SizedBox(width: Space.x3),
                Expanded(
                  child: _Mini(label: 'Disk', metric: Metric.disk, percent: stats.diskPercent),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Mini extends StatelessWidget {
  const _Mini({required this.label, required this.metric, required this.percent});

  final String label;

  /// What the bar measures, which picks its series colour.
  final Metric metric;
  final double percent;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final v = percent.isNaN ? 0.0 : percent.clamp(0, 100).toDouble();
    // Same rule as MetricBar: the metric's hue, amber past 75, red past 90.
    final color = p.usage(v, p.series.of(metric));
    final high = v >= 75;
    return Semantics(
      label: '$label ${v.toStringAsFixed(0)} percent',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(label, style: context.text.labelSmall),
              const Spacer(),
              Text(Fmt.percent(v), style: monoStyle(context, size: 11, color: high ? color : p.textSecondary)),
            ],
          ),
          const SizedBox(height: Space.x1),
          ClipRRect(
            borderRadius: const BorderRadius.all(Radius.circular(2)),
            child: LinearProgressIndicator(
              value: v / 100,
              minHeight: 3,
              color: color,
              backgroundColor: p.surfaceSunken,
            ),
          ),
        ],
      ),
    );
  }
}
