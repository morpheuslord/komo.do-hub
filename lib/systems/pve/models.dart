import '../../core/util/json.dart';
import '../../ui/drawings/containers.dart';
import '../../ui/widgets/status.dart';

/// A virtual machine or container as the cluster lists it.
class Guest {
  const Guest(this.j);
  final J j;

  int get vmid => j.integer('vmid');
  String get node => j.str('node');

  /// `qemu` or `lxc`, as in its path.
  String get kind => j.str('type', 'qemu');
  bool get isVm => kind == 'qemu';
  String get name => j.str('name', '$vmid');
  String get status => j.str('status', 'unknown');
  bool get running => status == 'running';
  bool get template => j.integer('template') == 1 || j.boolean('template');
  String get lock => j.str('lock');
  String get pool => j.str('pool');
  String get hastate => j.str('hastate');
  List<String> get tags {
    final v = j['tags'];
    if (v is List) return [for (final t in v) '$t'];
    return '${v ?? ''}'.split(RegExp('[;, ]+')).where((t) => t.isNotEmpty).toList();
  }

  double get cpu => j.number('cpu') * 100;
  double get memory => j.number('maxmem') <= 0 ? 0 : j.number('mem') / j.number('maxmem') * 100;
  double get disk => j.number('maxdisk') <= 0 ? 0 : j.number('disk') / j.number('maxdisk') * 100;

  String get path => '/nodes/$node/$kind/$vmid';

  /// [path] with its variables, and what fills them.
  String get base => '/nodes/{node}/$kind/{vmid}';
  Map<String, String> get place => {'node': node, 'vmid': '$vmid', 'kind': kind};

  /// Set where another server is asked for it, as Datacenter Manager does.
  String? get remote => null;
  String get what => isVm ? 'VM' : 'Container';

  /// Grey for what is off: Proxmox knows nothing about why. Red only when
  /// it can't be reached or high availability gave up on it.
  Look get look => switch (status) {
    _ when hastate == 'error' => Look.unhealthy,
    'running' when lock == 'suspended' => Look.paused,
    'running' => Look.running,
    'paused' || 'suspended' || 'prelaunch' => Look.paused,
    'stopped' => lock.isNotEmpty && lock != 'suspended' ? Look.busy : Look.stopped,
    'unknown' => Look.lost,
    _ => Look.unknown,
  };

  Tone get tone => switch (status) {
    _ when hastate == 'error' => Tone.danger,
    'running' => Tone.success,
    'paused' || 'suspended' || 'prelaunch' => Tone.warning,
    'unknown' => Tone.danger,
    _ => Tone.idle,
  };

  String get words {
    if (template) return 'Template';
    final s = switch (status) {
      'running' => 'Running',
      'stopped' => lock == 'suspended' ? 'Hibernated' : 'Stopped',
      'paused' => 'Paused',
      'unknown' => 'Can’t be reached',
      final v => v,
    };
    return lock.isNotEmpty && lock != 'suspended' ? '$s, locked by $lock' : s;
  }
}

/// One storage on one node.
class StorageRow {
  const StorageRow(this.j);
  final J j;

  String get name => j.str('storage');
  String get node => j.str('node');
  String get type => j.str('plugintype', j.str('type'));
  bool get shared => j.integer('shared') == 1 || j.boolean('shared');
  bool get ok => j.str('status', 'available') == 'available' && j.integer('active', 1) != 0;
  double get used => j.number('disk', j.number('used'));
  double get total => j.number('maxdisk', j.number('total'));
  double get percent => total <= 0 ? 0 : used / total * 100;
  List<String> get content => j.str('content').split(',').where((c) => c.isNotEmpty).toList();
}

class NodeRow {
  const NodeRow(this.j);
  final J j;

  String get name => j.str('node', j.str('name'));
  bool get online => j.str('status', j.integer('online') == 1 ? 'online' : 'offline') == 'online';
  bool get known => j.str('status') != 'unknown';
  double get cpu => j.number('cpu') * 100;
  int get cores => j.integer('maxcpu');
  double get memory => j.number('maxmem') <= 0 ? 0 : j.number('mem') / j.number('maxmem') * 100;
  double get disk => j.number('maxdisk') <= 0 ? 0 : j.number('disk') / j.number('maxdisk') * 100;
}

/// The one list Proxmox VE's own interface is made from.
class ClusterResources {
  ClusterResources(Object? data) : all = jList(data);
  final List<J> all;

  late final guests = [
    for (final j in all)
      if (j.str('type') == 'qemu' || j.str('type') == 'lxc') Guest(j),
  ]..sort((a, b) => a.vmid.compareTo(b.vmid));

  late final nodes = [
    for (final j in all)
      if (j.str('type') == 'node') NodeRow(j),
  ]..sort((a, b) => a.name.compareTo(b.name));

  late final storages = [
    for (final j in all)
      if (j.str('type') == 'storage') StorageRow(j),
  ]..sort((a, b) => '${a.name} ${a.node}'.compareTo('${b.name} ${b.node}'));

  /// A shared storage counts once, whatever node reports it.
  List<StorageRow> get distinctStorages {
    final seen = <String>{};
    return [
      for (final s in storages)
        if (!s.shared || seen.add(s.name)) s,
    ];
  }

  List<Guest> guestsOn(String node) => [
    for (final g in guests)
      if (g.node == node) g,
  ];
}
