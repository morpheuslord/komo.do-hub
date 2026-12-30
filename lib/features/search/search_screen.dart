import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/resources.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/conditions.dart';
import '../../state/data.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/resource_tile.dart';
import '../../ui/widgets/surfaces.dart';

const _kinds = [
  ResourceKind.server,
  ResourceKind.stack,
  ResourceKind.deployment,
  ResourceKind.build,
  ResourceKind.repo,
  ResourceKind.procedure,
  ResourceKind.action,
  ResourceKind.sync,
];

const _containersQuery = Query('ListAllContainers', {});

/// Most results shown per group, so one busy type doesn't bury the others.
const _perGroup = 20;

/// Finds servers, stacks, deployments, builds, repos, procedures, actions,
/// syncs and containers by name, tag, repo or image. Searches what the app
/// already loaded, on this device; nothing is kept.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final lists = {for (final k in _kinds) k: ref.watch(resourcesProvider(k))};
    final containersValue = ref.watch(queryProvider(_containersQuery));
    final loading =
        lists.values.any((v) => v.isLoading && !v.hasValue) || (containersValue.isLoading && !containersValue.hasValue);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _controller,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.search,
          style: context.text.bodyLarge,
          onChanged: (v) => setState(() => _query = v),
          decoration: const InputDecoration(
            hintText: 'Search by name, tag, repo or image',
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: EdgeInsets.symmetric(vertical: Space.x3),
          ),
        ),
        actions: [
          if (_query.isNotEmpty)
            IconButton(
              tooltip: 'Clear',
              icon: const Icon(Ic.x, size: 20),
              onPressed: () {
                _controller.clear();
                setState(() => _query = '');
              },
            ),
          const SizedBox(width: Space.x1),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: loading && _query.trim().isNotEmpty
              ? const LinearProgressIndicator(minHeight: 1)
              : Divider(height: 1, color: p.hairline),
        ),
      ),
      body: _results(context, lists, containersValue, ref.watch(conditionsProvider)),
    );
  }

  Widget _results(
    BuildContext context,
    Map<ResourceKind, AsyncValue<List<ResourceItem>>> lists,
    AsyncValue<dynamic> containersValue,
    Conditions conditions,
  ) {
    final q = _query.trim();
    if (q.isEmpty) {
      return const EmptyState(
        icon: Ic.search,
        title: 'Search everything',
        message: 'Servers, stacks, deployments, builds, repos, procedures, actions, syncs and containers',
      );
    }

    final groups = <(String, List<Widget>, int)>[];
    for (final kind in _kinds) {
      final items = _rank(filterItems(lists[kind]!.value ?? const [], q), (r) => r.name, q);
      if (items.isEmpty) continue;
      groups.add((
        kind.plural,
        [
          for (final r in items.take(_perGroup))
            ResourceTile(
              name: r.name,
              state: r.state,
              stateText: conditions.of(r).label,
              tone: conditions.of(r).tone,
              subtitle: _subtitle(r),
              onTap: () => context.push(Routes.detail(r.kind, r.id)),
            ),
        ],
        items.length,
      ));
    }

    final containers = _rank(
      _filterContainers(jList(containersValue.value).map(ContainerItem.new), q),
      (c) => c.name,
      q,
    );
    if (containers.isNotEmpty) {
      groups.add((
        'Containers',
        [
          for (final c in containers.take(_perGroup))
            ResourceTile(
              name: c.name,
              state: c.health == 'unhealthy' ? 'unhealthy' : c.state,
              subtitle: [if (c.serverName != null) c.serverName!, c.image].where((s) => s.isNotEmpty).join(' · '),
              onTap: () => context.push(Routes.container(c.serverId!, c.name)),
            ),
        ],
        containers.length,
      ));
    }

    if (groups.isEmpty) return const NoMatches();

    final p = context.palette;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: Space.x10),
      children: [
        for (final (title, tiles, total) in groups) ...[
          SectionHeader(total > tiles.length ? '$title ($total, first ${tiles.length})' : '$title ($total)'),
          for (final t in tiles) Padding(padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2), child: t),
        ],
        if (groups.any((g) => g.$3 > _perGroup))
          Padding(
            padding: const EdgeInsets.all(Space.x4),
            child: Text(
              'Add words to narrow the results',
              textAlign: TextAlign.center,
              style: context.text.bodySmall!.copyWith(color: p.textMuted),
            ),
          ),
      ],
    );
  }

  String _subtitle(ResourceItem r) {
    final parts = <String>[
      if (r.serverName != null) r.serverName!,
      if (r.repo.isNotEmpty) r.repo,
      if (r.tags.isNotEmpty) r.tags.take(3).join(', '),
    ];
    return parts.join(' · ');
  }
}

/// Containers whose name, image, server or state hold every word.
List<ContainerItem> _filterContainers(Iterable<ContainerItem> items, String filter) {
  final words = filter.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  return items.where((c) {
    if (c.serverId == null || c.name.isEmpty) return false;
    final hay = [c.name, c.image, c.serverName ?? '', c.state, c.composeProject ?? ''].join(' ').toLowerCase();
    return words.every(hay.contains);
  }).toList();
}

/// Names that start with the query first, then the rest, each by name.
List<T> _rank<T>(List<T> items, String Function(T) name, String query) {
  final q = query.toLowerCase();
  int score(T t) => name(t).toLowerCase().startsWith(q) ? 0 : 1;
  return [...items]..sort((a, b) {
    final s = score(a).compareTo(score(b));
    return s != 0 ? s : name(a).toLowerCase().compareTo(name(b).toLowerCase());
  });
}
