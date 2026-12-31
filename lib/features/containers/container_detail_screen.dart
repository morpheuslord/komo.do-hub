import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/sockets.dart';
import '../../core/models/resources.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../core/util/redact.dart';
import '../../router.dart';
import '../../state/actions.dart';
import '../../state/data.dart';
import '../../state/session.dart';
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
import '../logs/log_screen.dart';
import '../stacks/stack_detail_screen.dart';

// ---------------------------------------------------------------------------
// Pieces shared by the container, deployment and stack screens.
// ---------------------------------------------------------------------------

/// Reads Docker's percent strings like "1.23%" as a number.
double parsePercent(String raw) => double.tryParse(raw.replaceAll('%', '').trim()) ?? 0;

/// The state to show for a container: `unhealthy` wins over `running`.
String containerState(ContainerItem c) => c.health == 'unhealthy' ? 'unhealthy' : c.state;

/// Whether the server lets people open shells in its containers.
bool containerTerminalsAllowed(ResourceItem? server) =>
    server == null ||
    !(server.info.boolean('container_terminals_disabled') || server.info.boolean('terminals_disabled'));

/// CPU and memory as bars, then network, disk and process figures, from
/// Docker's `ContainerStats` strings.
class ContainerStatsPanel extends StatelessWidget {
  const ContainerStatsPanel({super.key, required this.stats});

  final J stats;

  @override
  Widget build(BuildContext context) {
    final mem = stats.str('mem_usage').replaceAll(' / ', ' of ');
    final rows = [
      ('Network I/O', stats.str('net_io')),
      ('Block I/O', stats.str('block_io')),
      ('Processes', stats.str('pids')),
    ].where((r) => r.$2.isNotEmpty).toList();
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(Space.x4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MetricBar(label: 'CPU', percent: parsePercent(stats.str('cpu_perc')), icon: Ic.cpu, metric: Metric.cpu),
                const SizedBox(height: Space.x3),
                MetricBar(
                  label: 'Memory',
                  percent: parsePercent(stats.str('mem_perc')),
                  icon: Ic.memoryStick,
                  metric: Metric.memory,
                  detail: mem.isEmpty ? null : mem,
                ),
              ],
            ),
          ),
          for (final (k, v) in rows) ...[const Divider(indent: Space.x4), KeyValueRow(k, v, mono: true)],
        ],
      ),
    );
  }
}

/// A container on its stand, for the container and deployment screens: its
/// state, usage, published ports and volumes.
class ContainerScene extends StatelessWidget {
  const ContainerScene({super.key, required this.name, required this.look, this.container, this.stats});

  final String name;
  final Look look;
  final ContainerItem? container;
  final J? stats;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    double? usage(String key) {
      if (s == null || !s.has(key)) return null;
      final v = parsePercent(s.str(key));
      return v.isFinite ? v.clamp(0, 100).toDouble() : null;
    }

    final ports = {for (final p in container?.ports ?? const <PortMapping>[]) ?p.publicPort};
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
      child: DrawingView(
        DeploymentDrawing(
          name: name,
          look: look,
          cpu: usage('cpu_perc'),
          memory: usage('mem_perc'),
          ports: ports.length,
          volumes: container?.volumes.length ?? 0,
        ),
        maxHeight: 240,
      ),
    );
  }
}

/// Rows in a hairline panel, divided by hairlines.
class FactsPanel extends StatelessWidget {
  const FactsPanel({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.x4),
      child: Panel(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, c) in children.indexed) ...[if (i > 0) const Divider(indent: Space.x4), c],
          ],
        ),
      ),
    );
  }
}

/// A label and a value that opens another screen.
class LinkRow extends StatelessWidget {
  const LinkRow(this.label, this.value, {super.key, required this.onTap, this.mono = false});

  final String label;
  final String value;
  final VoidCallback onTap;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x3, Space.x3),
          child: Row(
            children: [
              SizedBox(
                width: 112,
                child: Text(label, style: context.text.bodyMedium!.copyWith(color: p.textSecondary)),
              ),
              const SizedBox(width: Space.x3),
              Expanded(
                child: Text(
                  value,
                  style: mono ? monoStyle(context, size: 12.5) : context.text.bodyMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(Ic.chevronRight, size: 18, color: p.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// One mono value per row with a copy button, for ports, networks and
/// volumes.
class CopyRow extends StatelessWidget {
  const CopyRow(this.value, {super.key, required this.what, this.copyValue});

  final String value;
  final String what;

  /// What goes to the clipboard, when it differs from what is shown.
  final String? copyValue;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(left: Space.x4),
      child: Row(
        children: [
          Expanded(child: Text(value, style: monoStyle(context, size: 12.5))),
          IconButton(
            tooltip: 'Copy $what',
            onPressed: () => copyToClipboard(context, copyValue ?? value, what: what),
            icon: Icon(Ic.copy, size: 16, color: p.textMuted),
          ),
        ],
      ),
    );
  }
}

/// Ports, networks and volumes of a container, each as its own group.
/// Groups with nothing in them are left out.
class ContainerWiring extends StatelessWidget {
  const ContainerWiring({super.key, required this.container});

  final ContainerItem container;

  @override
  Widget build(BuildContext context) {
    final ports = container.ports;
    final networks = container.networks;
    final volumes = container.volumes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (ports.isNotEmpty) ...[
          SectionHeader('Ports (${ports.length})'),
          FactsPanel(
            children: [
              for (final port in ports)
                CopyRow(
                  port.label,
                  what: 'Port',
                  copyValue: port.publicPort != null ? '${port.publicPort}' : '${port.privatePort ?? ''}',
                ),
            ],
          ),
        ],
        if (networks.isNotEmpty) ...[
          SectionHeader('Networks (${networks.length})'),
          FactsPanel(children: [for (final n in networks) CopyRow(n, what: 'Network')]),
        ],
        if (volumes.isNotEmpty) ...[
          SectionHeader('Volumes (${volumes.length})'),
          FactsPanel(children: [for (final v in volumes) CopyRow(v, what: 'Volume')]),
        ],
      ],
    );
  }
}

/// A row of outlined buttons for screens a resource opens, like its logs.
class ToolButtons extends StatelessWidget {
  const ToolButtons({super.key, required this.items});

  final List<(String, IconData, VoidCallback)> items;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: Space.x2,
      runSpacing: Space.x2,
      children: [
        for (final (label, icon, onTap) in items)
          OutlinedButton.icon(onPressed: onTap, icon: Icon(icon, size: 16), label: Text(label)),
      ],
    );
  }
}

int? _createdMs(int? created) {
  if (created == null || created <= 0) return null;
  // Docker reports seconds; some versions of Komodo pass milliseconds.
  return created < 100000000000 ? created * 1000 : created;
}

// ---------------------------------------------------------------------------
// The container screen.
// ---------------------------------------------------------------------------

/// One docker container on one server: its state, live usage, what it is
/// wired to, and the steps that act on it.
class ContainerDetailScreen extends ConsumerWidget {
  const ContainerDetailScreen({super.key, required this.serverId, required this.name});

  final String serverId;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = Query('ListContainers', {'server': serverId});
    final value = ref.watch(queryProvider(q));
    final server = ref.watch(resourcesProvider(ResourceKind.server)).value?.where((s) => s.id == serverId).firstOrNull;
    final container = jList(value.value).map(ContainerItem.new).where((c) => c.name == name).firstOrNull;
    Future<void> refresh() => ref.read(queryProvider(q).notifier).refresh();

    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [if (container != null) _ContainerMenu(serverId: serverId, container: container)],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: AsyncBody(
          value: value,
          onRetry: refresh,
          builder: (context, _, notice) {
            if (container == null) {
              return CustomScrollView(
                slivers: [
                  if (notice != null) SliverToBoxAdapter(child: notice),
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Ic.container,
                      title: 'Container not found',
                      message: 'It may have been removed from ${server?.name ?? 'the server'}',
                    ),
                  ),
                ],
              );
            }
            final c = container;
            final running = c.state == 'running';
            final hasStats = c.stats.has('cpu_perc') || c.stats.has('mem_perc');
            return ListView(
              padding: const EdgeInsets.only(bottom: Space.x10),
              children: [
                ?notice,
                _Header(container: c, serverName: server?.name),
                ContainerScene(
                  name: c.name,
                  look: lookOf(containerState(c)),
                  container: c,
                  stats: running && hasStats ? c.stats : null,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.x4, Space.x4, Space.x4, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Steps(serverId: serverId, container: c),
                      const SizedBox(height: Space.x2),
                      ToolButtons(
                        items: [
                          (
                            'Logs',
                            Ic.scrollText,
                            () => context.push(
                              Routes.logs,
                              extra: ContainerLog(server: serverId, container: c.name),
                            ),
                          ),
                          if (running && containerTerminalsAllowed(server))
                            (
                              'Terminal',
                              Ic.terminal,
                              () => context.push(Routes.terminal, extra: ContainerTerminal(serverId, c.name)),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (running && hasStats) ...[
                  const SectionHeader('Now'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.x4),
                    child: ContainerStatsPanel(stats: c.stats),
                  ),
                ],
                const SectionHeader('Details'),
                FactsPanel(
                  children: [
                    KeyValueRow('Image', c.image, mono: true, copyable: true),
                    if (c.id != null)
                      KeyValueRow(
                        'Id',
                        c.id!,
                        copyable: true,
                        valueWidget: Text(Fmt.shortId(c.id!), style: monoStyle(context, size: 12.5)),
                      ),
                    if (_createdMs(c.created) != null) KeyValueRow('Created', Fmt.dateTime(_createdMs(c.created))),
                    if (c.health != null) KeyValueRow('Health', Fmt.state(c.health!)),
                    if (c.composeProject != null) KeyValueRow('Compose project', c.composeProject!, mono: true),
                    if (c.json.strOrNull('network_mode') != null)
                      KeyValueRow('Network mode', c.json.str('network_mode'), mono: true),
                    LinkRow('Server', server?.name ?? serverId, onTap: () => context.push(Routes.server(serverId))),
                  ],
                ),
                ContainerWiring(container: c),
                if (c.labels.isNotEmpty) _Labels(labels: c.labels),
                const SectionHeader('Inspect'),
                FactsPanel(
                  children: [
                    ListTile(
                      leading: const Icon(Ic.braces, size: 18),
                      title: const Text('Inspect'),
                      subtitle: const Text('Docker’s full description of the container, as JSON'),
                      trailing: Icon(Ic.chevronRight, size: 18, color: context.palette.textMuted),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _InspectPage(serverId: serverId, name: c.name),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.container, this.serverName});

  final ContainerItem container;
  final String? serverName;

  @override
  Widget build(BuildContext context) {
    final c = container;
    final facts = [?c.status, ?serverName];
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusLabel(containerState(c)),
          if (facts.isNotEmpty) ...[
            const SizedBox(height: Space.x2),
            Text(facts.join(' · '), style: context.text.bodySmall),
          ],
          const SizedBox(height: Space.x1),
          Text(c.image, style: monoStyle(context, size: 12, color: context.palette.textMuted)),
        ],
      ),
    );
  }
}

Map<String, dynamic> _params(String serverId, String name) => {'server': serverId, 'container': name};

class _Steps extends StatelessWidget {
  const _Steps({required this.serverId, required this.container});

  final String serverId;
  final ContainerItem container;

  @override
  Widget build(BuildContext context) {
    final n = container.name;
    final p = _params(serverId, n);
    final restart = ExecutionItem(
      Execution(
        type: 'RestartContainer',
        params: p,
        label: 'Restart $n',
        confirm: '$n restarts and is briefly unavailable',
      ),
      Ic.rotateCw,
      primary: true,
    );
    final stop = ExecutionItem(
      Execution(
        type: 'StopContainer',
        params: p,
        label: 'Stop $n',
        confirm: '$n stops until you start it again',
        destructive: true,
      ),
      Ic.square,
    );
    final start = ExecutionItem(
      Execution(type: 'StartContainer', params: p, label: 'Start $n'),
      Ic.play,
      primary: true,
    );
    final unpause = ExecutionItem(
      Execution(type: 'UnpauseContainer', params: p, label: 'Unpause $n'),
      Ic.play,
      primary: true,
    );
    final items = switch (container.state) {
      'running' || 'restarting' => [restart, stop],
      'paused' => [unpause, stop],
      _ => [start, ExecutionItem(restart.execution, Ic.rotateCw)],
    };
    return ExecutionBar(items: items);
  }
}

class _ContainerMenu extends StatelessWidget {
  const _ContainerMenu({required this.serverId, required this.container});

  final String serverId;
  final ContainerItem container;

  @override
  Widget build(BuildContext context) {
    final n = container.name;
    final p = _params(serverId, n);
    final state = container.state;
    return StepsMenu(
      items: [
        if (state == 'running')
          (
            'Pause',
            Ic.pause,
            Execution(type: 'PauseContainer', params: p, label: 'Pause $n', confirm: '$n pauses until you unpause it'),
          ),
        if (state == 'paused')
          ('Unpause', Ic.play, Execution(type: 'UnpauseContainer', params: p, label: 'Unpause $n')),
        if (state != 'running' && state != 'paused')
          ('Start', Ic.play, Execution(type: 'StartContainer', params: p, label: 'Start $n')),
        (
          'Destroy',
          Ic.trash2,
          Execution(
            type: 'DestroyContainer',
            params: p,
            label: 'Destroy $n',
            confirm:
                'Stops $n and removes it from the server. Anything written inside the container is lost; '
                'named volumes stay. This can’t be undone',
            destructive: true,
            typeToConfirm: n,
          ),
        ),
      ],
    );
  }
}

class _Labels extends StatelessWidget {
  const _Labels({required this.labels});

  final Map<String, String> labels;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final keys = labels.keys.toList()..sort();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x6, Space.x4, 0),
      child: Panel(
        padding: EdgeInsets.zero,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: const EdgeInsets.symmetric(horizontal: Space.x4),
            childrenPadding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x4),
            iconColor: p.textSecondary,
            collapsedIconColor: p.textSecondary,
            title: Text('Labels (${labels.length})', style: context.text.titleSmall),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SelectionArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final k in keys)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.x2),
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: k,
                                style: monoStyle(context, size: 12, color: p.textSecondary),
                              ),
                              TextSpan(
                                text: '=',
                                style: monoStyle(context, size: 12, color: p.textMuted),
                              ),
                              TextSpan(text: labels[k], style: monoStyle(context, size: 12)),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The `docker inspect` JSON of a container, loaded only when opened.
class _InspectPage extends ConsumerStatefulWidget {
  const _InspectPage({required this.serverId, required this.name});

  final String serverId;
  final String name;

  @override
  ConsumerState<_InspectPage> createState() => _InspectPageState();
}

class _InspectPageState extends ConsumerState<_InspectPage> {
  bool _loading = true;
  Object? _error;
  Object? _raw;
  bool _showSecrets = false;
  String? _text;
  List<String> _lines = const [];

  void _render() {
    final text = const JsonEncoder.withIndent('  ').convert(_showSecrets ? _raw : redactInspect(_raw));
    _text = text;
    _lines = text.split('\n');
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await ref.read(clientProvider).read('InspectContainer', {
        'server': widget.serverId,
        'container': widget.name,
      });
      if (!mounted) return;
      setState(() {
        _raw = raw;
        _render();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = _text;
    return Scaffold(
      appBar: AppBar(
        title: Text('Inspect ${widget.name}'),
        actions: [
          IconButton(
            tooltip: _showSecrets ? 'Hide secrets' : 'Show secrets',
            onPressed: text == null
                ? null
                : () => setState(() {
                    _showSecrets = !_showSecrets;
                    _render();
                  }),
            icon: Icon(_showSecrets ? Ic.eyeOff : Ic.eye, size: 20),
          ),
          IconButton(
            tooltip: 'Copy JSON',
            onPressed: text == null ? null : () => copyToClipboard(context, text, what: 'JSON', secret: _showSecrets),
            icon: const Icon(Ic.copy, size: 20),
          ),
          IconButton(tooltip: 'Reload', onPressed: _loading ? null : _load, icon: const Icon(Ic.rotateCw, size: 20)),
        ],
      ),
      body: switch ((_loading, _error, text)) {
        (true, _, null) => const Center(child: CircularProgressIndicator(strokeWidth: 1.5)),
        (_, final Object e, null) => ErrorView(e, onRetry: _load),
        _ => Column(
          children: [
            if (_error != null) InlineNotice('Couldn’t reload: ${describeError(_error!).$1}'),
            Expanded(
              child: SelectionArea(
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x10),
                  itemCount: _lines.length,
                  itemBuilder: (context, i) => Text(_lines[i], style: monoStyle(context, size: 12)),
                ),
              ),
            ),
          ],
        ),
      },
    );
  }
}
