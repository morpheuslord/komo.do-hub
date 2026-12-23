import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/resources.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/data.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';

Query _alertsQuery(bool resolved) => Query('ListAlerts', {
  'query': {'resolved': resolved},
  'page': 0,
});

/// Open alerts, or the ones already resolved, newest first.
class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> {
  bool _resolved = false;

  @override
  Widget build(BuildContext context) {
    final q = _alertsQuery(_resolved);
    final value = ref.watch(queryProvider(q));
    Future<void> refresh() => ref.read(queryProvider(q).notifier).refresh();

    return Scaffold(
      appBar: AppBar(title: const Text('Alerts')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x2),
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('Open')),
                ButtonSegment(value: true, label: Text('Resolved')),
              ],
              selected: {_resolved},
              onSelectionChanged: (s) => setState(() => _resolved = s.first),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: refresh,
              child: AsyncBody(
                value: value,
                onRetry: refresh,
                builder: (context, raw, notice) {
                  final res = J.of(raw);
                  final alerts = res.objs('alerts').map(AlertItem.new).toList()..sort((a, b) => b.ts.compareTo(a.ts));
                  final more = res.intOrNull('next_page') != null;
                  return CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      if (notice != null) SliverToBoxAdapter(child: notice),
                      if (alerts.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: _resolved
                              ? const EmptyState(
                                  icon: Ic.bell,
                                  title: 'No resolved alerts',
                                  message: 'Alerts that clear on their own or get resolved show up here',
                                )
                              : const EmptyState(
                                  icon: Ic.bellOff,
                                  title: 'No open alerts',
                                  message: 'Everything Komodo watches is within its limits',
                                ),
                        )
                      else ...[
                        SliverPadding(
                          padding: listPadding.copyWith(bottom: more ? Space.x2 : listPadding.bottom),
                          sliver: SliverList.separated(
                            itemCount: alerts.length,
                            separatorBuilder: (_, _) => const SizedBox(height: Space.x2),
                            itemBuilder: (context, i) => AlertRow(alert: alerts[i]),
                          ),
                        ),
                        if (more)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x10),
                              child: Text(
                                'Showing the newest ${alerts.length} alerts',
                                textAlign: TextAlign.center,
                                style: context.text.bodySmall!.copyWith(color: context.palette.textMuted),
                              ),
                            ),
                          ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Tone _levelTone(String level) => switch (level.toUpperCase()) {
  'CRITICAL' => Tone.danger,
  'WARNING' => Tone.warning,
  'OK' => Tone.success,
  _ => Tone.idle,
};

String _levelWords(String level) => switch (level.toUpperCase()) {
  'CRITICAL' => 'Critical',
  'WARNING' => 'Warning',
  'OK' => 'Ok',
  _ => Fmt.state(level),
};

/// A readable title for an alert type.
String alertTitle(String type, J data) => switch (type) {
  'ServerUnreachable' => 'Server unreachable',
  'ServerCpu' => 'High CPU',
  'ServerMem' => 'High memory',
  'ServerDisk' => 'Disk almost full',
  'ServerVersionMismatch' => 'Periphery version differs from Core',
  'ContainerStateChange' => 'Container state changed',
  'StackStateChange' => 'Stack state changed',
  'DeploymentImageUpdateAvailable' || 'StackImageUpdateAvailable' => 'Image update available',
  'DeploymentAutoUpdated' => 'Deployment updated to a new image',
  'StackAutoUpdated' => 'Stack updated to new images',
  'BuildFailed' => 'Build failed',
  'RepoBuildFailed' => 'Repo build failed',
  'ProcedureFailed' => 'Procedure failed',
  'ActionFailed' => 'Action failed',
  'ScheduleRun' => 'Scheduled run',
  'AwsBuilderTerminationFailed' => 'Builder instance not terminated',
  'ResourceSyncPendingUpdates' => 'Sync has pending changes',
  'Custom' => data.strOrNull('message') ?? 'Custom alert',
  'Test' => 'Test alert',
  'None' || '' => 'Alert',
  _ => humanizeOperation(type),
};

/// The figures that explain an alert, from its data.
String _alertDetail(String type, J d) {
  String gbOf() => d.has('total_gb') ? '${Fmt.gb(d.number('used_gb'))} of ${Fmt.gb(d.number('total_gb'))}' : '';
  final change = d.has('from') || d.has('to') ? '${Fmt.state(d.str('from'))} → ${Fmt.state(d.str('to'))}' : '';
  final parts = switch (type) {
    'ServerCpu' => [if (d.has('percentage')) '${Fmt.percent(d.number('percentage'))} CPU'],
    'ServerMem' => [gbOf()],
    'ServerDisk' => [d.str('path'), gbOf()],
    'ServerUnreachable' => [d['err'] is Map ? d.obj('err').str('error') : d.str('err')],
    'ContainerStateChange' || 'StackStateChange' => [change],
    'DeploymentImageUpdateAvailable' || 'DeploymentAutoUpdated' => [d.str('image')],
    'StackImageUpdateAvailable' => [d.str('service'), d.str('image')],
    'StackAutoUpdated' => [d.strs('images').join(', ')],
    'BuildFailed' => [
      if (d.obj('version').has('major'))
        'v${d.obj('version').integer('major')}.${d.obj('version').integer('minor')}.${d.obj('version').integer('patch')}',
    ],
    'AwsBuilderTerminationFailed' => [d.str('instance_id'), d.str('message')],
    'ScheduleRun' => [ResourceKind.ofType(d.str('resource_type'))?.singular ?? d.str('resource_type')],
    'Custom' => [d.str('details')],
    _ => const <String>[],
  };
  return parts.where((s) => s.trim().isNotEmpty).join(' · ');
}

/// One alert: its level, what it is about, the figures and when it fired.
class AlertRow extends ConsumerWidget {
  const AlertRow({super.key, required this.alert});

  final AlertItem alert;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final a = alert;
    final d = a.data;
    final names = ref.watch(resourceNamesProvider);
    final kind = ResourceKind.ofType(a.targetType);
    final target = names[a.targetId] ?? d.strOrNull('name') ?? (kind?.singular ?? a.targetType);
    final server = d.strOrNull('server_name');
    final where = server != null && server != target ? '$target on $server' : target;
    final detail = _alertDetail(a.type, d);
    final resolvedTs = a.json.intOrNull('resolved_ts');
    final tappable = kind != null && a.targetId.isNotEmpty;

    return Semantics(
      label: '${_levelWords(a.level)} alert',
      child: Panel(
        onTap: tappable ? () => context.push(Routes.detail(kind, a.targetId)) : null,
        padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x3, Space.x3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 6), child: StatusDot(_levelTone(a.level))),
            const SizedBox(width: Space.x3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    alertTitle(a.type, d),
                    style: context.text.titleSmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(where, style: context.text.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (detail.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      style: monoStyle(context, size: 11.5, color: p.textMuted),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  if (a.resolved) ...[
                    const SizedBox(height: 2),
                    Text(
                      resolvedTs != null && resolvedTs > 0 ? 'Resolved ${Fmt.ago(resolvedTs)}' : 'Resolved',
                      style: context.text.labelSmall!.copyWith(color: p.tones.success),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: Space.x2),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(Fmt.ago(a.ts), style: monoStyle(context, size: 11, color: p.textMuted)),
                if (tappable) ...[
                  const SizedBox(height: Space.x1),
                  Icon(Ic.chevronRight, size: 18, color: p.textMuted),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
