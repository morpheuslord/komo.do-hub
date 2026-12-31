import 'package:flutter/widgets.dart';

import '../../core/util/json.dart';
import '../../ui/drawings/systems.dart';
import '../../ui/icons.dart';
import '../core/system_client.dart';
import '../core/system_type.dart';
import '../proxmox/proxmox_client.dart';
import '../proxmox/proxmox_type.dart';
import 'pdm_home.dart';

class PdmType extends ProxmoxType {
  const PdmType();

  @override
  ProxmoxProduct get product => ProxmoxProduct.pdm;

  @override
  String get shortName => 'Datacenter';

  @override
  String get summary => 'Many Proxmox servers and clusters';

  @override
  MarkShape get mark => MarkShape.sites;

  @override
  IconData get icon => Ic.building2;

  @override
  int get defaultPort => 8443;

  @override
  String get example => 'https://pdm.example.com:8443';

  @override
  Future<SystemHealth> health(SystemClient client) async {
    final s = J.of(await client.get('/resources/status', query: {'max-age': 60}));
    final vms = s.obj('qemu'), cts = s.obj('lxc');
    final cpu = s.obj('pve_cpu_stats'), memory = s.obj('pve_memory_stats'), disk = s.obj('pve_storage_stats');
    double? part(J j, String whole) => j.number(whole) <= 0 ? null : j.number('used') / j.number(whole) * 100;
    final remotes = s.integer('remotes') + s.integer('failed_remotes');
    final guests = [
      for (final k in const ['running', 'stopped', 'unknown']) vms.integer(k) + cts.integer(k),
    ].fold(0, (a, b) => a + b);
    return SystemHealth(
      summary: '${remotes == 1 ? '1 server' : '$remotes servers'}, $guests guests',
      version: await client.version(),
      cpu: part(cpu, 'max'),
      memory: part(memory, 'total'),
      disk: part(disk, 'total'),
      problems: [
        for (final f in s.objs('failed_remotes_list')) '${f.str('name')} can’t be reached',
        if (s.obj('pve_nodes').integer('offline') > 0) '${s.obj('pve_nodes').integer('offline')} nodes offline',
        if (s.obj('pbs_nodes').integer('offline') > 0)
          '${s.obj('pbs_nodes').integer('offline')} backup servers offline',
      ],
    );
  }

  @override
  Widget home(String systemId) => PdmHome(system: systemId);
}
