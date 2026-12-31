import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import 'charts.dart';
import 'drives.dart';
import 'proxmox_client.dart';
import 'words.dart';

/// The machine a Proxmox product runs on: how busy it is, what it is made
/// of, and its figures over time.
class HostOverview extends ConsumerWidget {
  const HostOverview({
    super.key,
    required this.system,
    required this.product,
    required this.node,
    required this.title,
    required this.power,
    required this.charts,
    this.base,
    this.place,
    this.apt,
  });

  final String system;
  final ProxmoxProduct product;
  final String node;
  final String title;
  final List<AreaStep> power;

  /// Where its figures over time are.
  final String charts;

  /// Where a machine is that another server is asked for, whose drives it
  /// doesn't show, and where its package updates are.
  final String? base;

  /// The variables of the paths of [power], when it isn't only the node.
  final Map<String, String>? place;
  final String? apt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '${base ?? '/nodes/$node'}/status';
    final place = this.place ?? {'node': node};
    final value = watchGet(ref, system, path);
    return SystemBody(
      system: system,
      value: value,
      onRetry: () => refreshGet(ref, system, path),
      builder: (context, data) {
        final s = J.of(data),
            mem = s.obj('memory'),
            root = s.obj(product == ProxmoxProduct.pve ? 'rootfs' : 'root'),
            swap = s.obj('swap'),
            cpu = s.obj('cpuinfo');
        double part(J j) => j.number('total') <= 0 ? 0 : j.number('used') / j.number('total') * 100;
        final drives = base != null || product == ProxmoxProduct.pdm
            ? const <Drive>[]
            : readDrives(watchGet(ref, system, '/nodes/$node/disks/list', const {'include-partitions': 1}).value);
        final failing = drives.where((d) => d.failing).toList();
        final waiting = jList(watchGet(ref, system, '${apt ?? '/nodes/$node'}/apt/update').value).length;
        final load = s.strs('loadavg');
        return RefreshIndicator(
          onRefresh: () => refreshGet(ref, system, path),
          child: ListView(
            padding: pagePadding,
            children: [
              Center(
                child: DrawingView(
                  ServerDrawing(
                    ServerFigures(
                      name: title,
                      cpu: s.number('cpu') * 100,
                      memory: part(mem),
                      disk: part(root),
                      disks: [part(root)],
                      traffic: true,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: Space.x3),
              for (final d in failing)
                InlineNotice(
                  'Drive ${d.path} says it is failing',
                  tone: NoticeTone.danger,
                  margin: const EdgeInsets.only(bottom: Space.x2),
                  action: TextButton(
                    onPressed: () => openPage<void>(
                      context,
                      DriveScreen(system: system, node: node, product: product, path: d.path),
                    ),
                    child: const Text('Show'),
                  ),
                ),
              if (power.isNotEmpty) StepBar(system: system, steps: power, place: place, item: const J({}), name: title),
              const SizedBox(height: Space.x4),
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    MetricBar(
                      label: 'CPU',
                      percent: s.number('cpu') * 100,
                      detail: many(cpu.integer('cpus'), 'CPU'),
                      metric: Metric.cpu,
                    ),
                    const SizedBox(height: Space.x3),
                    MetricBar(
                      label: 'Memory',
                      percent: part(mem),
                      detail: '${Fmt.bytes(mem.number('used'))} of ${Fmt.bytes(mem.number('total'))}',
                      metric: Metric.memory,
                    ),
                    const SizedBox(height: Space.x3),
                    MetricBar(
                      label: 'System drive',
                      percent: part(root),
                      detail: '${Fmt.bytes(root.number('used'))} of ${Fmt.bytes(root.number('total'))}',
                      metric: Metric.disk,
                    ),
                    if (swap.number('total') > 0) ...[
                      const SizedBox(height: Space.x3),
                      MetricBar(
                        label: 'Swap',
                        percent: part(swap),
                        detail: '${Fmt.bytes(swap.number('used'))} of ${Fmt.bytes(swap.number('total'))}',
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: Space.x3),
              FactsPanel([
                ('Up for', Fmt.duration(Duration(seconds: s.integer('uptime')))),
                ('Load', load.join(', ')),
                ('Waiting for drives', Fmt.percent(s.number('wait') * 100, decimals: 1)),
                ('Shared by KSM', s.obj('ksm').number('shared') > 0 ? Fmt.bytes(s.obj('ksm').number('shared')) : ''),
                (
                  'Processor',
                  dots([
                    cpu.str('model'),
                    '${cpu.integer('sockets')} ${cpu.integer('sockets') == 1 ? 'socket' : 'sockets'}',
                  ]),
                ),
                ('Kernel', s.obj('current-kernel').str('release', s.str('kversion'))),
                ('Starts with', s.obj('boot-info').str('mode').toUpperCase()),
                ('Version', s.str('pveversion', ref.watch(systemProfileProvider(system))?.lastVersion ?? '')),
                if (waiting > 0)
                  ('Updates', waiting == 1 ? '1 package can be updated' : '$waiting packages can be updated'),
              ]),
              const PageHeader('Over time'),
              RrdPanel(system: system, path: charts, charts: nodeCharts),
            ],
          ),
        );
      },
    );
  }
}
