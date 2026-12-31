import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/sockets.dart';
import '../../core/models/resources.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/conditions.dart';
import '../../state/data.dart';
import '../../state/session.dart';
import '../../systems/state/komodo_health.dart' show manyConnectionsProvider;
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/looks.dart';
import '../../ui/drawings/servers.dart';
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
        leading: ref.watch(manyConnectionsProvider) ? BackButton(onPressed: () => openConnections(context)) : null,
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
                _Servers(servers: list),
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

  static const _cellOrder = [Tone.success, Tone.busy, Tone.idle, Tone.warning, Tone.danger];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = J.of(ref.watch(queryProvider(_serversSummary)).value);
    final stacks = J.of(ref.watch(queryProvider(_stacksSummary)).value);
    final deployments = J.of(ref.watch(queryProvider(_deploymentsSummary)).value);
    final alerts = J.of(ref.watch(queryProvider(_openAlerts)).value).objs('alerts');
    final conditions = ref.watch(conditionsProvider);

    /// What isn't running, counted from the same conditions the lists show.
    (int, String) offOf(ResourceKind kind) {
      final list = ref.watch(resourcesProvider(kind)).value ?? const <ResourceItem>[];
      final all = [
        for (final r in list)
          if (!r.template) conditions.of(r),
      ];
      final quiet = <String, int>{};
      for (final c in all) {
        if (c.tone != Tone.idle && c.tone != Tone.warning) continue;
        quiet.update(c.label.toLowerCase(), (n) => n + 1, ifAbsent: () => 1);
      }
      return (all.where((c) => c.isOutage).length, [for (final e in quiet.entries) '${e.value} ${e.key}'].join(', '));
    }

    final (stackOutages, stacksOff) = offOf(ResourceKind.stack);
    final (deploymentOutages, deploymentsOff) = offOf(ResourceKind.deployment);

    // Those that run come first, so what is wrong gathers at the end.
    List<Tone> cells(ResourceKind kind) => [
      for (final r in ref.watch(resourcesProvider(kind)).value ?? const <ResourceItem>[])
        if (!r.template) conditions.of(r).tone,
    ]..sort((a, b) => _cellOrder.indexOf(a).compareTo(_cellOrder.indexOf(b)));

    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
      child: Column(
        children: [
          _pair(
            children: [
              Expanded(
                child: _Stat(
                  label: 'Servers healthy',
                  value: servers.integer('healthy'),
                  total: servers.integer('total'),
                  problem: servers.integer('unhealthy'),
                  problemLabel: 'unreachable',
                  cells: cells(ResourceKind.server),
                  onTap: () => StatefulNavigationShell.maybeOf(context)?.goBranch(1),
                ),
              ),
              const SizedBox(width: Space.x2),
              Expanded(
                child: _Stat(
                  label: 'Stacks running',
                  value: stacks.integer('running'),
                  total: stacks.integer('total'),
                  problem: stackOutages,
                  problemLabel: 'unhealthy',
                  note: stacksOff,
                  cells: cells(ResourceKind.stack),
                  onTap: () => StatefulNavigationShell.maybeOf(context)?.goBranch(2),
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.x2),
          _pair(
            children: [
              Expanded(
                child: _Stat(
                  label: 'Deployments running',
                  value: deployments.integer('running'),
                  total: deployments.integer('total'),
                  problem: deploymentOutages,
                  problemLabel: 'unhealthy',
                  note: deploymentsOff,
                  cells: cells(ResourceKind.deployment),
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

/// Two cards side by side, as tall as the taller one.
Widget _pair({required List<Widget> children}) => IntrinsicHeight(
  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
);

/// One small container for each resource, in the colour of its state: solid
/// while it is there, hollow when it is down.
class _Cells extends StatelessWidget {
  const _Cells(this.tones);

  final List<Tone> tones;

  /// More than this many no longer read as single things.
  static const _most = 64;

  @override
  Widget build(BuildContext context) {
    if (tones.isEmpty || tones.length > _most) return const SizedBox.shrink();
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: Space.x2),
        child: CustomPaint(
          size: Size(double.infinity, _CellsPainter.height(tones.length)),
          painter: _CellsPainter([
            for (final t in tones)
              (t == Tone.success ? context.palette.textMuted : toneColor(context, t), t == Tone.success),
          ], context.palette.surfaceSunken),
        ),
      ),
    );
  }
}

class _CellsPainter extends CustomPainter {
  const _CellsPainter(this.cells, this.fill);

  final List<(Color, bool)> cells;
  final Color fill;

  static const _gap = 3.0, _tall = 9.0;
  static int _columns(int n) => n <= 24 ? 8 : (n <= 48 ? 12 : 16);
  static double height(int n) => (n / _columns(n)).ceil() * (_tall + _gap) - _gap;

  @override
  void paint(Canvas canvas, Size size) {
    final columns = _columns(cells.length);
    final w = (size.width + _gap) / columns - _gap;
    for (final (i, (color, solid)) in cells.indexed) {
      final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(i % columns * (w + _gap), i ~/ columns * (_tall + _gap), w, _tall).deflate(0.5),
        const Radius.circular(1.5),
      );
      if (solid) canvas.drawRRect(r, Paint()..color = fill);
      canvas.drawRRect(
        r,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_CellsPainter old) => old.fill != fill || !listEquals(old.cells, cells);
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    this.total,
    this.problem = 0,
    this.problemLabel = '',
    this.note = '',
    this.cells = const [],
    this.onTap,
  });

  final String label;
  final int value;
  final int? total;
  final int problem;
  final String problemLabel;

  /// What is off without being a problem, like `1 down`.
  final String note;

  /// The state of each one that is counted.
  final List<Tone> cells;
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
          _Cells(cells),
          SizedBox(height: cells.isEmpty ? Space.x1 : Space.x2),
          Text.rich(
            TextSpan(
              children: [
                if (problem > 0)
                  TextSpan(
                    text: '$problem $problemLabel',
                    style: TextStyle(color: p.tones.danger),
                  ),
                if (problem > 0 && note.isNotEmpty) const TextSpan(text: ' · '),
                TextSpan(text: problem == 0 && note.isEmpty ? 'Nothing wrong' : note),
              ],
            ),
            style: context.text.labelSmall!.copyWith(color: p.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// Servers, stacks, deployments and builds with an outage, in one list. What
/// was stopped or taken down on purpose isn't here.
class _Attention extends ConsumerWidget {
  const _Attention();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conditions = ref.watch(conditionsProvider);
    final items = <ResourceItem>[];
    // What a server takes down with it counts in the server's own row.
    final affected = <String, int>{};
    for (final kind in [ResourceKind.server, ResourceKind.stack, ResourceKind.deployment, ResourceKind.build]) {
      for (final r in ref.watch(resourcesProvider(kind)).value ?? const <ResourceItem>[]) {
        final condition = conditions.of(r);
        if (r.template || !condition.isOutage) continue;
        final server = condition.serverId;
        if (server == null) {
          items.add(r);
        } else {
          affected.update(server, (n) => n + 1, ifAbsent: () => 1);
        }
      }
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Needs attention'),
        for (final r in items.take(8))
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
            child: _AttentionRow(item: r, condition: conditions.of(r), affected: affected[r.id] ?? 0),
          ),
      ],
    );
  }
}

class _AttentionRow extends StatelessWidget {
  const _AttentionRow({required this.item, required this.condition, this.affected = 0});

  final ResourceItem item;
  final Condition condition;

  /// How many stacks and deployments can't be reached because of this server.
  final int affected;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final where = item.serverName == null ? '' : ' on ${item.serverName}';
    final why = affected > 0
        ? '$affected ${affected == 1 ? 'stack or deployment' : 'stacks and deployments'} on it'
        : condition.reason;
    return Panel(
      onTap: () => context.push(Routes.detail(item.kind, item.id)),
      padding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x3),
      child: Row(
        children: [
          if (item.kind == ResourceKind.server)
            RowGlyph.server(linkOf(item))
          else if (item.kind == ResourceKind.stack || item.kind == ResourceKind.deployment)
            RowGlyph.container(lookOf(item.state, lost: condition.isOutage))
          else
            SizedBox(
              width: RowGlyph.width,
              child: Center(child: StatusDot(condition.tone)),
            ),
          const SizedBox(width: Space.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  ['${item.kind.singular} · ${condition.label}$where', ?why].join(' · '),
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

/// Every server in a rack, then each with its bars and figures. A tap on a
/// sled pulls it out and brings its card to the top.
class _Servers extends StatefulWidget {
  const _Servers({required this.servers});

  final List<ResourceItem> servers;

  @override
  State<_Servers> createState() => _ServersState();
}

class _ServersState extends State<_Servers> {
  String? _pickedId;

  /// The picked server, or before anyone picks, the first that needs a look.
  int get _picked {
    final list = widget.servers;
    final i = list.indexWhere((s) => s.id == _pickedId);
    if (i >= 0) return i;
    final lost = list.indexWhere((s) => linkOf(s) == Link.lost);
    return lost < 0 ? 0 : lost;
  }

  void _pick(int i) {
    HapticFeedback.selectionClick();
    setState(() => _pickedId = widget.servers[i.clamp(0, widget.servers.length - 1)].id);
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.servers, picked = _picked;
    const cap = RackDrawing.cap;
    final racks = (list.length / cap).ceil(), rack = picked ~/ cap;
    final shown = list.skip(rack * cap).take(cap).toList();
    final s = list[picked];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x3),
          child: Semantics(
            container: true,
            value: '${s.name}, ${figuresOf(s).words}',
            increasedValue: picked + 1 < list.length ? list[picked + 1].name : null,
            decreasedValue: picked > 0 ? list[picked - 1].name : null,
            onIncrease: picked + 1 < list.length ? () => _pick(picked + 1) : null,
            onDecrease: picked > 0 ? () => _pick(picked - 1) : null,
            child: DrawingView(
              RackDrawing([for (final s in shown) figuresOf(s)]),
              // Another rack holds other servers, so it starts afresh.
              key: ValueKey(rack),
              maxWidth: 340,
              picked: picked - rack * cap,
              onPick: (i) => _pick(rack * cap + i),
            ),
          ),
        ),
        if (racks > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Previous rack',
                icon: const Icon(Ic.chevronLeft, size: 20),
                onPressed: rack > 0 ? () => _pick((rack - 1) * cap) : null,
              ),
              Text('Rack ${rack + 1} of $racks', style: context.text.labelMedium),
              IconButton(
                tooltip: 'Next rack',
                icon: const Icon(Ic.chevronRight, size: 20),
                onPressed: rack + 1 < racks ? () => _pick((rack + 1) * cap) : null,
              ),
            ],
          ),
        for (final (i, s) in [s, ...list.where((o) => o.id != s.id)].indexed)
          Padding(
            key: ValueKey(s.id),
            padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
            child: _ServerGauge(server: s)
                .animate(delay: Motion.stagger * i)
                .fadeIn(duration: Motion.base, curve: Motion.ease)
                .moveY(begin: 6, end: 0, duration: Motion.base, curve: Motion.ease),
          ),
      ],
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
                  UpdateRow(update: u, among: updates),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
