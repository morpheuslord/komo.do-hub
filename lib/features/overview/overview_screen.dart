import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/sockets.dart';
import '../../core/models/resources.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/data.dart';
import '../../state/session.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../updates/update_row.dart';

const _serversSummary = Query('GetServersSummary');
const _stacksSummary = Query('GetStacksSummary');
const _deploymentsSummary = Query('GetDeploymentsSummary');
const _recentUpdates = Query('ListUpdates', {'page': 0});
const _openAlerts = Query('ListAlerts', {
  'query': {'resolved': false},
  'page': 0,
});

/// What needs attention across the whole Komodo, then how every server is
/// doing, then what ran recently.
class OverviewScreen extends ConsumerWidget {
  const OverviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(activeProfileProvider);
    final servers = ref.watch(resourcesProvider(ResourceKind.server));

    Future<void> refresh() async {
      await Future.wait([
        for (final q in [_serversSummary, _stacksSummary, _deploymentsSummary, _recentUpdates, _openAlerts])
          ref.read(queryProvider(q).notifier).refresh(),
        ref.read(queryProvider(Query(ResourceKind.server.listRequest)).notifier).refresh(),
        ref.read(queryProvider(Query(ResourceKind.stack.listRequest)).notifier).refresh(),
        ref.read(queryProvider(Query(ResourceKind.deployment.listRequest)).notifier).refresh(),
      ]);
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(profile?.name ?? 'Komodo'),
            if (profile != null)
              Text(
                profile.displayAddress,
                style: monoStyle(context, size: 11, color: context.palette.textMuted),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [
          const _LiveIndicator(),
          IconButton(
            tooltip: 'Search',
            icon: const Icon(Ic.search, size: 20),
            onPressed: () => context.push(Routes.search),
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Ic.settings, size: 20),
            onPressed: () => context.push(Routes.settings),
          ),
          const SizedBox(width: Space.x1),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: AsyncBody(
          value: servers,
          onRetry: refresh,
          builder: (context, list, notice) => ListView(
            padding: const EdgeInsets.only(bottom: Space.x10),
            children: [
              ?notice,
              const _Summary(),
              const _Attention(),
              SectionHeader(
                'Servers',
                trailing: TextButton(
                  onPressed: () => StatefulNavigationShell.maybeOf(context)?.goBranch(1),
                  child: const Text('All servers'),
                ),
              ),
              if (list.isEmpty)
                const EmptyState(
                  icon: Ic.server,
                  title: 'No servers yet',
                  message: 'Add a server in Komodo and it shows up here',
                )
              else
                for (final (i, s) in list.indexed)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
                    child: _ServerGauge(server: s)
                        .animate(delay: Motion.stagger * i)
                        .fadeIn(duration: Motion.base, curve: Motion.ease)
                        .moveY(begin: 6, end: 0, duration: Motion.base, curve: Motion.ease),
                  ),
              const _RecentUpdates(),
            ],
          ),
        ),
      ),
    );
  }
}

/// A dot in the app bar telling whether live updates are flowing.
class _LiveIndicator extends ConsumerWidget {
  const _LiveIndicator();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(socketStatusProvider).value;
    final (tone, text) = switch (status) {
      SocketStatus.live => (Tone.success, 'Live updates on'),
      SocketStatus.connecting => (Tone.busy, 'Connecting for live updates'),
      SocketStatus.refused => (Tone.danger, 'Live updates refused'),
      _ => (Tone.idle, 'Refreshing on a timer'),
    };
    return Tooltip(
      message: text,
      child: Semantics(
        label: text,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.x3),
          child: StatusDot(tone, size: 7),
        ),
      ),
    );
  }
}

class _Summary extends ConsumerWidget {
  const _Summary();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = J.of(ref.watch(queryProvider(_serversSummary)).value);
    final stacks = J.of(ref.watch(queryProvider(_stacksSummary)).value);
    final deployments = J.of(ref.watch(queryProvider(_deploymentsSummary)).value);
    final alerts = J.of(ref.watch(queryProvider(_openAlerts)).value).objs('alerts');

    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _Stat(
                  label: 'Servers healthy',
                  value: servers.integer('healthy'),
                  total: servers.integer('total'),
                  problem: servers.integer('unhealthy'),
                  problemLabel: 'unreachable',
                  onTap: () => StatefulNavigationShell.maybeOf(context)?.goBranch(1),
                ),
              ),
              const SizedBox(width: Space.x2),
              Expanded(
                child: _Stat(
                  label: 'Stacks running',
                  value: stacks.integer('running'),
                  total: stacks.integer('total'),
                  problem: stacks.integer('unhealthy') + stacks.integer('down'),
                  problemLabel: 'unhealthy or down',
                  onTap: () => StatefulNavigationShell.maybeOf(context)?.goBranch(2),
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.x2),
          Row(
            children: [
              Expanded(
                child: _Stat(
                  label: 'Deployments running',
                  value: deployments.integer('running'),
                  total: deployments.integer('total'),
                  problem: deployments.integer('unhealthy'),
                  problemLabel: 'unhealthy',
                  onTap: () => context.push(Routes.deployments),
                ),
              ),
              const SizedBox(width: Space.x2),
              Expanded(
                child: _Stat(
                  label: 'Open alerts',
                  value: alerts.length,
                  problem: alerts.where((a) => a.str('level') == 'CRITICAL').length,
                  problemLabel: 'critical',
                  onTap: () => context.push(Routes.alerts),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    this.total,
    this.problem = 0,
    this.problemLabel = '',
    this.onTap,
  });

  final String label;
  final int value;
  final int? total;
  final int problem;
  final String problemLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Panel(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: context.text.labelMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: Space.x2),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '$value', style: monoStyle(context, size: 24).copyWith(height: 1.1)),
                if (total != null)
                  TextSpan(
                    text: ' / $total',
                    style: monoStyle(context, size: 14, color: p.textMuted),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Space.x1),
          Text(
            problem > 0 ? '$problem $problemLabel' : 'Nothing wrong',
            style: context.text.labelSmall!.copyWith(color: problem > 0 ? p.tones.danger : p.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// Servers, stacks and deployments in a bad state, in one list.
class _Attention extends ConsumerWidget {
  const _Attention();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = <ResourceItem>[];
    for (final kind in [ResourceKind.server, ResourceKind.stack, ResourceKind.deployment, ResourceKind.build]) {
      final list = ref.watch(resourcesProvider(kind)).value ?? const [];
      items.addAll(list.where((r) => !r.template && toneOf(r.state) == Tone.danger));
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Needs attention'),
        for (final r in items.take(8))
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
            child: _AttentionRow(item: r),
          ),
      ],
    );
  }
}

class _AttentionRow extends StatelessWidget {
  const _AttentionRow({required this.item});

  final ResourceItem item;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Panel(
      onTap: () => context.push(Routes.detail(item.kind, item.id)),
      padding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x3),
      child: Row(
        children: [
          StatusDot(toneOf(item.state)),
          const SizedBox(width: Space.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  '${item.kind.singular} · ${Fmt.state(item.state)}${item.serverName == null ? '' : ' on ${item.serverName}'}',
                  style: context.text.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Icon(Ic.chevronRight, size: 18, color: p.textMuted),
        ],
      ),
    );
  }
}

/// One server with its CPU, memory and disk use.
class _ServerGauge extends StatelessWidget {
  const _ServerGauge({required this.server});

  final ResourceItem server;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final stats = server.info.has('stats') ? SystemStatsView(server.info.obj('stats')) : null;
    return Panel(
      onTap: () => context.push(Routes.server(server.id)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(server.name, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              StatusLabel(server.state, dense: true),
            ],
          ),
          if (stats != null && server.state == 'Ok') ...[
            const SizedBox(height: Space.x3),
            MetricBar(label: 'CPU', percent: stats.cpu, icon: Ic.cpu, metric: Metric.cpu),
            const SizedBox(height: Space.x2),
            MetricBar(
              label: 'Memory',
              percent: stats.memPercent,
              icon: Ic.memoryStick,
              metric: Metric.memory,
              detail: '${Fmt.gb(stats.memUsedGb)} of ${Fmt.gb(stats.memTotalGb)}',
            ),
            const SizedBox(height: Space.x2),
            MetricBar(
              label: 'Disk',
              percent: stats.diskPercent,
              icon: Ic.hardDrive,
              metric: Metric.disk,
              detail: '${Fmt.gb(stats.diskUsedGb)} of ${Fmt.gb(stats.diskTotalGb)}',
            ),
          ] else ...[
            const SizedBox(height: Space.x1),
            Text(
              server.state == 'Disabled' ? 'Disabled in Komodo' : 'No figures while the server is unreachable',
              style: context.text.bodySmall!.copyWith(color: p.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

class _RecentUpdates extends ConsumerWidget {
  const _RecentUpdates();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updates = J
        .of(ref.watch(queryProvider(_recentUpdates)).value)
        .objs('updates')
        .map(UpdateItem.new)
        .take(8)
        .toList();
    if (updates.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          'Recent activity',
          trailing: TextButton(onPressed: () => context.push(Routes.updates), child: const Text('All updates')),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: Panel(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (i, u) in updates.indexed) ...[
                  if (i > 0) const Divider(indent: Space.x4),
                  UpdateRow(update: u),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
