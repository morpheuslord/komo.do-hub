import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/resources.dart';
import '../../router.dart';
import '../../state/conditions.dart';
import '../../state/data.dart';
import '../../ui/drawings/looks.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../stacks/stacks_screen.dart';

class DeploymentsScreen extends ConsumerStatefulWidget {
  const DeploymentsScreen({super.key});

  @override
  ConsumerState<DeploymentsScreen> createState() => _DeploymentsScreenState();
}

class _DeploymentsScreenState extends ConsumerState<DeploymentsScreen> {
  String _filter = '';

  List<ResourceItem> _apply(List<ResourceItem> items, Map<String, String> names) {
    final words = _filter.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return items;
    return items.where((d) {
      final hay = [d.name, d.state, placeOf(d, names) ?? '', d.info.str('image'), ...d.tags].join(' ').toLowerCase();
      return words.every(hay.contains);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(resourcesProvider(ResourceKind.deployment));
    final names = placeNames(ref, value.value ?? const []);
    final conditions = ref.watch(conditionsProvider);
    Future<void> refresh() => ref.read(queryProvider(Query(ResourceKind.deployment.listRequest)).notifier).refresh();

    return Scaffold(
      appBar: AppBar(title: const Text('Deployments')),
      floatingActionButton: CreateButton(label: 'New deployment', onPressed: () => context.push(Routes.newDeployment)),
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
                  child: ListFilterField(hint: 'Filter deployments', onChanged: (v) => setState(() => _filter = v)),
                ),
                if (all.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Ic.rocket,
                      title: 'No deployments yet',
                      message: 'Create a single container deployment here or in Komodo, and it shows up here',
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
                      itemBuilder: (context, i) => DeploymentTile(
                        deployment: list[i],
                        condition: conditions.of(list[i]),
                        place: placeOf(list[i], names),
                      ),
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

/// A deployment with its state, image and server.
class DeploymentTile extends StatelessWidget {
  const DeploymentTile({super.key, required this.deployment, required this.condition, this.place});

  final ResourceItem deployment;
  final Condition condition;
  final String? place;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final image = deployment.info.str('image');
    final update = deployment.info.boolean('update_available');
    final sub = [?place, ?condition.reason].join(' · ');
    return Panel(
      onTap: () => context.push(Routes.deployment(deployment.id)),
      padding: const EdgeInsets.all(Space.x3),
      child: Row(
        children: [
          RowGlyph.container(lookOf(deployment.state, lost: condition.isOutage)),
          const SizedBox(width: Space.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(deployment.name, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: Space.x1),
                Row(
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 108),
                      child: StatusLabel(deployment.state, text: condition.label, tone: condition.tone, dense: true),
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
                if (image.isNotEmpty) ...[
                  const SizedBox(height: Space.x1),
                  Text(
                    image,
                    style: monoStyle(context, size: 11.5, color: p.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (update) ...[const SizedBox(height: Space.x2), const Tag('Update available', tone: Tone.busy)],
              ],
            ),
          ),
          const SizedBox(width: Space.x1),
          Icon(Ic.chevronRight, size: 18, color: p.textMuted),
        ],
      ),
    );
  }
}
