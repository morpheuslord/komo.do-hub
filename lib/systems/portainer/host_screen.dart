import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/drives.dart';
import '../../ui/icons.dart';
import '../../ui/theme/tokens.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import 'models.dart';
import 'portainer_client.dart';

/// The machine and its engine, or with [node] one machine of a swarm.
class HostScreen extends ConsumerWidget {
  const HostScreen({super.key, required this.system, required this.env, this.node});

  final String system;
  final Env env;
  final String? node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = {if (node != null) PortainerClient.nodeKey: node};
    final path = env.docker('/info');
    final value = watchGet(ref, system, path, at);
    final v = J.of(watchGet(ref, system, env.docker('/version'), at).value);
    final use = J.of(watchGet(ref, system, env.docker('/system/df'), at).value);
    final parts = env.isAgent && env.j.obj('SecuritySettings').boolean('enableHostManagementFeatures')
        ? J.of(watchGet(ref, system, env.docker('/v2/host/info'), at).value)
        : const J({});
    final disks = parts.objs('PhysicalDisks').where((d) => d.number('Size') > 0).toList();
    final i = J.of(value.value), plugins = i.obj('Plugins');
    double sum(String key, String field) => use.objs(key).fold(0, (a, e) => a + _size(e, field));
    final layers = use.number('LayersSize'),
        volumes = use.objs('Volumes').fold<double>(0, (a, e) => a + e.obj('UsageData').number('Size').clamp(0, 1e18)),
        boxes = sum('Containers', 'SizeRw'),
        cache = sum('BuildCache', 'Size');
    return Scaffold(
      appBar: AppBar(title: Text(node ?? 'Host')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path, at),
        builder: (context, _) => ListView(
          padding: pagePadding,
          children: [
            FactsPanel([
              ('Name', i.str('Name')),
              ('System', i.str('OperatingSystem')),
              ('Kernel', i.str('KernelVersion')),
              ('Kind', dots([i.str('OSType'), i.str('Architecture')])),
              ('CPU', many(i.integer('NCPU'), 'core')),
              ('Memory', Fmt.bytes(i.number('MemTotal'))),
            ]),
            if (use.raw.isNotEmpty) ...[
              const PageHeader('What takes up its drive'),
              FactsPanel([
                ('Images', dots([Fmt.bytes(layers), many(use.objs('Images').length, 'image')])),
                ('Volumes', dots([Fmt.bytes(volumes), many(use.objs('Volumes').length, 'volume')])),
                ('Containers', dots([Fmt.bytes(boxes), many(use.objs('Containers').length, 'container')])),
                ('Build cache', Fmt.bytes(cache)),
              ]),
            ],
            const PageHeader('Engine'),
            FactsPanel(
              [
                ('Version', i.str('ServerVersion')),
                ('API', v.str('ApiVersion')),
                ('Folder', i.str('DockerRootDir')),
                ('Storage', i.str('Driver')),
                ('Log', i.str('LoggingDriver')),
                (
                  'Cgroups',
                  dots([i.str('CgroupDriver'), if (i.has('CgroupVersion')) 'version ${i.str('CgroupVersion')}']),
                ),
                ('Runtimes', i.obj('Runtimes').raw.keys.join(', ')),
                ('Volumes with', plugins.strs('Volume').join(', ')),
                ('Networks with', plugins.strs('Network').join(', ')),
                ('Log drivers', plugins.strs('Log').join(', ')),
                ('Security', i.strs('SecurityOptions').map((s) => s.replaceFirst('name=', '')).join(', ')),
                ('Live restore', i.boolean('LiveRestoreEnabled') ? 'Containers run on while the engine restarts' : ''),
              ],
              mono: const {'Folder'},
            ),
            if (disks.isNotEmpty) ...[
              const PageHeader('Drives'),
              Center(
                child: DrawingView(
                  DrivesDrawing([
                    for (final d in disks)
                      DriveFigure(
                        name: d.str('Vendor'),
                        state: DriveState.used,
                        size: Fmt.bytes(d.number('Size'), decimals: 0),
                      ),
                  ]),
                  maxWidth: 300,
                ),
              ),
              FactsPanel([for (final d in disks) (d.str('Vendor'), Fmt.bytes(d.number('Size')))]),
            ],
            if (parts.objs('PCIDevices').isNotEmpty) ...[
              const PageHeader('Devices'),
              FactsPanel([for (final d in parts.objs('PCIDevices')) (d.str('Vendor'), d.str('Name'))]),
            ],
            if (env.isAgent && !env.j.obj('SecuritySettings').boolean('enableHostManagementFeatures'))
              Padding(
                padding: const EdgeInsets.only(top: Space.x3),
                child: Text(
                  'Its drives, devices and files show once host management is on in the settings of the environment',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: Space.x4),
            LinkPanel([
              LinkRow(
                Ic.braces,
                'Everything the engine says',
                () => openPage<void>(context, JsonScreen(system: system, title: 'Engine', path: path, query: at)),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  static double _size(J e, String field) => e.number(field);
}
