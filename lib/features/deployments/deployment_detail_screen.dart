import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/sockets.dart';
import '../../core/models/resources.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/actions.dart';
import '../../state/conditions.dart';
import '../../state/data.dart';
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
import '../stacks/stack_detail_screen.dart';
import '../stacks/stacks_screen.dart';

/// One single-container deployment: its state, live usage, container
/// wiring and the steps that act on it.
class DeploymentDetailScreen extends ConsumerWidget {
  const DeploymentDetailScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(resourcesProvider(ResourceKind.deployment));
    final d = list.value?.where((x) => x.id == id).firstOrNull;
    final names = placeNames(ref, [?d]);
    final server = ref
        .watch(resourcesProvider(ResourceKind.server))
        .value
        ?.where((s) => s.id == d?.serverId)
        .firstOrNull;
    final containerQuery = Query('GetDeploymentContainer', {'deployment': id});

    Future<void> refresh() async {
      await Future.wait([
        ref.read(queryProvider(Query(ResourceKind.deployment.listRequest)).notifier).refresh(),
        ref.read(queryProvider(containerQuery).notifier).refresh(),
        ref.read(queryProvider(RecentUpdates.query('Deployment', id)).notifier).refresh(),
      ]);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(d?.name ?? 'Deployment'),
        actions: [if (d != null) _DeploymentMenu(deployment: d)],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: AsyncBody(
          value: list,
          onRetry: refresh,
          builder: (context, _, notice) {
            if (d == null) {
              return CustomScrollView(
                slivers: [
                  if (notice != null) SliverToBoxAdapter(child: notice),
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Ic.rocket,
                      title: 'Deployment not found',
                      message: 'It may have been deleted',
                    ),
                  ),
                ],
              );
            }
            final running = d.state == 'running';
            final deployed = d.state != 'not_deployed' && d.state != 'NotDeployed';
            return ListView(
              padding: const EdgeInsets.only(bottom: Space.x10),
              children: [
                ?notice,
                _Header(deployment: d, condition: ref.watch(conditionsProvider).of(d), place: placeOf(d, names)),
                _Drawing(deployment: d, lost: ref.watch(conditionsProvider).of(d).isOutage, container: containerQuery),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.x4, Space.x4, Space.x4, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Steps(deployment: d, deployed: deployed),
                      const SizedBox(height: Space.x2),
                      ToolButtons(
                        items: [
                          ('Edit', Ic.squarePen, () => context.push(Routes.editDeployment(id))),
                          if (deployed) ...[
                            (
                              'Logs',
                              Ic.scrollText,
                              () => context.push(
                                Routes.logs,
                                extra: DeploymentLog(deployment: id, name: d.name),
                              ),
                            ),
                            if (running && containerTerminalsAllowed(server))
                              (
                                'Terminal',
                                Ic.terminal,
                                () => context.push(Routes.terminal, extra: DeploymentTerminal(id, name: d.name)),
                              ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                if (running) _Stats(id: id),
                _Details(deployment: d, place: placeOf(d, names)),
                if (deployed) _Container(query: containerQuery, serverId: d.serverId),
                RecentUpdates(targetType: 'Deployment', id: id),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.deployment, required this.condition, this.place});

  final ResourceItem deployment;
  final Condition condition;
  final String? place;

  @override
  Widget build(BuildContext context) {
    final d = deployment;
    final image = d.info.str('image');
    final facts = [?d.status, ?place];
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusLabel(d.state, text: condition.label, tone: condition.tone),
          ConditionReason(condition),
          if (facts.isNotEmpty) ...[
            const SizedBox(height: Space.x2),
            Text(facts.join(' · '), style: context.text.bodySmall),
          ],
          if (image.isNotEmpty) ...[
            const SizedBox(height: Space.x1),
            Text(image, style: monoStyle(context, size: 12, color: context.palette.textMuted)),
          ],
          if (d.info.boolean('update_available') || d.tags.isNotEmpty) ...[
            const SizedBox(height: Space.x2),
            Wrap(
              spacing: Space.x1,
              runSpacing: Space.x1,
              children: [
                if (d.info.boolean('update_available')) const Tag('Update available', tone: Tone.busy),
                for (final t in d.tags) Tag(t),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// The deployment's container on its stand, with its ports and volumes.
class _Drawing extends ConsumerWidget {
  const _Drawing({required this.deployment, required this.lost, required this.container});

  final ResourceItem deployment;

  /// Down from an outage, and not on purpose.
  final bool lost;
  final Query container;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = deployment.state == 'running';
    final stats = running
        ? J.of(ref.watch(queryProvider(Query('GetDeploymentStats', {'deployment': deployment.id}))).value)
        : null;
    final c = J.of(ref.watch(queryProvider(container)).value);
    return ContainerScene(
      name: deployment.name,
      look: lookOf(deployment.state, lost: lost),
      container: c.has('container') ? ContainerItem(c.obj('container')) : null,
      stats: stats,
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps({required this.deployment, required this.deployed});

  final ResourceItem deployment;
  final bool deployed;

  @override
  Widget build(BuildContext context) {
    final p = {'deployment': deployment.id};
    final n = deployment.name;
    return ExecutionBar(
      items: [
        ExecutionItem(
          Execution(
            type: 'Deploy',
            params: p,
            label: 'Deploy $n',
            confirm: deployed
                ? 'Pulls the image and recreates the container of $n. It’s briefly unavailable'
                : 'Pulls the image and creates the container of $n',
          ),
          Ic.rocket,
          primary: true,
        ),
        if (deployed) ...[
          ExecutionItem(
            Execution(
              type: 'RestartDeployment',
              params: p,
              label: 'Restart $n',
              confirm: '$n restarts and is briefly unavailable',
            ),
            Ic.rotateCw,
          ),
          ExecutionItem(
            Execution(
              type: 'StopDeployment',
              params: p,
              label: 'Stop $n',
              confirm: '$n stops until you start or deploy it again',
              destructive: true,
            ),
            Ic.square,
          ),
        ],
      ],
    );
  }
}

class _DeploymentMenu extends StatelessWidget {
  const _DeploymentMenu({required this.deployment});

  final ResourceItem deployment;

  @override
  Widget build(BuildContext context) {
    final p = {'deployment': deployment.id};
    final n = deployment.name;
    final state = deployment.state;
    final deployed = state != 'not_deployed' && state != 'NotDeployed';
    return StepsMenu(
      more: [
        SheetStep('Edit', Ic.squarePen, () => context.push(Routes.editDeployment(deployment.id))),
        SheetStep(
          'Delete',
          Ic.trash2,
          () => deleteResource(
            context,
            deployment,
            message:
                'Komodo removes the container of $n and deletes the deployment. Named volumes stay. '
                'This can’t be undone',
          ),
          destructive: true,
        ),
      ],
      items: [
        if (state == 'deploying')
          (
            'Cancel deploy',
            Ic.circleStop,
            Execution(
              type: 'CancelDeploy',
              params: p,
              label: 'Cancel deploy of $n',
              confirm: 'The running deploy of $n stops where it is. The container may be left down',
              destructive: true,
            ),
          ),
        if (deployed && state != 'running')
          ('Start', Ic.play, Execution(type: 'StartDeployment', params: p, label: 'Start $n')),
        if (state == 'running')
          (
            'Pause',
            Ic.pause,
            Execution(type: 'PauseDeployment', params: p, label: 'Pause $n', confirm: '$n pauses until you unpause it'),
          ),
        if (state == 'paused')
          ('Unpause', Ic.play, Execution(type: 'UnpauseDeployment', params: p, label: 'Unpause $n')),
        ('Pull image', Ic.cloudDownload, Execution(type: 'PullDeployment', params: p, label: 'Pull image of $n')),
        if (deployed)
          (
            'Destroy',
            Ic.trash2,
            Execution(
              type: 'DestroyDeployment',
              params: p,
              label: 'Destroy $n',
              confirm:
                  'Stops and removes the container of $n. Anything written inside it is lost; named volumes '
                  'stay, and the deployment stays in Komodo so you can deploy it again',
              destructive: true,
              typeToConfirm: n,
            ),
          ),
      ],
    );
  }
}

class _Stats extends ConsumerWidget {
  const _Stats({required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(queryProvider(Query('GetDeploymentStats', {'deployment': id})));
    final stats = J.of(value.value);
    final Widget body;
    if (!value.hasValue) {
      if (!value.isLoading) return const SizedBox.shrink();
      body = const Panel(
        child: SizedBox(
          height: 64,
          child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 1.5))),
        ),
      );
    } else if (!stats.has('cpu_perc') && !stats.has('mem_perc')) {
      return const SizedBox.shrink();
    } else {
      body = ContainerStatsPanel(stats: stats);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Now'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: body,
        ),
      ],
    );
  }
}

class _Details extends ConsumerWidget {
  const _Details({required this.deployment, this.place});

  final ResourceItem deployment;
  final String? place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = deployment;
    final image = d.info.str('image');
    final serverId = d.serverId;
    final buildId = d.info.strOrNull('build_id');
    final names = ref.watch(resourceNamesProvider);
    final rows = <Widget>[
      if (image.isNotEmpty) KeyValueRow('Image', image, mono: true, copyable: true),
      if (serverId != null && serverId.isNotEmpty)
        LinkRow('Server', place ?? serverId, onTap: () => context.push(Routes.server(serverId)))
      else if (place != null)
        KeyValueRow('Swarm', place!),
      if (buildId != null)
        LinkRow(
          'Build',
          names[buildId] ?? buildId,
          onTap: () => context.push(Routes.detail(ResourceKind.build, buildId)),
        ),
      if (d.status != null) KeyValueRow('Status', d.status!),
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

class _Container extends ConsumerWidget {
  const _Container({required this.query, this.serverId});

  final Query query;
  final String? serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(queryProvider(query));
    final json = J.of(value.value);
    if (!json.has('container')) {
      if (value.hasError && !value.hasValue) {
        return Padding(
          padding: const EdgeInsets.only(top: Space.x4),
          child: InlineNotice(
            'Container details aren’t available: ${describeError(value.error!).$1}',
            tone: NoticeTone.danger,
          ),
        );
      }
      return const SizedBox.shrink();
    }
    final c = ContainerItem(json.obj('container'));
    final sid = serverId ?? c.serverId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Container'),
        FactsPanel(
          children: [
            if (sid != null && sid.isNotEmpty && c.name.isNotEmpty)
              LinkRow('Name', c.name, mono: true, onTap: () => context.push(Routes.container(sid, c.name)))
            else
              KeyValueRow('Name', c.name, mono: true),
            if (c.id != null)
              KeyValueRow(
                'Id',
                c.id!,
                copyable: true,
                valueWidget: Text(Fmt.shortId(c.id!), style: monoStyle(context, size: 12.5)),
              ),
            if (c.health != null) KeyValueRow('Health', Fmt.state(c.health!)),
            if (c.json.strOrNull('network_mode') != null)
              KeyValueRow('Network mode', c.json.str('network_mode'), mono: true),
          ],
        ),
        ContainerWiring(container: c),
      ],
    );
  }
}
