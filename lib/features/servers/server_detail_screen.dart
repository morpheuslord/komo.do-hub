import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/credentials.dart';
import '../../core/api/sockets.dart';
import '../../core/models/resources.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/actions.dart';
import '../../state/conditions.dart';
import '../../state/data.dart';
import '../../state/session.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/looks.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/resource_tile.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../../ui/widgets/usage_chart.dart';

/// Everything about one server: its load now and over time, its disks, what
/// runs on it, and the steps that act on all of its containers.
class ServerDetailScreen extends ConsumerWidget {
  const ServerDetailScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(resourcesProvider(ResourceKind.server));
    final server = list.value?.where((s) => s.id == id).firstOrNull;
    final stats = ref.watch(queryProvider(Query('GetSystemStats', {'server': id})));
    final name = server?.name ?? 'Server';

    Future<void> refresh() async {
      await Future.wait([
        ref.read(queryProvider(Query(ResourceKind.server.listRequest)).notifier).refresh(),
        ref.read(queryProvider(Query('GetSystemStats', {'server': id})).notifier).refresh(),
        ref.read(queryProvider(Query('ListContainers', {'server': id})).notifier).refresh(),
      ]);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [if (server != null) _ServerMenu(server: server)],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: AsyncBody(
          value: list,
          onRetry: refresh,
          builder: (context, _, notice) {
            if (server == null) {
              return const EmptyState(icon: Ic.server, title: 'Server not found', message: 'It may have been deleted');
            }
            final ok = server.state == 'Ok';
            return ListView(
              padding: const EdgeInsets.only(bottom: Space.x10),
              children: [
                ?notice,
                _Header(server: server),
                _Drawing(server: server, stats: stats.value),
                if (ok) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Space.x4, Space.x4, Space.x4, 0),
                    child: _Actions(server: server),
                  ),
                  const SectionHeader('Now'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.x4),
                    child: _LiveStats(stats: stats.value, fallback: server),
                  ),
                  const SectionHeader('History'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.x4),
                    child: _History(serverId: id),
                  ),
                  _Disks(stats: stats.value),
                ] else
                  Padding(
                    padding: const EdgeInsets.all(Space.x4),
                    child: InlineNotice(
                      server.state == 'Disabled'
                          ? 'This server is disabled in Komodo'
                          : 'Komodo Core can’t reach this server${server.info.obj('err').strOrNull('error') == null ? '' : ': ${server.info.obj('err').str('error')}'}',
                      tone: server.state == 'Disabled' ? NoticeTone.info : NoticeTone.danger,
                    ),
                  ),
                _SystemInfo(serverId: id, show: ok),
                _RunsHere(server: server),
                if (ok) _Containers(serverId: id),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.server});

  final ResourceItem server;

  @override
  Widget build(BuildContext context) {
    final i = server.info;
    final facts = [
      if (i.str('region').isNotEmpty) i.str('region'),
      if (i.strOrNull('version') != null) 'Periphery v${i.str('version')}',
      if (i.intOrNull('core_count') != null) '${i.integer('core_count')} cores',
    ];
    final address = i.strOrNull('external_address') ?? i.strOrNull('address') ?? i.strOrNull('public_ip');
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusLabel(server.state),
          if (facts.isNotEmpty) ...[
            const SizedBox(height: Space.x2),
            Text(facts.join(' · '), style: context.text.bodySmall),
          ],
          if (address != null && address.isNotEmpty) ...[
            const SizedBox(height: Space.x1),
            Text(address, style: monoStyle(context, size: 12, color: context.palette.textMuted)),
          ],
          if (server.tags.isNotEmpty) ...[
            const SizedBox(height: Space.x2),
            Wrap(spacing: Space.x1, runSpacing: Space.x1, children: [for (final t in server.tags) Tag(t)]),
          ],
        ],
      ),
    );
  }
}

/// The server with its lid off, its parts showing the same figures as the
/// bars under "Now".
class _Drawing extends StatelessWidget {
  const _Drawing({required this.server, required this.stats});

  final ResourceItem server;
  final dynamic stats;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
    child: DrawingView(
      ServerDrawing(figuresOf(server, stats: stats == null ? null : SystemStatsView(J.of(stats)))),
      maxHeight: 250,
    ),
  );
}

class _Actions extends ConsumerWidget {
  const _Actions({required this.server});

  final ResourceItem server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = {'server': server.id};
    final creds = ref.watch(clientProvider).credentials;
    final terminals = !server.info.boolean('terminals_disabled');
    return Wrap(
      spacing: Space.x2,
      runSpacing: Space.x2,
      children: [
        if (terminals)
          FilledButton.icon(
            onPressed: () => context.push(Routes.terminal, extra: ServerTerminal(server.id, name: server.name)),
            icon: const Icon(Ic.terminal, size: 16),
            label: Text(creds is SigningKeyCredentials ? 'Run command' : 'Terminal'),
          ),
        ExecutionBar(
          items: [
            ExecutionItem(
              Execution(
                type: 'RestartAllContainers',
                params: p,
                label: 'Restart all containers',
                confirm: 'Every container on ${server.name} restarts. Services on it are briefly unavailable',
              ),
              Ic.rotateCw,
            ),
            ExecutionItem(
              Execution(
                type: 'StopAllContainers',
                params: p,
                label: 'Stop all containers',
                confirm: 'Every container on ${server.name} stops until you start it again',
                destructive: true,
              ),
              Ic.square,
            ),
          ],
        ),
      ],
    );
  }
}

/// More steps for the server, in a menu.
class _ServerMenu extends ConsumerWidget {
  const _ServerMenu({required this.server});

  final ResourceItem server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = {'server': server.id};
    final n = server.name;
    final items = <(String, IconData, Execution)>[
      (
        'Start all containers',
        Ic.play,
        Execution(type: 'StartAllContainers', params: p, label: 'Start all containers'),
      ),
      (
        'Pause all containers',
        Ic.pause,
        Execution(
          type: 'PauseAllContainers',
          params: p,
          label: 'Pause all containers',
          confirm: 'Every container on $n pauses',
        ),
      ),
      (
        'Unpause all containers',
        Ic.play,
        Execution(type: 'UnpauseAllContainers', params: p, label: 'Unpause all containers'),
      ),
      (
        'Prune stopped containers',
        Ic.brushCleaning,
        Execution(
          type: 'PruneContainers',
          params: p,
          label: 'Prune containers',
          confirm: 'Removes every stopped container on $n. This can’t be undone',
          destructive: true,
        ),
      ),
      (
        'Prune unused images',
        Ic.layers,
        Execution(
          type: 'PruneImages',
          params: p,
          label: 'Prune images',
          confirm: 'Removes images on $n that no container uses. They download again when needed',
          destructive: true,
        ),
      ),
      (
        'Prune unused networks',
        Ic.network,
        Execution(
          type: 'PruneNetworks',
          params: p,
          label: 'Prune networks',
          confirm: 'Removes docker networks on $n that no container uses',
          destructive: true,
        ),
      ),
      (
        'Prune unused volumes',
        Ic.database,
        Execution(
          type: 'PruneVolumes',
          params: p,
          label: 'Prune volumes',
          confirm: 'Deletes every volume on $n that no container uses, with its data. This can’t be undone',
          destructive: true,
          typeToConfirm: n,
        ),
      ),
      (
        'Prune build cache',
        Ic.hammer,
        Execution(
          type: 'PruneDockerBuilders',
          params: p,
          label: 'Prune build cache',
          confirm: 'Runs docker builder prune on $n: the build cache is removed, so the next builds start cold',
          destructive: true,
        ),
      ),
      (
        'Prune buildx cache',
        Ic.boxes,
        Execution(
          type: 'PruneBuildx',
          params: p,
          label: 'Prune buildx cache',
          confirm: 'Runs docker buildx prune on $n: the buildx cache is removed, so the next builds start cold',
          destructive: true,
        ),
      ),
      (
        'Prune system',
        Ic.trash2,
        Execution(
          type: 'PruneSystem',
          params: p,
          label: 'Prune system',
          confirm:
              'Runs docker system prune --volumes on $n: stopped containers, unused networks, images, build '
              'cache and unused volumes with their data are removed. This can’t be undone',
          destructive: true,
          typeToConfirm: n,
        ),
      ),
    ];
    return PopupMenuButton<int>(
      tooltip: 'More steps',
      icon: const Icon(Ic.ellipsisVertical, size: 20),
      onSelected: (i) => runExecution(context, items[i].$3),
      itemBuilder: (context) => [
        for (final (i, (label, icon, e)) in items.indexed)
          PopupMenuItem(
            value: i,
            child: Row(
              children: [
                Icon(icon, size: 16, color: e.destructive ? context.palette.tones.danger : null),
                const SizedBox(width: Space.x3),
                Text(label, style: e.destructive ? TextStyle(color: context.palette.tones.danger) : null),
              ],
            ),
          ),
      ],
    );
  }
}

class _LiveStats extends StatelessWidget {
  const _LiveStats({required this.stats, required this.fallback});

  final dynamic stats;
  final ResourceItem fallback;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = SystemStatsView(stats != null ? J.of(stats) : fallback.info.obj('stats'));
    final load = s.loadAverage;
    final swapTotal = s.swapTotalGb ?? 0;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MetricBar(label: 'CPU', percent: s.cpu, icon: Ic.cpu, metric: Metric.cpu),
          const SizedBox(height: Space.x3),
          MetricBar(
            label: 'Memory',
            percent: s.memPercent,
            icon: Ic.memoryStick,
            metric: Metric.memory,
            detail: '${Fmt.gb(s.memUsedGb)} of ${Fmt.gb(s.memTotalGb)}',
          ),
          const SizedBox(height: Space.x3),
          MetricBar(
            label: 'Disk',
            percent: s.diskPercent,
            icon: Ic.hardDrive,
            metric: Metric.disk,
            detail: '${Fmt.gb(s.diskUsedGb)} of ${Fmt.gb(s.diskTotalGb)}',
          ),
          if (swapTotal > 0) ...[
            const SizedBox(height: Space.x3),
            MetricBar(
              label: 'Swap',
              percent: (s.swapUsedGb ?? 0) / swapTotal * 100,
              icon: Ic.arrowLeftRight,
              metric: Metric.swap,
              detail: '${Fmt.gb(s.swapUsedGb)} of ${Fmt.gb(swapTotal)}',
            ),
          ],
          const SizedBox(height: Space.x4),
          Divider(color: p.hairline),
          const SizedBox(height: Space.x3),
          Row(
            children: [
              Expanded(
                child: _Figure(label: 'Network in', value: '${Fmt.bytes(s.networkIn)}/s', metric: Metric.networkIn),
              ),
              Expanded(
                child: _Figure(label: 'Network out', value: '${Fmt.bytes(s.networkOut)}/s', metric: Metric.networkOut),
              ),
              if (load.has('one'))
                Expanded(
                  child: _Figure(
                    label: 'Load 1/5/15',
                    value:
                        '${load.number('one').toStringAsFixed(2)} ${load.number('five').toStringAsFixed(2)} '
                        '${load.number('fifteen').toStringAsFixed(2)}',
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value, this.metric});

  final String label;
  final String value;
  final Metric? metric;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (metric != null) ...[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: context.palette.series.of(metric!), shape: BoxShape.circle),
              ),
              const SizedBox(width: Space.x1 + 1),
            ],
            Flexible(child: Text(label, style: context.text.labelSmall)),
          ],
        ),
        const SizedBox(height: 2),
        Text(value, style: monoStyle(context, size: 12.5)),
      ],
    );
  }
}

/// CPU and memory over the last hours, from Komodo's stored stats.
class _History extends ConsumerStatefulWidget {
  const _History({required this.serverId});

  final String serverId;

  @override
  ConsumerState<_History> createState() => _HistoryState();
}

class _HistoryState extends ConsumerState<_History> {
  // Komodo granularity, and how many pages to read to cover the range.
  static const _ranges = [('1 h', '15-sec'), ('6 h', '1-min'), ('1 d', '5-min'), ('1 w', '1-hr')];
  int _range = 1;

  @override
  Widget build(BuildContext context) {
    final (_, granularity) = _ranges[_range];
    final q = Query('GetHistoricalServerStats', {'server': widget.serverId, 'granularity': granularity, 'page': 0});
    final value = ref.watch(queryProvider(q));
    final records = J.of(value.value).objs('stats');
    final cpu = <(int, double)>[];
    final mem = <(int, double)>[];
    for (final r in records.reversed) {
      final ts = r.integer('ts');
      cpu.add((ts, r.number('cpu_perc')));
      final total = r.number('mem_total_gb');
      mem.add((ts, total <= 0 ? 0 : r.number('mem_used_gb') / total * 100));
    }
    cpu.sort((a, b) => a.$1.compareTo(b.$1));
    mem.sort((a, b) => a.$1.compareTo(b.$1));

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [for (final (i, (label, _)) in _ranges.indexed) ButtonSegment(value: i, label: Text(label))],
            selected: {_range},
            onSelectionChanged: (s) => setState(() => _range = s.first),
          ),
          const SizedBox(height: Space.x4),
          if (value.isLoading && !value.hasValue)
            const SizedBox(height: 200, child: Center(child: CircularProgressIndicator(strokeWidth: 1.5)))
          else if (value.hasError && !value.hasValue)
            SizedBox(
              height: 120,
              child: Center(child: Text('History isn’t available', style: context.text.bodySmall)),
            )
          else
            UsageChart(
              series: [
                UsageSeries('CPU', cpu, metric: Metric.cpu, primary: true),
                UsageSeries('Memory', mem, metric: Metric.memory),
              ],
            ),
        ],
      ),
    );
  }
}

class _Disks extends StatelessWidget {
  const _Disks({required this.stats});

  final dynamic stats;

  @override
  Widget build(BuildContext context) {
    final disks = J.of(stats).objs('disks');
    if (disks.length < 2) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Disks'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: Panel(
            child: Column(
              children: [
                for (final (i, d) in disks.indexed) ...[
                  if (i > 0) const SizedBox(height: Space.x3),
                  MetricBar(
                    label: d.str('mount'),
                    percent: d.number('total_gb') <= 0 ? 0 : d.number('used_gb') / d.number('total_gb') * 100,
                    detail: '${Fmt.gb(d.number('used_gb'))} of ${Fmt.gb(d.number('total_gb'))}',
                    metric: Metric.disk,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SystemInfo extends ConsumerWidget {
  const _SystemInfo({required this.serverId, required this.show});

  final String serverId;
  final bool show;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!show) return const SizedBox.shrink();
    final info = J.of(ref.watch(queryProvider(Query('GetSystemInformation', {'server': serverId}))).value);
    if (info.raw.isEmpty) return const SizedBox.shrink();
    final rows = [
      ('Host name', info.str('host_name')),
      ('System', [info.str('name'), info.str('os')].where((s) => s.isNotEmpty).join(' ')),
      ('Kernel', info.str('kernel')),
      ('CPU', info.str('cpu_brand')),
      ('Architecture', info.str('cpu_arch')),
      (
        'Cores',
        info.has('logical_core_count')
            ? '${info.integer('core_count')} cores, ${info.integer('logical_core_count')} threads'
            : '',
      ),
    ].where((r) => r.$2.isNotEmpty).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('System'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: Panel(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (i, (k, v)) in rows.indexed) ...[
                  if (i > 0) const Divider(indent: Space.x4),
                  KeyValueRow(k, v, mono: k != 'System'),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Stacks and deployments placed on this server.
class _RunsHere extends ConsumerWidget {
  const _RunsHere({required this.server});

  final ResourceItem server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stacks = (ref.watch(resourcesProvider(ResourceKind.stack)).value ?? const [])
        .where((s) => s.serverId == server.id)
        .toList();
    final deployments = (ref.watch(resourcesProvider(ResourceKind.deployment)).value ?? const [])
        .where((d) => d.serverId == server.id)
        .toList();
    if (stacks.isEmpty && deployments.isEmpty) return const SizedBox.shrink();
    final conditions = ref.watch(conditionsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader('Stacks and deployments (${stacks.length + deployments.length})'),
        for (final r in [...stacks, ...deployments])
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
            child: ResourceTile(
              name: r.name,
              state: r.state,
              stateText: conditions.of(r).label,
              tone: conditions.of(r).tone,
              leading: RowGlyph.container(lookOf(r.state, lost: conditions.of(r).isOutage)),
              subtitle: [r.kind.singular, ?conditions.of(r).reason].join(' · '),
              onTap: () => context.push(Routes.detail(r.kind, r.id)),
            ),
          ),
      ],
    );
  }
}

class _Containers extends ConsumerWidget {
  const _Containers({required this.serverId});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(queryProvider(Query('ListContainers', {'server': serverId})));
    final containers = jList(value.value).map(ContainerItem.new).toList()..sort((a, b) => a.name.compareTo(b.name));
    if (containers.isEmpty) return const SizedBox.shrink();
    final running = containers.where((c) => c.state == 'running').length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader('Containers ($running of ${containers.length} running)'),
        for (final c in containers)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
            child: ResourceTile(
              name: c.name,
              state: c.health == 'unhealthy' ? 'unhealthy' : c.state,
              subtitle: c.status ?? c.image,
              onTap: () => context.push(Routes.container(serverId, c.name)),
            ),
          ),
      ],
    );
  }
}
