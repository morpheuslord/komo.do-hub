import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/widgets/status.dart';
import '../areas/api_browser.dart';
import '../areas/area.dart';
import '../proxmox/drives.dart';
import '../proxmox/host_areas.dart';
import '../proxmox/proxmox_client.dart';
import '../proxmox/shared_areas.dart';
import '../proxmox/words.dart';
import '../ui/notes_screen.dart';
import 'bulk_screen.dart';
import 'ceph_areas.dart';
import 'guest_areas.dart';

const _n = '/nodes/{node}';

final _nodeFirewall = <Entry>[
  firewallRules('$_n/firewall/rules'),
  const Area(
    'Firewall options',
    Ic.settings2,
    '$_n/firewall/options',
    single: true,
    note: 'They count once the firewall of the datacenter is on',
  ),
];

final _hardware = <Entry>[
  Area(
    'PCI devices',
    Ic.cpu,
    '$_n/hardware/pci',
    query: const {'pci-class-blacklist': ''},
    reads: false,
    name: (j) => '${j.str('id')} ${j.str('device_name')}',
    line: (j) => dots([
      j.str('vendor_name'),
      if (j.integer('iommugroup', -1) >= 0) 'IOMMU group ${j.integer('iommugroup')}',
      if (flag(j, 'mdev')) 'can be shared',
    ]),
  ),
  Area(
    'USB devices',
    Ic.usb,
    '$_n/hardware/usb',
    reads: false,
    name: (j) => j.str('product', 'Port ${j.str('usbpath')}'),
    line: (j) => dots([j.str('manufacturer'), '${j.str('vendid')}:${j.str('prodid')}', 'bus ${j.str('busnum')}']),
    order: (a, b) => a.integer('class') == 9 ? 1 : (b.integer('class') == 9 ? -1 : 0),
  ),
];

final _san = <Entry>[
  Area(
    'Network drives',
    Ic.databaseZap,
    '$_n/san/luns',
    name: (j) => j.str('name', j.str('wwid')),
    line: (j) => dots([
      j.str('state'),
      j.str('transport'),
      Fmt.bytes(j.number('size')),
      if (j.str('usage') != 'unused') j.str('usage'),
    ]),
    empty: 'No drives over iSCSI, Fibre Channel or NVMe',
    steps: [
      AreaStep(
        'Wipe',
        Ic.eraser,
        'PUT',
        '$_n/disks/wipedisk',
        values: (j) => {'disk': j.str('by-id', j.str('devpath'))},
        when: (j) => j.str('usage') != 'lvm',
        confirm: (_) => 'Everything on it is lost, for every server that uses it. Make sure no other one does',
        destructive: true,
        typed: true,
      ),
    ],
  ),
  const Area('iSCSI', Ic.network, '$_n/san/iscsi/status', single: true, edits: false),
  Area('iSCSI targets', Ic.target, '$_n/san/iscsi/target', name: (j) => j.str('target'), empty: 'No targets'),
  const Area('NVMe over Fabrics', Ic.network, '$_n/san/nvmeof/status', single: true, edits: false),
  Area(
    'NVMe controllers',
    Ic.cable,
    '$_n/san/nvmeof/controller',
    item: '$_n/san/nvmeof/controller/{controller}',
    empty: 'No controllers',
    line: (j) => dots([j.str('state'), j.str('subsysnqn')]),
    deleteText: (_) => 'Storage that is in use over it stops at once',
    typedDelete: true,
  ),
];

/// Everything a node has beside its guests and storages, in the order of the
/// web page.
final nodeGroups = <(String, List<Entry>)>[
  (
    'This node',
    [
      PageEntry(
        'Notes',
        Ic.notebookPen,
        (s, p) => NotesScreen(system: s, path: '/nodes/${p['node']}/config'),
        reads: '$_n/config',
      ),
      PageEntry(
        'Drives',
        Ic.hardDrive,
        (s, p) => DrivesScreen(system: s, node: p['node']!, product: ProxmoxProduct.pve),
        reads: '$_n/disks/list',
        subtitle: 'Health, wear, LVM, ZFS and directories',
      ),
      PageEntry(
        'Bulk actions',
        Ic.layers,
        (s, p) => BulkScreen(system: s, node: p['node']),
        subtitle: 'Start, shut down, suspend or migrate many guests',
      ),
      Area(
        'Replication',
        Ic.copy,
        '$_n/replication',
        item: '$_n/replication/{id}',
        subtitle: 'Copies of guests on other nodes',
        reads: false,
        edits: false,
        deletes: false,
        name: (j) => 'Guest ${j.str('guest')} to ${j.str('target')}',
        line: (j) => dots([
          j.str('schedule'),
          'last ${when(j, 'last_sync')}',
          if (j.has('next_sync')) 'next ${next(j, 'next_sync')}',
        ]),
        state: replicationState,
        steps: replicationSteps,
        children: replicationChildren,
        empty: 'No replication from this node',
      ),
    ],
  ),
  ...hostGroups(ProxmoxProduct.pve),
  ('Firewall', _nodeFirewall),
  ('Ceph', cephNodeEntries),
  ('Devices', _hardware),
  ('Storage network', _san),
  (
    'Everything else',
    [PageEntry('All functions', Ic.braces, (s, p) => ApiBrowserScreen(system: s, place: p, below: _n))],
  ),
];

(String, Tone)? replicationState(J j) => j.str('error').isNotEmpty || j.integer('fail_count') > 0
    ? ('Failed', Tone.danger)
    : flag(j, 'disable')
    ? ('Off', Tone.idle)
    : ('OK', Tone.success);
