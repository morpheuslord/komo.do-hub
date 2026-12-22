import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/resources.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/actions.dart';
import '../../state/data.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/resource_tile.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';

/// Builds, repos, procedures, actions, syncs, swarms, builders and alerters:
/// one list screen for every resource type without a screen of its own.
class ResourceListScreen extends ConsumerStatefulWidget {
  const ResourceListScreen({super.key, required this.kind});

  final ResourceKind kind;

  @override
  ConsumerState<ResourceListScreen> createState() => _ResourceListScreenState();
}

class _ResourceListScreenState extends ConsumerState<ResourceListScreen> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind;
    final value = ref.watch(resourcesProvider(kind));
    final names = ref.watch(placeNamesProvider);
    Future<void> refresh() => ref.read(queryProvider(Query(kind.listRequest)).notifier).refresh();
    final plural = kind.plural.toLowerCase();

    return Scaffold(
      appBar: AppBar(title: Text(kind.plural)),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: AsyncBody(
          value: value,
          onRetry: refresh,
          builder: (context, all, notice) {
            final list = filterItems(all, _filter);
            return CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                if (notice != null) SliverToBoxAdapter(child: notice),
                if (all.isNotEmpty)
                  SliverToBoxAdapter(
                    child: ListFilterField(hint: 'Filter $plural', onChanged: (v) => setState(() => _filter = v)),
                  ),
                if (all.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: resourceIcon(kind),
                      title: 'No $plural yet',
                      message: 'Create $plural in Komodo and they show up here',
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
                      itemBuilder: (context, i) => ResourceRow(item: list[i], names: names),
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

/// Names of servers, builders and the other main resources by id, for the
/// lines that say where something runs.
final placeNamesProvider = Provider.autoDispose<Map<String, String>>((ref) {
  final names = {...ref.watch(resourceNamesProvider)};
  for (final b in ref.watch(resourcesProvider(ResourceKind.builder)).value ?? const <ResourceItem>[]) {
    names[b.id] = b.name;
  }
  return names;
});

/// The icon that stands for a resource type.
IconData resourceIcon(ResourceKind kind) => switch (kind) {
  ResourceKind.server => Ic.server,
  ResourceKind.stack => Ic.layers,
  ResourceKind.deployment => Ic.rocket,
  ResourceKind.build => Ic.hammer,
  ResourceKind.repo => Ic.gitBranch,
  ResourceKind.procedure => Ic.workflow,
  ResourceKind.action => Ic.zap,
  ResourceKind.sync => Ic.folderSync,
  ResourceKind.builder => Ic.factory,
  ResourceKind.alerter => Ic.megaphone,
  ResourceKind.swarm => Ic.network,
};

/// `{major, minor, patch}` as `1.4.2`, or null for a version never set.
String? versionText(J v) {
  if (!v.has('major') && !v.has('minor') && !v.has('patch')) return null;
  final major = v.integer('major'), minor = v.integer('minor'), patch = v.integer('patch');
  if (major == 0 && minor == 0 && patch == 0) return null;
  return '$major.$minor.$patch';
}

/// A Unix ms timestamp, or null when Komodo sends 0 for "never".
int? nonZero(int? v) => v == null || v <= 0 ? null : v;

/// How a resource's state reads: the state that sets the colour, and words
/// that fit each type better than the raw state.
(String, String?) describeState(ResourceItem r) {
  final s = r.state;
  final neverRan = nonZero(r.lastRunAt) == null;
  switch (r.kind) {
    case ResourceKind.build:
      return switch (s) {
        'Ok' => (s, 'Built'),
        'Failed' => (s, 'Build failed'),
        'Unknown' when neverRan => ('idle', 'Never built'),
        _ => (s, null),
      };
    case ResourceKind.repo:
      return switch (s) {
        'Ok' => (s, 'Ready'),
        'Unknown' when neverRan && nonZero(r.info.intOrNull('last_pulled_at')) == null => ('idle', 'Not cloned'),
        _ => (s, null),
      };
    case ResourceKind.procedure || ResourceKind.action:
      return switch (s) {
        'Ok' => (s, 'Succeeded'),
        'Failed' => (s, 'Last run failed'),
        'Unknown' when neverRan => ('idle', 'Never run'),
        _ => (s, null),
      };
    case ResourceKind.sync:
      return switch (s) {
        'Ok' => (s, 'In sync'),
        'Pending' => ('warning', 'Pending changes'),
        'Unknown' when neverRan => ('idle', 'Never synced'),
        _ => (s, null),
      };
    case ResourceKind.builder:
      final type = r.info.str('builder_type');
      return ('idle', type.isEmpty ? 'Builder' : '${Fmt.state(type)} builder');
    case ResourceKind.alerter:
      return r.info.boolean('enabled', true) ? ('ok', 'Enabled') : ('disabled', 'Disabled');
    default:
      return (s, null);
  }
}

/// The confirmation for running a resource sync.
String syncConfirm(String name) =>
    'Komodo applies the pending changes of $name: it creates and updates resources to match the sync’s files. '
    'If the sync is set to delete, resources missing from its files are deleted';

/// The quick step of a list row, for the types where one makes sense.
Execution? quickExecution(ResourceItem r) {
  final n = r.name;
  return switch (r.kind) {
    ResourceKind.build => Execution(type: 'RunBuild', params: {'build': r.id}, label: 'Build $n'),
    ResourceKind.repo when (r.serverId ?? '').isNotEmpty => Execution(
      type: 'PullRepo',
      params: {'repo': r.id},
      label: 'Pull $n',
    ),
    ResourceKind.procedure => Execution(
      type: 'RunProcedure',
      params: {'procedure': r.id},
      label: 'Run $n',
      confirm: 'Every stage of $n runs in order. Each stage starts once the one before it finishes',
    ),
    ResourceKind.action => Execution(
      type: 'RunAction',
      params: {'action': r.id},
      label: 'Run $n',
      confirm: 'The script of $n runs on Komodo Core with its saved arguments',
    ),
    ResourceKind.sync => Execution(type: 'RunSync', params: {'sync': r.id}, label: 'Sync $n', confirm: syncConfirm(n)),
    _ => null,
  };
}

IconData _quickIcon(ResourceKind kind) => switch (kind) {
  ResourceKind.build => Ic.hammer,
  ResourceKind.repo => Ic.download,
  ResourceKind.sync => Ic.refreshCw,
  _ => Ic.play,
};

/// One resource in a list: name, state, a line of detail, a mono line for
/// repos and paths, and a quick step where one fits.
class ResourceRow extends StatelessWidget {
  const ResourceRow({super.key, required this.item, this.names = const {}});

  final ResourceItem item;
  final Map<String, String> names;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final r = item;
    final (state, stateText) = describeState(r);
    final (subtitle, monoLine, meta) = _lines(r);
    final quick = r.template ? null : quickExecution(r);
    return Panel(
      onTap: () => context.push(Routes.resource(r.kind, r.id)),
      padding: EdgeInsets.fromLTRB(Space.x4, Space.x3, quick == null ? Space.x2 : Space.x1, Space.x3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r.name, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: Space.x1),
                Row(
                  children: [
                    Flexible(child: StatusLabel(state, text: stateText, dense: true)),
                    if (subtitle.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Space.x2),
                        child: Text('·', style: context.text.labelSmall),
                      ),
                      Flexible(
                        flex: 2,
                        child: Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.labelSmall!.copyWith(color: p.textMuted),
                        ),
                      ),
                    ],
                  ],
                ),
                if (monoLine != null && monoLine.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    monoLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: monoStyle(context, size: 11.5, color: p.textMuted),
                  ),
                ],
              ],
            ),
          ),
          if (meta != null)
            Padding(
              padding: const EdgeInsets.only(left: Space.x2),
              child: Text(meta, style: monoStyle(context, size: 12, color: p.textSecondary)),
            ),
          if (quick != null)
            ExecutionButton(execution: quick, icon: _quickIcon(r.kind))
          else
            Padding(
              padding: const EdgeInsets.only(left: Space.x1, right: Space.x2),
              child: Icon(Ic.chevronRight, size: 18, color: p.textMuted),
            ),
        ],
      ),
    );
  }

  /// The detail line, the mono line and the short figure on the right.
  (String, String?, String?) _lines(ResourceItem r) {
    final i = r.info;
    final parts = <String>[if (r.template) 'Template'];
    String? monoLine;
    String? meta;
    String repoLine() => [r.repo, r.branch].where((s) => s.isNotEmpty).join(' · ');
    String? name(String? id) => id == null || id.isEmpty ? null : names[id];

    switch (r.kind) {
      case ResourceKind.build:
        final version = versionText(i.obj('version'));
        meta = version == null ? null : 'v$version';
        final built = nonZero(i.intOrNull('last_built_at'));
        parts.add(built == null ? 'never built' : 'built ${Fmt.ago(built)}');
        monoLine = repoLine();
      case ResourceKind.repo:
        final server = name(r.serverId);
        final builder = name(i.strOrNull('builder_id'));
        if (server != null) parts.add('on $server');
        if (builder != null) parts.add('builds on $builder');
        final pulled = nonZero(i.intOrNull('last_pulled_at'));
        if (pulled != null) parts.add('pulled ${Fmt.ago(pulled)}');
        monoLine = repoLine();
      case ResourceKind.procedure:
        final stages = i.integer('stages');
        parts.add(stages == 1 ? '1 stage' : '$stages stages');
        parts.add(_runLine(r));
      case ResourceKind.action:
        parts.add(_runLine(r));
      case ResourceKind.sync:
        final synced = nonZero(i.intOrNull('last_sync_ts'));
        parts.add(synced == null ? 'never synced' : 'synced ${Fmt.ago(synced)}');
        monoLine = repoLine();
        if (monoLine.isEmpty) {
          final paths = i.strs('resource_path');
          monoLine = paths.isNotEmpty ? paths.join(', ') : i.strOrNull('resource_path');
        }
      case ResourceKind.swarm:
        final count = serverCount(i);
        if (count != null) parts.add(count == 1 ? '1 server' : '$count servers');
      case ResourceKind.builder:
        final instance = i.strOrNull('instance_type');
        if (instance != null) {
          // A Server builder reports its server's id here.
          final server = names[instance];
          if (server != null) {
            parts.add('on $server');
          } else {
            monoLine = instance;
          }
        }
      case ResourceKind.alerter:
        final type = i.str('endpoint_type');
        if (type.isNotEmpty) parts.add(Fmt.state(type));
      default:
        if (r.serverName != null) parts.add('on ${r.serverName}');
    }
    return (parts.join(' · '), monoLine, meta);
  }

  String _runLine(ResourceItem r) {
    final next = r.nextScheduledRun;
    if (next != null) return 'next run ${Fmt.in_(next)}';
    final last = nonZero(r.info.intOrNull('last_run_at'));
    return last == null ? 'never run' : 'ran ${Fmt.ago(last)}';
  }
}

/// How many servers a swarm list item names, whatever the field is called.
int? serverCount(J i) {
  for (final key in ['server_ids', 'servers', 'nodes']) {
    final v = i[key];
    if (v is List) return v.length;
  }
  return i.intOrNull('server_count') ?? i.intOrNull('servers');
}
