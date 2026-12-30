import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/resources.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/actions.dart';
import '../../state/data.dart';
import '../../ui/drawings/looks.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../stacks/stack_detail_screen.dart';
import 'container_detail_screen.dart';

enum _Show { all, running, stopped }

/// A row of the flat list: a server heading or a container under it.
sealed class _Entry {
  const _Entry();
}

final class _Heading extends _Entry {
  const _Heading(this.name, this.running, this.total);
  final String name;
  final int running;
  final int total;
}

final class _Row extends _Entry {
  const _Row(this.container);
  final ContainerItem container;
}

/// Every container on every server, grouped by server.
class ContainersScreen extends ConsumerStatefulWidget {
  const ContainersScreen({super.key});

  @override
  ConsumerState<ContainersScreen> createState() => _ContainersScreenState();
}

class _ContainersScreenState extends ConsumerState<ContainersScreen> {
  static const _query = Query('ListAllContainers', {});

  String _filter = '';
  _Show _show = _Show.all;

  bool _matches(ContainerItem c, List<String> words, String server) {
    final running = c.state == 'running';
    if (_show == _Show.running && !running) return false;
    if (_show == _Show.stopped && running) return false;
    if (words.isEmpty) return true;
    final hay = [c.name, c.image, server, c.composeProject ?? '', c.state, c.status ?? ''].join(' ').toLowerCase();
    return words.every(hay.contains);
  }

  List<_Entry> _entries(List<ContainerItem> all, Map<String, String> serverNames) {
    final words = _filter.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final groups = <String, List<ContainerItem>>{};
    for (final c in all) {
      final server = c.serverName ?? serverNames[c.serverId ?? ''] ?? c.serverId ?? 'Unknown server';
      groups.putIfAbsent(server, () => []).add(c);
    }
    final servers = groups.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final out = <_Entry>[];
    for (final s in servers) {
      final group = groups[s]!..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      final shown = group.where((c) => _matches(c, words, s)).toList();
      if (shown.isEmpty) continue;
      out.add(_Heading(s, group.where((c) => c.state == 'running').length, group.length));
      out.addAll(shown.map(_Row.new));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(queryProvider(_query));
    final serverNames = {
      for (final s in ref.watch(resourcesProvider(ResourceKind.server)).value ?? const <ResourceItem>[]) s.id: s.name,
    };
    Future<void> refresh() => ref.read(queryProvider(_query).notifier).refresh();

    return Scaffold(
      appBar: AppBar(title: const Text('Containers')),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: AsyncBody(
          value: value,
          onRetry: refresh,
          builder: (context, raw, notice) {
            final all = jList(raw).map(ContainerItem.new).toList();
            final entries = _entries(all, serverNames);
            final running = all.where((c) => c.state == 'running').length;
            return CustomScrollView(
              slivers: [
                if (notice != null) SliverToBoxAdapter(child: notice),
                SliverToBoxAdapter(
                  child: ListFilterField(hint: 'Filter containers', onChanged: (v) => setState(() => _filter = v)),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
                    child: SegmentedButton<_Show>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(value: _Show.all, label: Text('All ${all.length}')),
                        ButtonSegment(value: _Show.running, label: Text('Running $running')),
                        ButtonSegment(value: _Show.stopped, label: Text('Stopped ${all.length - running}')),
                      ],
                      selected: {_show},
                      onSelectionChanged: (s) => setState(() => _show = s.first),
                    ),
                  ),
                ),
                if (all.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Ic.container,
                      title: 'No containers',
                      message: 'Containers on your connected servers show up here',
                    ),
                  )
                else if (entries.isEmpty)
                  const SliverFillRemaining(hasScrollBody: false, child: NoMatches())
                else
                  SliverPadding(
                    padding: const EdgeInsets.only(bottom: Space.x8),
                    sliver: SliverList.builder(
                      itemCount: entries.length,
                      itemBuilder: (context, i) => switch (entries[i]) {
                        _Heading(:final name, :final running, :final total) => SectionHeader(
                          name,
                          trailing: Text(
                            '$running of $total running',
                            style: monoStyle(context, size: 11.5, color: context.palette.textMuted),
                          ),
                        ),
                        _Row(:final container) => Padding(
                          padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
                          child: ContainerTile(container: container),
                        ),
                      },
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

/// A container with its state, uptime, image and compose project. A long
/// press opens its quick steps.
class ContainerTile extends StatelessWidget {
  const ContainerTile({super.key, required this.container});

  final ContainerItem container;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = container;
    final serverId = c.serverId;
    final canOpen = serverId != null && serverId.isNotEmpty && c.name.isNotEmpty;
    return Panel(
      onTap: canOpen ? () => context.push(Routes.container(serverId, c.name)) : null,
      onLongPress: canOpen ? () => _quickSteps(context, serverId) : null,
      padding: const EdgeInsets.all(Space.x3),
      child: Row(
        children: [
          RowGlyph.container(lookOf(containerState(c))),
          const SizedBox(width: Space.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(c.name, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    const SizedBox(width: Space.x2),
                    StatusLabel(containerState(c), dense: true),
                  ],
                ),
                if (c.status != null) ...[
                  const SizedBox(height: 2),
                  Text(c.status!, style: context.text.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
                const SizedBox(height: Space.x1),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        c.image,
                        style: monoStyle(context, size: 11.5, color: p.textMuted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (c.composeProject != null) ...[
                      const SizedBox(width: Space.x2),
                      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 140), child: Tag(c.composeProject!)),
                    ],
                  ],
                ),
              ],
            ),
          ),
          if (canOpen) ...[const SizedBox(width: Space.x1), Icon(Ic.chevronRight, size: 18, color: p.textMuted)],
        ],
      ),
    );
  }

  void _quickSteps(BuildContext context, String serverId) {
    final n = container.name;
    final params = {'server': serverId, 'container': n};
    final running = container.state == 'running';
    showStepsSheet(
      context,
      title: n,
      subtitle: container.image,
      steps: [
        if (!running)
          SheetStep.run(
            context,
            'Start',
            Ic.play,
            Execution(type: 'StartContainer', params: params, label: 'Start $n'),
          ),
        SheetStep.run(
          context,
          'Restart',
          Ic.rotateCw,
          Execution(
            type: 'RestartContainer',
            params: params,
            label: 'Restart $n',
            confirm: '$n restarts and is briefly unavailable',
          ),
        ),
        if (running)
          SheetStep.run(
            context,
            'Stop',
            Ic.square,
            Execution(
              type: 'StopContainer',
              params: params,
              label: 'Stop $n',
              confirm: '$n stops until you start it again',
              destructive: true,
            ),
          ),
      ],
    );
  }
}
