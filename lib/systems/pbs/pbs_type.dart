import 'package:flutter/widgets.dart';

import '../../core/util/json.dart';
import '../../ui/drawings/systems.dart';
import '../../ui/icons.dart';
import '../core/system_client.dart';
import '../core/system_type.dart';
import '../proxmox/proxmox_client.dart';
import '../proxmox/proxmox_type.dart';
import 'models.dart';
import 'pbs_home.dart';

class PbsType extends ProxmoxType {
  const PbsType();

  @override
  ProxmoxProduct get product => ProxmoxProduct.pbs;

  @override
  String get shortName => 'Backup';

  @override
  String get summary => 'Backups, datastores and tape';

  @override
  MarkShape get mark => MarkShape.store;

  @override
  IconData get icon => Ic.archive;

  @override
  int get defaultPort => 8007;

  @override
  String get example => 'https://pbs.example.com:8007';

  @override
  Future<SystemHealth> health(SystemClient client) async {
    final stores = [for (final j in jList(await client.get('/status/datastore-usage'))) Datastore(j)];
    // An account for backups only may not see the machine.
    final host = J.of(await client.get('/nodes/localhost/status').onError((_, _) => null));
    final there = stores.where((d) => !d.away && d.percent != null);
    final size = there.fold<double>(0, (a, d) => a + d.size), used = there.fold<double>(0, (a, d) => a + d.used);
    double? part(J j) => j.number('total') <= 0 ? null : j.number('used') / j.number('total') * 100;
    return SystemHealth(
      summary: stores.length == 1 ? '1 datastore' : '${stores.length} datastores',
      version: await client.version(),
      cpu: host.has('cpu') ? host.number('cpu') * 100 : null,
      memory: part(host.obj('memory')),
      disk: size <= 0 ? null : used / size * 100,
      problems: [
        for (final d in stores) ...[
          if (d.error.isNotEmpty && !d.away) '${d.name}: ${d.error}',
          if (d.broken > 0) '${d.name} has damaged data',
          if ((d.percent ?? 0) >= 95) '${d.name} is almost full',
        ],
      ],
    );
  }

  @override
  Widget home(String systemId) => PbsHome(system: systemId);
}
