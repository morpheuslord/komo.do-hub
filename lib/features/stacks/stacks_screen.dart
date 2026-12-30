import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/resources.dart';
import '../../router.dart';
import '../../state/actions.dart';
import '../../state/conditions.dart';
import '../../state/data.dart';
import '../../ui/drawings/looks.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/resource_tile.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';

/// Where a stack or deployment runs, as a name: its server, or its swarm.
///
/// List items may carry `server_name` / `swarm_name`; when they don't, the
/// name comes from the server and swarm lists in [names].
String? placeOf(ResourceItem item, Map<String, String> names) {
  final server = item.serverName ?? names[item.serverId ?? ''];
  if (server != null && server.isNotEmpty) return server;
  final swarm = item.swarmName ?? names[item.info.strOrNull('swarm_id') ?? ''];
  if (swarm != null && swarm.isNotEmpty) return swarm;
  return null;
}

/// Server names by id, and swarm names when some item runs on a swarm and
/// carries only its id.
Map<String, String> placeNames(WidgetRef ref, List<ResourceItem> items) {
  final names = <String, String>{};
  for (final s in ref.watch(resourcesProvider(ResourceKind.server)).value ?? const <ResourceItem>[]) {
    names[s.id] = s.name;
  }
  final needsSwarms = items.any((i) => i.swarmName == null && (i.info.strOrNull('swarm_id') ?? '').isNotEmpty);
  if (needsSwarms) {
    for (final s in ref.watch(resourcesProvider(ResourceKind.swarm)).value ?? const <ResourceItem>[]) {
      names[s.id] = s.name;
    }
  }
  return names;
}

class StacksScreen extends ConsumerStatefulWidget {
  const StacksScreen({super.key});

  @override
  ConsumerState<StacksScreen> createState() => _StacksScreenState();
}

class _StacksScreenState extends ConsumerState<StacksScreen> {
  String _filter = '';

  List<ResourceItem> _apply(List<ResourceItem> items, Map<String, String> names) {
    final words = _filter.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return items;
    return items.where((s) {
      final hay = [
        s.name,
        s.state,
        placeOf(s, names) ?? '',
        s.repo,
        ...s.tags,
        for (final svc in s.info.objs('services')) svc.str('service'),
      ].join(' ').toLowerCase();
      return words.every(hay.contains);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(resourcesProvider(ResourceKind.stack));
    final names = placeNames(ref, value.value ?? const []);
    final conditions = ref.watch(conditionsProvider);
    Future<void> refresh() => ref.read(queryProvider(Query(ResourceKind.stack.listRequest)).notifier).refresh();

    return Scaffold(
      appBar: AppBar(title: const Text('Stacks')),
      floatingActionButton: CreateButton(label: 'New stack', onPressed: () => context.push(Routes.newStack)),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: AsyncBody(
          value: value,
          onRetry: refresh,
          builder: (context, all, notice) {
            final list = _apply(all, names);
            return CustomScrollView(
              slivers: [
                if (notice != null) SliverToBoxAdapter(child: notice),
                SliverToBoxAdapter(
                  child: ListFilterField(hint: 'Filter stacks', onChanged: (v) => setState(() => _filter = v)),
                ),
                if (all.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Ic.layers,
                      title: 'No stacks yet',
                      message: 'Create one here or in Komodo, and it shows up here',
                    ),
                  )
                else if (list.isEmpty)
                  const SliverFillRemaining(hasScrollBody: false, child: NoMatches())
                else
                  SliverPadding(
                    padding: listPadding.copyWith(bottom: 96),
                    sliver: SliverList.separated(
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const SizedBox(height: Space.x2),
                      itemBuilder: (context, i) =>
                          StackTile(stack: list[i], condition: conditions.of(list[i]), place: placeOf(list[i], names)),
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

/// A stack with its state, where it runs, its services and a quick deploy.
class StackTile extends StatelessWidget {
  const StackTile({super.key, required this.stack, required this.condition, this.place});

  final ResourceItem stack;
  final Condition condition;
  final String? place;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final services = stack.info.objs('services');
    final updates = services.where((s) => s.boolean('update_available')).length;
    final count = services.isEmpty ? null : '${services.length} ${services.length == 1 ? 'service' : 'services'}';
    // Why it's down matters more than how many services it would have.
    final sub = [?place, ?(condition.reason ?? count)].join(' · ');
    return Panel(
      onTap: () => context.push(Routes.stack(stack.id)),
      padding: const EdgeInsets.fromLTRB(Space.x3, Space.x3, Space.x1, Space.x3),
      child: Row(
        children: [
          RowGlyph.container(lookOf(stack.state, lost: condition.isOutage)),
          const SizedBox(width: Space.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(stack.name, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: Space.x1),
                Row(
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 108),
                      child: StatusLabel(stack.state, text: condition.label, tone: condition.tone, dense: true),
                    ),
                    if (sub.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Space.x2),
                        child: Text('·', style: context.text.labelSmall),
                      ),
                      Flexible(
                        flex: 2,
                        child: Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.labelSmall!.copyWith(color: p.textMuted),
                        ),
                      ),
                    ],
                  ],
                ),
                if (updates > 0) ...[
                  const SizedBox(height: Space.x2),
                  Tag(updates == 1 ? 'Update available' : 'Updates for $updates services', tone: Tone.busy),
                ],
              ],
            ),
          ),
          ExecutionButton(
            icon: Ic.rocket,
            tooltip: 'Deploy ${stack.name}',
            execution: Execution(
              type: 'DeployStack',
              params: {'stack': stack.id},
              label: 'Deploy ${stack.name}',
              confirm:
                  'Pulls the latest files and images, then redeploys every service of ${stack.name}. '
                  'Services restart and are briefly unavailable',
            ),
          ),
        ],
      ),
    );
  }
}
