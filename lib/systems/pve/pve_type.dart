import 'package:flutter/widgets.dart';

import '../../core/util/json.dart';
import '../../ui/drawings/systems.dart';
import '../../ui/icons.dart';
import '../core/system_client.dart';
import '../core/system_type.dart';
import '../proxmox/proxmox_client.dart';
import '../proxmox/proxmox_type.dart';
import 'models.dart';
import 'pve_home.dart';

class PveType extends ProxmoxType {
  const PveType();

  @override
  ProxmoxProduct get product => ProxmoxProduct.pve;

  @override
  String get summary => 'Virtual machines and containers';

  @override
  MarkShape get mark => MarkShape.machine;

  @override
  IconData get icon => Ic.boxes;

  @override
  int get defaultPort => 8006;

  @override
  String get example => 'https://pve.example.com:8006';

  @override
  Future<SystemHealth> health(SystemClient client) async {
    final all = ClusterResources(await client.get('/cluster/resources'));
    final status = jList(await client.get('/cluster/status'));
    final cluster = status.where((j) => j.str('type') == 'cluster').firstOrNull;
    final online = all.nodes.where((n) => n.online).toList();
    final lost = all.nodes.where((n) => !n.online && n.known).toList();
    final guests = all.guests.where((g) => !g.template).toList();
    final running = guests.where((g) => g.running).length;
    final storages = all.distinctStorages.where((s) => s.ok).toList();
    double sum(Iterable<double> v) => v.fold(0, (a, b) => a + b);
    double? share(double part, double whole) => whole <= 0 ? null : part / whole * 100;
    final cores = sum(online.map((n) => n.cores.toDouble()));
    return SystemHealth(
      summary: [
        if (all.nodes.length != 1) '${online.length} of ${all.nodes.length} nodes',
        '$running of ${guests.length} guests running',
      ].join(', '),
      version: await client.version(),
      cpu: cores <= 0 ? null : sum(online.map((n) => n.cpu * n.cores)) / cores,
      memory: share(sum(online.map((n) => n.j.number('mem'))), sum(online.map((n) => n.j.number('maxmem')))),
      disk: share(sum(storages.map((s) => s.used)), sum(storages.map((s) => s.total))),
      offline: lost.length,
      problems: [
        for (final n in lost) '${n.name} can’t be reached',
        if (cluster != null && cluster.integer('quorate') != 1) 'The cluster has no majority',
        for (final s in all.distinctStorages)
          if (!s.ok) 'Storage ${s.name} is out of reach',
        for (final g in guests)
          if (g.hastate == 'error') 'High availability gave up on ${g.name}',
      ],
    );
  }

  @override
  Widget home(String systemId) => PveHome(system: systemId);
}
