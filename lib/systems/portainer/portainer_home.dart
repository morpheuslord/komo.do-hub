import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area_screens.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import '../ui/whereabouts.dart';
import 'add_environment_screen.dart';
import 'azure_screen.dart';
import 'docker_screen.dart';
import 'kube/kube_screen.dart';
import 'manage.dart';
import 'models.dart';

/// Every environment, without the bulk of their snapshots.
const environmentsQuery = {'excludeSnapshotRaw': true};

/// Portainer as a whole: its environments, and everything about itself.
class PortainerHome extends ConsumerWidget {
  const PortainerHome({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(systemProfileProvider(system))?.name ?? 'Portainer';
    final value = watchGet(ref, system, '/endpoints', environmentsQuery);
    final groups = manageGroups(watchAccess(ref, system));
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(name),
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Environments'),
              Tab(text: 'Manage'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            SystemBody(
              system: system,
              value: value,
              onRetry: () => refreshGet(ref, system, '/endpoints', environmentsQuery),
              builder: (context, data) => _Environments(system: system, all: jList(data).map(Env.new).toList()),
            ),
            ListView(
              padding: pagePadding,
              children: [EntryGroups(system: system, groups: groups)],
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens an environment with the screens its kind has.
void openEnvironment(BuildContext context, String system, Env e) => unawaited(
  openPage<void>(
    context,
    Whereabouts(
      name: e.name,
      child: e.isKube
          ? KubeScreen(system: system, first: e)
          : e.isAzure
          ? AzureScreen(system: system, env: e)
          : DockerScreen(system: system, first: e),
    ),
  ),
);

/// The use of an environment as its last snapshot saw it.
ServerFigures environmentFigures(Env e) {
  final s = e.snapshot;
  final cpus = s.number('TotalCPU'), memory = s.number('TotalMemory');
  final use = s.obj('PerformanceMetrics');
  double percent(String key) => use.number(key).clamp(0, 100).toDouble();
  return ServerFigures(
    name: e.name,
    link: e.link,
    cpu: cpus <= 0 ? 0 : percent('CPUUsage'),
    memory: memory <= 0 ? 0 : percent('MemoryUsage'),
    disk: 0,
    traffic: s.integer('RunningContainerCount') > 0,
  );
}

class _Environments extends ConsumerStatefulWidget {
  const _Environments({required this.system, required this.all});

  final String system;
  final List<Env> all;

  @override
  ConsumerState<_Environments> createState() => _EnvironmentsState();
}

class _EnvironmentsState extends ConsumerState<_Environments> {
  String _filter = '';
  int? _picked;

  /// A kind, a state, a group or a tag, as its chip says it.
  final _only = <String>{};

  @override
  Widget build(BuildContext context) {
    final system = widget.system;
    final access = watchAccess(ref, system);
    final all = [...widget.all]
      ..sort((a, b) {
        final down = (a.up || a.waiting ? 1 : 0).compareTo(b.up || b.waiting ? 1 : 0);
        return down != 0 ? down : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    final words = _filter.toLowerCase().split(' ').where((w) => w.isNotEmpty);
    final groups = {
      for (final g in jList(watchGet(ref, system, '/endpoint_groups').value)) g.integer('Id'): g.str('Name'),
    };
    final tags = {for (final t in jList(watchGet(ref, system, '/tags').value)) t.integer('ID'): t.str('Name')};
    String? groupOf(Env e) => e.j.integer('GroupId') == 1 ? null : groups[e.j.integer('GroupId')];
    List<String> tagsOf(Env e) => [for (final t in e.j.strs('TagIds')) ?tags[int.tryParse(t)]];
    // Each row of chips narrows further, the chips in one row widen.
    final rows = <List<String> Function(Env e)>[
      (e) => [
        e.isKube
            ? 'Kubernetes'
            : e.isAzure
            ? 'Azure'
            : e.isPodman
            ? 'Podman'
            : 'Docker',
      ],
      (e) => [e.state.$1],
      (e) => [?groupOf(e)],
      (e) => [for (final t in tagsOf(e)) '#$t'],
    ];
    final chips = [
      for (final (i, of) in rows.indexed)
        // One that every environment has tells nothing apart.
        for (final (c, n) in _counts(all, of))
          if (n < all.length) (i, c, n),
    ];
    _only.removeWhere((o) => !chips.any((c) => c.$2 == o));
    bool fits(Env e) => rows.indexed.every((r) {
      final wanted = {
        for (final (i, c, _) in chips)
          if (i == r.$1 && _only.contains(c)) c,
      };
      return wanted.isEmpty || r.$2(e).any(wanted.contains);
    });
    final shown = [
      for (final e in all)
        if (fits(e) &&
            words.every(
              '${e.name} ${e.kind} ${e.j.str('URL')} ${groupOf(e) ?? ''} ${tagsOf(e).join(' ')}'.toLowerCase().contains,
            ))
          e,
    ];
    final down = all.where((e) => !e.up && !e.waiting).toList();
    final canAdd = access.schema != null && access.can('POST', '/endpoints');
    return Scaffold(
      floatingActionButton: canAdd
          ? CreateButton(
              label: 'Add environment',
              onPressed: () => openPage<void>(context, AddEnvironmentScreen(system: system)),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () async {
          if (canAdd) await _snapshot();
          await refreshGet(ref, system, '/endpoints', environmentsQuery);
        },
        child: ListView(
          padding: pagePadding,
          children: [
            if (all.isEmpty)
              EmptyState(
                icon: Ic.container,
                title: 'No environments',
                message: canAdd
                    ? 'Add the Docker, Swarm, Podman or Kubernetes hosts this Portainer should manage'
                    : 'An administrator hasn’t given your account an environment yet',
              ),
            if (all.isNotEmpty)
              Center(
                child: DrawingView(
                  RackDrawing([for (final e in all.take(RackDrawing.cap)) environmentFigures(e)]),
                  maxWidth: 280,
                  picked: _picked,
                  onPick: (i) => _picked == i ? openEnvironment(context, system, all[i]) : setState(() => _picked = i),
                ),
              ),
            if (down.isNotEmpty)
              InlineNotice(
                down.length == 1 ? '${down.first.name} is down' : 'Down: ${down.map((e) => e.name).join(', ')}',
                tone: NoticeTone.danger,
                margin: const EdgeInsets.only(top: Space.x2, bottom: Space.x2),
              ),
            if (all.length > 5)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.x2),
                child: ListFilterField(hint: 'Find an environment', onChanged: (v) => setState(() => _filter = v)),
              ),
            if (all.length > 2 && chips.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (_, c, n) in chips)
                      Padding(
                        padding: const EdgeInsets.only(right: Space.x2),
                        child: FilterChip(
                          showCheckmark: false,
                          label: Text('$c $n'),
                          selected: _only.contains(c),
                          onSelected: (on) => setState(() => on ? _only.add(c) : _only.remove(c)),
                        ),
                      ),
                  ],
                ),
              ),
            if (all.isNotEmpty && shown.isEmpty) const NoMatches(),
            for (final e in shown)
              Padding(
                padding: const EdgeInsets.only(top: Space.x2),
                child: _EnvTile(system: system, e: e, group: groupOf(e), tags: tagsOf(e)),
              ),
          ],
        ),
      ),
    );
  }

  static List<(String, int)> _counts(List<Env> all, List<String> Function(Env e) of) {
    final n = <String, int>{};
    for (final e in all) {
      for (final w in of(e)) {
        n[w] = (n[w] ?? 0) + 1;
      }
    }
    return [for (final e in n.entries) (e.key, e.value)]..sort((a, b) => a.$1.compareTo(b.$1));
  }

  /// Asks Portainer to look at every environment again. What the list says
  /// about containers is as old as the last look.
  Future<void> _snapshot() async {
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      await client.send('POST', '/endpoints/snapshot', timeout: const Duration(seconds: 60));
    } catch (_) {
      // The list says itself which environment can't be reached.
    }
  }
}

class _EnvTile extends StatelessWidget {
  const _EnvTile({required this.system, required this.e, this.group, this.tags = const []});

  final String system;
  final Env e;
  final String? group;
  final List<String> tags;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, s = e.snapshot;
    final (words, tone) = e.state;
    final all = s.integer('ContainerCount', s.integer('RunningContainerCount') + s.integer('StoppedContainerCount'));
    final sick = s.integer('UnhealthyContainerCount');
    final use = s.obj('PerformanceMetrics');
    return Panel(
      onTap: () => openEnvironment(context, system, e),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(e.icon, size: 18, color: p.textSecondary),
              const SizedBox(width: Space.x3),
              Expanded(
                child: Text(
                  e.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              StatusLabel('', dense: true, text: words, tone: tone),
            ],
          ),
          const SizedBox(height: Space.x1),
          Text(
            dots([
              e.kind,
              if (e.isDocker && all > 0) '${s.integer('RunningContainerCount')} of $all containers running',
              if (e.isKube && s.has('TotalPodCount')) '${s.integer('TotalPodCount')} pods',
              if (s.integer('StackCount') > 0) many(s.integer('StackCount'), 'stack'),
              if (s.integer('NodeCount') > 1) '${s.integer('NodeCount')} nodes',
              if (s.integer('TotalCPU') > 0) many(s.integer('TotalCPU'), 'CPU'),
              if (s.number('TotalMemory') > 0) Fmt.bytes(s.number('TotalMemory')),
            ]),
            style: context.text.bodySmall!.copyWith(color: p.textSecondary),
          ),
          if (group != null || tags.isNotEmpty || e.isAgent || (s.str('DockerVersion').isNotEmpty))
            Text(
              dots([
                group ?? '',
                for (final t in tags) '#$t',
                if (e.isKube) s.str('KubernetesVersion') else s.str('DockerVersion'),
                if (e.j.obj('Agent').str('Version').isNotEmpty) 'agent ${e.j.obj('Agent').str('Version')}',
                if (e.isEdge && e.j.integer('LastCheckInDate') > 0)
                  'called in ${Fmt.ago(e.j.integer('LastCheckInDate') * 1000)}',
              ]),
              style: context.text.bodySmall!.copyWith(color: p.textMuted),
            ),
          if (sick > 0)
            Text(many(sick, 'unhealthy container'), style: context.text.bodySmall!.copyWith(color: p.tones.danger)),
          if (use.number('CPUUsage') > 0) ...[
            const SizedBox(height: Space.x3),
            MetricBar(label: 'CPU', percent: use.number('CPUUsage'), metric: Metric.cpu),
            const SizedBox(height: Space.x2),
            MetricBar(label: 'Memory', percent: use.number('MemoryUsage'), metric: Metric.memory),
          ],
        ],
      ),
    );
  }
}
