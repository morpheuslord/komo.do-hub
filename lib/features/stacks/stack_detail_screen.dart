import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/sockets.dart';
import '../../core/models/resources.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/actions.dart';
import '../../state/conditions.dart';
import '../../state/data.dart';
import '../../ui/drawings/containers.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/looks.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/resource_tile.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../containers/container_detail_screen.dart';
import '../logs/log_screen.dart';
import '../updates/update_row.dart';
import 'stacks_screen.dart';

// ---------------------------------------------------------------------------
// Pieces shared by the stack, deployment and container screens.
// ---------------------------------------------------------------------------

/// The secondary steps of a detail screen, in the app bar's overflow menu:
/// executions first, then [more] steps like editing or deleting.
class StepsMenu extends StatelessWidget {
  const StepsMenu({super.key, required this.items, this.more = const []});

  final List<(String, IconData, Execution)> items;
  final List<SheetStep> more;

  @override
  Widget build(BuildContext context) {
    final danger = context.palette.tones.danger;
    PopupMenuItem<int> entry(int i, String label, IconData icon, bool destructive) => PopupMenuItem(
      value: i,
      child: Row(
        children: [
          Icon(icon, size: 16, color: destructive ? danger : null),
          const SizedBox(width: Space.x3),
          Text(label, style: destructive ? TextStyle(color: danger) : null),
        ],
      ),
    );
    return PopupMenuButton<int>(
      tooltip: 'More steps',
      icon: const Icon(Ic.ellipsisVertical, size: 20),
      onSelected: (i) => i < items.length ? runExecution(context, items[i].$3) : more[i - items.length].onTap(),
      itemBuilder: (context) => [
        for (final (i, (label, icon, e)) in items.indexed) entry(i, label, icon, e.destructive),
        if (items.isNotEmpty && more.isNotEmpty) const PopupMenuDivider(),
        for (final (i, s) in more.indexed) entry(items.length + i, s.label, s.icon, s.destructive),
      ],
    );
  }
}

/// Deletes [item] from Komodo with `Delete{Type} {id}` after the person types
/// its name, then leaves its screen.
Future<void> deleteResource(BuildContext context, ResourceItem item, {required String message}) async {
  final n = item.name;
  final res = await runWrite<dynamic>(
    context,
    label: 'Delete $n',
    confirm: message,
    destructive: true,
    typeToConfirm: n,
    run: (c) async => (await c.write(item.kind.deleteRequest, {'id': item.id})) ?? true,
    done: 'Deleted $n',
  );
  if (res != null && context.mounted) await Navigator.of(context).maybePop();
}

/// One choice of a [showStepsSheet].
class SheetStep {
  const SheetStep(this.label, this.icon, this.onTap, {this.destructive = false});

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool destructive;

  /// A step that runs [e] from [context], the screen under the sheet.
  factory SheetStep.run(BuildContext context, String label, IconData icon, Execution e) =>
      SheetStep(label, icon, () => runExecution(context, e), destructive: e.destructive);
}

/// A bottom sheet of steps for one row of a list, like a service or a
/// container. The sheet closes before the step runs, so its confirmation
/// shows on the screen underneath.
Future<void> showStepsSheet(
  BuildContext context, {
  required String title,
  String? subtitle,
  required List<SheetStep> steps,
}) async {
  final chosen = await showModalBottomSheet<SheetStep>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheet) {
      final p = sheet.palette;
      return SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: Space.x4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.x5, 0, Space.x5, Space.x2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: sheet.text.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
                  if (subtitle != null && subtitle.isNotEmpty) ...[
                    const SizedBox(height: Space.x1),
                    Text(subtitle, style: monoStyle(sheet, size: 12, color: p.textMuted)),
                  ],
                ],
              ),
            ),
            for (final s in steps)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: Space.x5),
                leading: Icon(s.icon, size: 18, color: s.destructive ? p.tones.danger : null),
                title: Text(s.label, style: s.destructive ? TextStyle(color: p.tones.danger) : null),
                onTap: () => Navigator.of(sheet).pop(s),
              ),
          ],
        ),
      );
    },
  );
  if (chosen != null && context.mounted) chosen.onTap();
}

/// The last few Updates of one resource.
class RecentUpdates extends ConsumerWidget {
  const RecentUpdates({super.key, required this.targetType, required this.id, this.limit = 5});

  /// The `type` of the ResourceTarget, like `Stack`.
  final String targetType;
  final String id;
  final int limit;

  static Query query(String targetType, String id) => Query('ListUpdates', {
    'query': {'target.type': targetType, 'target.id': id},
    'page': 0,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(queryProvider(query(targetType, id)));
    final raw = value.value;
    final list = (raw is List ? jList(raw) : J.of(raw).objs('updates')).map(UpdateItem.new).take(limit).toList();
    final Widget body;
    if (!value.hasValue && value.isLoading) {
      body = const Padding(
        padding: EdgeInsets.all(Space.x5),
        child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 1.5))),
      );
    } else if (!value.hasValue && value.hasError) {
      body = Padding(
        padding: const EdgeInsets.all(Space.x4),
        child: Text('Updates aren’t available: ${describeError(value.error!).$1}', style: context.text.bodySmall),
      );
    } else if (list.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.all(Space.x4),
        child: Text('Nothing has run on this yet', style: context.text.bodySmall),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, u) in list.indexed) ...[
            if (i > 0) const Divider(indent: Space.x4),
            UpdateRow(update: u, among: list),
          ],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Recent updates'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: Panel(padding: EdgeInsets.zero, child: body),
        ),
      ],
    );
  }
}

/// Why a stack or deployment isn't running, under its state.
class ConditionReason extends StatelessWidget {
  const ConditionReason(this.condition, {super.key});

  final Condition condition;

  @override
  Widget build(BuildContext context) {
    final detail = condition.detail;
    if (detail == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Space.x1),
      child: Text(detail, style: context.text.bodyMedium!.copyWith(color: context.palette.textSecondary)),
    );
  }
}

// ---------------------------------------------------------------------------
// The stack screen.
// ---------------------------------------------------------------------------

/// One compose stack: where it runs, whether what's deployed is current, its
/// services and the steps that act on all or one of them.
class StackDetailScreen extends ConsumerWidget {
  const StackDetailScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(resourcesProvider(ResourceKind.stack));
    final stack = list.value?.where((s) => s.id == id).firstOrNull;
    final names = placeNames(ref, [?stack]);
    final servicesQuery = Query('ListStackServices', {'stack': id});

    Future<void> refresh() async {
      await Future.wait([
        ref.read(queryProvider(Query(ResourceKind.stack.listRequest)).notifier).refresh(),
        ref.read(queryProvider(servicesQuery).notifier).refresh(),
        ref.read(queryProvider(RecentUpdates.query('Stack', id)).notifier).refresh(),
      ]);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(stack?.name ?? 'Stack'),
        actions: [if (stack != null) _StackMenu(stack: stack)],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: AsyncBody(
          value: list,
          onRetry: refresh,
          builder: (context, _, notice) {
            if (stack == null) {
              return CustomScrollView(
                slivers: [
                  if (notice != null) SliverToBoxAdapter(child: notice),
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(icon: Ic.layers, title: 'Stack not found', message: 'It may have been deleted'),
                  ),
                ],
              );
            }
            return ListView(
              padding: const EdgeInsets.only(bottom: Space.x10),
              children: [
                ?notice,
                _Header(stack: stack, condition: ref.watch(conditionsProvider).of(stack), place: placeOf(stack, names)),
                ..._notices(stack),
                _Drawing(stack: stack, lost: ref.watch(conditionsProvider).of(stack).isOutage),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.x4, Space.x4, Space.x4, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Steps(stack: stack),
                      const SizedBox(height: Space.x2),
                      ToolButtons(
                        items: [
                          ('Edit', Ic.squarePen, () => context.push(Routes.editStack(id))),
                          (
                            'Logs',
                            Ic.scrollText,
                            () => context.push(
                              Routes.logs,
                              extra: StackLog(stack: id, stackName: stack.name),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                _Details(stack: stack, place: placeOf(stack, names)),
                _Services(stack: stack),
                RecentUpdates(targetType: 'Stack', id: id),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _notices(ResourceItem stack) {
    final i = stack.info;
    final deployed = i.str('deployed_hash');
    final latest = i.str('latest_hash');
    final missing = i.strs('missing_files');
    return [
      if (deployed.isNotEmpty && latest.isNotEmpty && deployed != latest)
        InlineNotice('Changes not deployed: ${_short(deployed)} is running, ${_short(latest)} is the latest commit'),
      // A stack that is down has no project on its server, and that's fine.
      if (i.boolean('project_missing') && !const {'down', 'unknown'}.contains(stack.state.toLowerCase()))
        const InlineNotice('The compose project isn’t on the server. Deploy to create it', tone: NoticeTone.danger),
      if (missing.isNotEmpty)
        InlineNotice(
          'Missing ${missing.length == 1 ? 'file' : 'files'}: ${missing.join(', ')}',
          tone: NoticeTone.danger,
        ),
    ];
  }
}

/// The services of [stack] in the order its list and drawing number them.
List<StackServiceItem> _sorted(dynamic raw) =>
    jList(raw).map(StackServiceItem.new).toList()..sort((a, b) => a.service.compareTo(b.service));

/// A service's state, with its health check counted in.
String _serviceState(StackServiceItem s) => s.container == null ? s.state : containerState(s.container!);

/// The look of one service. While the whole stack deploys, so does each of
/// its services.
///
/// Without a container it is only wrong when the stack is down from an outage
/// ([lost]) or the rest of the stack is up.
Look _lookOfService(ResourceItem stack, StackServiceItem s, {required bool lost}) => toneOf(stack.state) == Tone.busy
    ? Look.busy
    : lookOf(_serviceState(s), lost: s.container == null && (lost || toneOf(stack.state) == Tone.danger));

/// The stack as a frame of containers, numbered like the services below.
class _Drawing extends ConsumerWidget {
  const _Drawing({required this.stack, required this.lost});

  final ResourceItem stack;

  /// Down from an outage, and not on purpose.
  final bool lost;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(queryProvider(Query('ListStackServices', {'stack': stack.id})));
    final List<Unit> units;
    if (value.hasValue) {
      units = [for (final s in _sorted(value.value)) Unit(s.service, _lookOfService(stack, s, lost: lost))];
    } else {
      // Until the services are in, the stack's own state stands for all of
      // them, unless it only says that some are not well.
      final whole = lookOf(stack.state, lost: lost);
      final names = [for (final s in stack.info.objs('services')) s.str('service')]..sort();
      units = [for (final n in names) Unit(n, whole == Look.unhealthy ? Look.unknown : whole)];
    }
    if (units.isEmpty && value.hasValue) return const SizedBox.shrink();
    final drawing = StackDrawing(stack.name, units);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
      child: Column(
        children: [
          DrawingView(drawing, maxHeight: 300),
          if (units.length > StackDrawing.cap)
            Text('The first ${StackDrawing.cap} of ${units.length} services', style: context.text.bodySmall),
        ],
      ),
    );
  }
}

/// A commit hash as git shows it short.
String _short(String hash) => hash.length > 7 ? hash.substring(0, 7) : hash;

class _Header extends StatelessWidget {
  const _Header({required this.stack, required this.condition, this.place});

  final ResourceItem stack;
  final Condition condition;
  final String? place;

  @override
  Widget build(BuildContext context) {
    final status = stack.status;
    final facts = [?place, if (status != null && status != stack.state) status];
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusLabel(stack.state, text: condition.label, tone: condition.tone),
          ConditionReason(condition),
          if (facts.isNotEmpty) ...[
            const SizedBox(height: Space.x2),
            Text(facts.join(' · '), style: context.text.bodySmall),
          ],
          if (stack.repo.isNotEmpty) ...[
            const SizedBox(height: Space.x1),
            Text(
              stack.branch.isEmpty ? stack.repo : '${stack.repo} · ${stack.branch}',
              style: monoStyle(context, size: 12, color: context.palette.textMuted),
            ),
          ],
          if (stack.tags.isNotEmpty) ...[
            const SizedBox(height: Space.x2),
            Wrap(spacing: Space.x1, runSpacing: Space.x1, children: [for (final t in stack.tags) Tag(t)]),
          ],
        ],
      ),
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps({required this.stack});

  final ResourceItem stack;

  @override
  Widget build(BuildContext context) {
    final p = {'stack': stack.id};
    final n = stack.name;
    return ExecutionBar(
      items: [
        ExecutionItem(
          Execution(
            type: 'DeployStack',
            params: p,
            label: 'Deploy $n',
            confirm:
                'Pulls the latest files and images, then redeploys every service of $n. '
                'Services restart and are briefly unavailable',
          ),
          Ic.rocket,
          primary: true,
        ),
        ExecutionItem(
          Execution(
            type: 'RestartStack',
            params: p,
            label: 'Restart $n',
            confirm: 'Every service of $n restarts and is briefly unavailable',
          ),
          Ic.rotateCw,
        ),
        ExecutionItem(
          Execution(
            type: 'StopStack',
            params: p,
            label: 'Stop $n',
            confirm: 'Every service of $n stops until you start or deploy it again',
            destructive: true,
          ),
          Ic.square,
        ),
      ],
    );
  }
}

class _StackMenu extends StatelessWidget {
  const _StackMenu({required this.stack});

  final ResourceItem stack;

  @override
  Widget build(BuildContext context) {
    final p = {'stack': stack.id};
    final n = stack.name;
    return StepsMenu(
      more: [
        SheetStep('Edit', Ic.squarePen, () => context.push(Routes.editStack(stack.id))),
        SheetStep(
          'Delete',
          Ic.trash2,
          () => deleteResource(
            context,
            stack,
            message:
                'Komodo takes $n down on its server (compose down) and deletes the stack. Volumes and files on '
                'the server stay. This can’t be undone',
          ),
          destructive: true,
        ),
      ],
      items: [
        if (stack.state == 'deploying')
          (
            'Cancel deploy',
            Ic.circleStop,
            Execution(
              type: 'CancelStackDeploy',
              params: p,
              label: 'Cancel deploy of $n',
              confirm: 'The running deploy of $n stops where it is. Some services may be left down',
              destructive: true,
            ),
          ),
        ('Start', Ic.play, Execution(type: 'StartStack', params: p, label: 'Start $n')),
        (
          'Pause',
          Ic.pause,
          Execution(
            type: 'PauseStack',
            params: p,
            label: 'Pause $n',
            confirm: 'Every service of $n pauses until you unpause it',
          ),
        ),
        ('Unpause', Ic.play, Execution(type: 'UnpauseStack', params: p, label: 'Unpause $n')),
        ('Pull images', Ic.cloudDownload, Execution(type: 'PullStack', params: p, label: 'Pull images of $n')),
        (
          'Deploy if changed',
          Ic.gitCompare,
          Execution(
            type: 'DeployStackIfChanged',
            params: p,
            label: 'Deploy $n if changed',
            confirm: 'Redeploys $n only when its files changed since the last deploy',
          ),
        ),
        (
          'Destroy',
          Ic.trash2,
          Execution(
            type: 'DestroyStack',
            params: p,
            label: 'Destroy $n',
            confirm:
                'Runs compose down for $n: its containers and networks are removed. '
                'Volumes and files on the server stay, and the stack stays in Komodo',
            destructive: true,
            typeToConfirm: n,
          ),
        ),
      ],
    );
  }
}

class _Details extends ConsumerWidget {
  const _Details({required this.stack, this.place});

  final ResourceItem stack;
  final String? place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final i = stack.info;
    final deployed = i.str('deployed_hash');
    final latest = i.str('latest_hash');
    final serverId = stack.serverId;
    final rows = <Widget>[
      if (serverId != null && serverId.isNotEmpty)
        LinkRow('Server', place ?? serverId, onTap: () => context.push(Routes.server(serverId)))
      else if (place != null)
        KeyValueRow('Swarm', place!),
      if (stack.repo.isNotEmpty) KeyValueRow('Repo', stack.repo, mono: true, copyable: true),
      if (stack.branch.isNotEmpty) KeyValueRow('Branch', stack.branch, mono: true),
      if (deployed.isNotEmpty)
        KeyValueRow(
          'Deployed',
          deployed,
          copyable: true,
          valueWidget: Text(
            [_short(deployed), i.str('deployed_message')].where((s) => s.isNotEmpty).join('  '),
            style: monoStyle(context, size: 12.5),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      if (latest.isNotEmpty && latest != deployed)
        KeyValueRow(
          'Latest',
          latest,
          copyable: true,
          valueWidget: Text(
            [_short(latest), i.str('latest_message')].where((s) => s.isNotEmpty).join('  '),
            style: monoStyle(context, size: 12.5),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Details'),
        FactsPanel(children: rows),
      ],
    );
  }
}

class _Services extends ConsumerWidget {
  const _Services({required this.stack});

  final ResourceItem stack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(queryProvider(Query('ListStackServices', {'stack': stack.id})));
    final services = _sorted(value.value);
    final server = ref
        .watch(resourcesProvider(ResourceKind.server))
        .value
        ?.where((s) => s.id == stack.serverId)
        .firstOrNull;
    final running = services.where((s) => s.state == 'running').length;
    final lost = ref.watch(conditionsProvider).of(stack).isOutage;

    final Widget body;
    if (!value.hasValue && value.isLoading) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: Space.x6),
        child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 1.5))),
      );
    } else if (!value.hasValue && value.hasError) {
      body = Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.x4),
        child: InlineNotice('Services aren’t available: ${describeError(value.error!).$1}', tone: NoticeTone.danger),
      );
    } else if (services.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.x4),
        child: Panel(child: Text('No services. Deploy the stack to create them', style: context.text.bodySmall)),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, s) in services.indexed)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
              child: _ServiceTile(stack: stack, service: s, number: i + 1, lost: lost, server: server),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(services.isEmpty ? 'Services' : 'Services ($running of ${services.length} running)'),
        if (value.hasValue && value.hasError)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.x2),
            child: InlineNotice('Couldn’t refresh services: ${describeError(value.error!).$1}'),
          ),
        body,
      ],
    );
  }
}

class _ServiceTile extends StatelessWidget {
  const _ServiceTile({
    required this.stack,
    required this.service,
    required this.number,
    required this.lost,
    this.server,
  });

  final ResourceItem stack;
  final StackServiceItem service;

  /// Its number in the drawing.
  final int number;

  /// Whether the stack is down from an outage.
  final bool lost;
  final ResourceItem? server;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = service.container;
    final state = _serviceState(service);
    final ports = c?.ports ?? const <PortMapping>[];
    final update = service.json.boolean('update_available');
    final image = service.image.isNotEmpty ? service.image : (c?.image ?? '');
    return Panel(
      onTap: () => _open(context),
      padding: const EdgeInsets.fromLTRB(Space.x3, Space.x3, Space.x2, Space.x3),
      child: Row(
        children: [
          RowGlyph.container(_lookOfService(stack, service, lost: lost)),
          const SizedBox(width: Space.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('$number', style: monoStyle(context, size: 12, color: p.textMuted)),
                    const SizedBox(width: Space.x2),
                    Expanded(
                      child: Text(
                        service.service,
                        style: context.text.titleSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: Space.x2),
                    // A service without a container is only wrong while the rest
                    // of its stack is up.
                    StatusLabel(
                      state,
                      tone: c == null && toneOf(stack.state) == Tone.danger ? Tone.danger : null,
                      dense: true,
                    ),
                  ],
                ),
                if (c?.status != null) ...[
                  const SizedBox(height: 2),
                  Text(c!.status!, style: context.text.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
                if (image.isNotEmpty) ...[
                  const SizedBox(height: Space.x1),
                  Text(
                    image,
                    style: monoStyle(context, size: 11.5, color: p.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (ports.isNotEmpty || update) ...[
                  const SizedBox(height: Space.x2),
                  Wrap(
                    spacing: Space.x1,
                    runSpacing: Space.x1,
                    children: [
                      if (update) const Tag('Update available', tone: Tone.busy),
                      for (final port in ports) Tag(port.label, mono: true),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: Space.x1),
          Icon(Ic.ellipsisVertical, size: 18, color: p.textMuted),
        ],
      ),
    );
  }

  void _open(BuildContext context) {
    final s = service.service;
    final params = {
      'stack': stack.id,
      'services': [s],
    };
    final c = service.container;
    final running = service.state == 'running';
    final serverId = stack.serverId;
    showStepsSheet(
      context,
      title: s,
      subtitle: service.image,
      steps: [
        SheetStep(
          'Logs',
          Ic.scrollText,
          () => context.push(
            Routes.logs,
            extra: StackLog(stack: stack.id, stackName: stack.name, services: [s]),
          ),
        ),
        if (running && containerTerminalsAllowed(server))
          SheetStep('Terminal', Ic.terminal, () => context.push(Routes.terminal, extra: StackTerminal(stack.id, s))),
        if (c != null && serverId != null && serverId.isNotEmpty)
          SheetStep('Open container', Ic.container, () => context.push(Routes.container(serverId, c.name))),
        SheetStep.run(
          context,
          'Deploy service',
          Ic.rocket,
          Execution(
            type: 'DeployStack',
            params: params,
            label: 'Deploy $s',
            confirm: 'Pulls the latest image and redeploys $s of ${stack.name}. It’s briefly unavailable',
          ),
        ),
        if (running)
          SheetStep.run(
            context,
            'Restart service',
            Ic.rotateCw,
            Execution(
              type: 'RestartStack',
              params: params,
              label: 'Restart $s',
              confirm: '$s of ${stack.name} restarts and is briefly unavailable',
            ),
          )
        else
          SheetStep.run(
            context,
            'Start service',
            Ic.play,
            Execution(type: 'StartStack', params: params, label: 'Start $s'),
          ),
        SheetStep.run(
          context,
          'Pull image',
          Ic.cloudDownload,
          Execution(type: 'PullStack', params: params, label: 'Pull image of $s'),
        ),
        if (running)
          SheetStep.run(
            context,
            'Stop service',
            Ic.square,
            Execution(
              type: 'StopStack',
              params: params,
              label: 'Stop $s',
              confirm: '$s of ${stack.name} stops until you start or deploy it again',
              destructive: true,
            ),
          ),
        if (service.container != null)
          SheetStep.run(
            context,
            'Destroy service',
            Ic.trash2,
            Execution(
              type: 'DestroyStack',
              params: params,
              label: 'Destroy $s',
              confirm:
                  'Removes the container of $s. Anything written inside it is lost; volumes stay. '
                  'Deploy the service to create it again',
              destructive: true,
            ),
          ),
      ],
    );
  }
}
