import 'package:komodo_hub/systems/core/system_client.dart';
import 'package:komodo_hub/systems/proxmox/proxmox_client.dart';

import 'fake_system.dart';

/// Sample servers of each other system, for tests of whole screens and for
/// the pictures in the README and on the docs site. All names are made up.

const _gb = 1024 * 1024 * 1024;
final _now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

String _upid(String node, String kind, String id, int ago) =>
    'UPID:$node:0000067E:0001CC1F:${(_now - ago).toRadixString(16).toUpperCase()}:$kind:$id:root@pam:';

Map<String, Object?> _task(String node, String kind, String id, int ago, int took, [String status = 'OK']) => {
  'upid': _upid(node, kind, id, ago),
  'node': node,
  'type': kind,
  'id': id,
  'user': 'root@pam',
  'starttime': _now - ago,
  if (took > 0) 'endtime': _now - ago + took,
  if (took > 0) 'status': status,
};

Map<String, Object?> _guest(
  int id,
  String name,
  String node, {
  bool vm = true,
  bool on = true,
  double cpu = .1,
  int cores = 2,
  double mem = .4,
  int gb = 4,
  int disk = 32,
  String tags = '',
  int template = 0,
}) => {
  'id': '${vm ? 'qemu' : 'lxc'}/$id',
  'type': vm ? 'qemu' : 'lxc',
  'vmid': id,
  'name': name,
  'node': node,
  'status': on ? 'running' : 'stopped',
  'cpu': on ? cpu : 0,
  'maxcpu': cores,
  'mem': on ? mem * gb * _gb : 0,
  'maxmem': gb * _gb,
  'disk': vm ? 0 : disk * _gb * .4,
  'maxdisk': disk * _gb,
  'uptime': on ? 1123200 : 0,
  'netin': 82000000,
  'netout': 61000000,
  'template': template,
  if (tags.isNotEmpty) 'tags': tags,
};

Map<String, Object?> _node(String name, double cpu, double mem) => {
  'id': 'node/$name',
  'type': 'node',
  'node': name,
  'status': 'online',
  'cpu': cpu,
  'maxcpu': 16,
  'mem': mem * 64 * _gb,
  'maxmem': 64 * _gb,
  'disk': 21 * _gb,
  'maxdisk': 94 * _gb,
  'uptime': 3110400,
  'level': '',
};

Map<String, Object?> _store(String node, String name, String kind, double used, int gb, {int shared = 0}) => {
  'id': 'storage/$node/$name',
  'type': 'storage',
  'node': node,
  'storage': name,
  'plugintype': kind,
  'shared': shared,
  'status': 'available',
  'disk': used * gb * _gb,
  'maxdisk': gb * _gb,
  'content': kind == 'pbs' ? 'backup' : 'images,rootdir',
};

final pveAnswers = <String, Object?>{
  '/version': {'version': '9.1.2', 'release': '9.1'},
  '/access/permissions': {
    '/': {'Sys.Audit': 1, 'Sys.Modify': 1, 'VM.Audit': 1, 'VM.PowerMgmt': 1, 'VM.Console': 1, 'Datastore.Audit': 1},
  },
  '/cluster/status': [
    {'type': 'cluster', 'name': 'rack', 'quorate': 1, 'nodes': 2, 'version': 4},
    {'type': 'node', 'name': 'atlas', 'online': 1, 'local': 1, 'ip': '10.0.0.11'},
    {'type': 'node', 'name': 'borg', 'online': 1, 'local': 0, 'ip': '10.0.0.12'},
  ],
  '/cluster/resources': [
    _node('atlas', .31, .62),
    _node('borg', .12, .38),
    _guest(100, 'home-assistant', 'atlas', cpu: .22, mem: .51, tags: 'home'),
    _guest(101, 'postgres', 'atlas', vm: false, cpu: .08, mem: .63, tags: 'data'),
    _guest(102, 'media', 'atlas', cpu: .64, cores: 6, mem: .72, gb: 16, disk: 120),
    _guest(103, 'dns', 'borg', vm: false, cpu: .02, mem: .18, gb: 1, disk: 8, tags: 'home'),
    _guest(104, 'build-runner', 'borg', on: false, cores: 8, gb: 16, disk: 200),
    _guest(105, 'git', 'borg', vm: false, cpu: .05, mem: .44, gb: 2, disk: 64, tags: 'data'),
    _guest(900, 'debian-13', 'atlas', on: false, template: 1),
    _store('atlas', 'local-zfs', 'zfspool', .58, 1800),
    _store('borg', 'local-zfs', 'zfspool', .34, 1800),
    _store('atlas', 'nas', 'nfs', .81, 8000, shared: 1),
    _store('borg', 'nas', 'nfs', .81, 8000, shared: 1),
    _store('atlas', 'backups', 'pbs', .46, 4000, shared: 1),
    _store('borg', 'backups', 'pbs', .46, 4000, shared: 1),
  ],
  '/cluster/tasks': [
    _task('atlas', 'vzdump', '102', 900, 412),
    _task('borg', 'vzstart', '103', 5400, 3),
    _task('atlas', 'qmsnapshot', '100', 9000, 6),
    _task('borg', 'aptupdate', '', 21600, 9),
    _task('atlas', 'imgcopy', '', 32000, 4, 'command failed: exit code 1'),
  ],
  '/nodes/atlas/qemu/102/status/current': {
    ..._guest(102, 'media', 'atlas', cpu: .64, cores: 6, mem: .72, gb: 16, disk: 120),
    'cpus': 6,
    'qmpstatus': 'running',
    'agent': 1,
    'diskread': 9400000000,
    'diskwrite': 3100000000,
    'ha': {'managed': 0},
    'blockstat': {
      'scsi0': {'rd_bytes': 9400000000, 'wr_bytes': 3100000000, 'rd_operations': 210000, 'wr_operations': 81000},
      'scsi1': {'rd_bytes': 71000000000, 'wr_bytes': 12000000, 'rd_operations': 940000, 'wr_operations': 300},
    },
  },
  '/nodes/atlas/qemu/102/config': {
    'name': 'media',
    'cores': 6,
    'sockets': 1,
    'memory': '16384',
    'agent': '1',
    'ostype': 'l26',
    'boot': 'order=scsi0',
    'scsihw': 'virtio-scsi-single',
    'scsi0': 'local-zfs:vm-102-disk-0,size=120G',
    'scsi1': 'nas:102/vm-102-disk-1.qcow2,size=2000G',
    'net0': 'virtio=BC:24:11:5A:10:22,bridge=vmbr0,firewall=1',
    'description': 'Films and music for the living room',
    'digest': 'a',
  },
  '/nodes/atlas/qemu/102/agent/network-get-interfaces': {
    'result': [
      {
        'name': 'eth0',
        'ip-addresses': [
          {'ip-address': '10.0.0.52', 'ip-address-type': 'ipv4', 'prefix': 24},
        ],
      },
    ],
  },
  '/nodes/atlas/qemu/102/agent/get-fsinfo': {
    'result': [
      {'name': 'sda1', 'mountpoint': '/', 'type': 'ext4', 'used-bytes': 41 * _gb, 'total-bytes': 118 * _gb},
      {'name': 'sdb1', 'mountpoint': '/media', 'type': 'xfs', 'used-bytes': 1610 * _gb, 'total-bytes': 2000 * _gb},
    ],
  },
  '/nodes/atlas/qemu/102/rrddata': [
    for (var i = 0; i < 60; i++)
      {
        'time': _now - (60 - i) * 60,
        'cpu': .4 + .3 * ((i * 7) % 11) / 11,
        'maxcpu': 6,
        'mem': (.66 + .06 * ((i * 3) % 7) / 7) * 16 * _gb,
        'maxmem': 16 * _gb,
        'netin': 120000 + (i * 7919) % 90000,
        'netout': 2400000 + (i * 104729) % 1900000,
        'diskread': 1900000 + (i * 15485) % 900000,
        'diskwrite': 90000 + (i * 7907) % 70000,
      },
  ],
};

final _history = [for (var i = 0; i < 30; i++) .38 + i * .0035];

final pbsAnswers = <String, Object?>{
  '/version': {'version': '4.1', 'release': '0'},
  '/status/datastore-usage': [
    {
      'store': 'main',
      'used': 1840 * _gb,
      'avail': 2160 * _gb,
      'total': 4000 * _gb,
      'mount-status': 'nonremovable',
      'estimated-full-date': _now + 214 * 86400,
      'gc-status': {
        'disk-bytes': 1840 * _gb,
        'index-data-bytes': 31280 * _gb,
        'pending-bytes': 3 * _gb,
        'still-bad': 0,
      },
      'history': _history,
      'history-start': _now - 30 * 86400,
      'history-delta': 86400,
    },
    {
      'store': 'offsite',
      'used': 960 * _gb,
      'avail': 1040 * _gb,
      'total': 2000 * _gb,
      'mount-status': 'nonremovable',
      'gc-status': {'disk-bytes': 960 * _gb, 'index-data-bytes': 12480 * _gb, 'pending-bytes': 0, 'still-bad': 0},
      'history': _history,
      'history-start': _now - 30 * 86400,
      'history-delta': 86400,
    },
  ],
  '/nodes/localhost/status': {
    'cpu': .07,
    'memory': {'used': 5 * _gb, 'total': 16 * _gb},
    'root': {'used': 12 * _gb, 'total': 60 * _gb},
  },
  '/nodes/localhost/tasks': [
    for (final (kind, id, ago, took, status) in [
      ('backup', 'main:vm/102', 900, 412, 'OK'),
      ('backup', 'main:ct/101', 1500, 61, 'OK'),
      ('verificationjob', 'main:v-weekly', 40000, 5100, 'OK'),
      ('syncjob', 'offsite:s-main', 62000, 1900, 'OK'),
      ('garbage_collection', 'main', 81000, 640, 'OK'),
    ])
      {
        'upid': 'UPID:vault:0000009C:0000BE98:00000001:6B35AF98:$kind:$id:root@pam:',
        'node': 'localhost',
        'worker_type': kind,
        'worker_id': id,
        'user': 'root@pam',
        'starttime': _now - ago,
        'endtime': _now - ago + took,
        'status': status,
      },
  ],
};

List<Map<String, Object?>> _remoteRows(String remote, List<Object?> rows) => [
  for (final r in rows.cast<Map<String, Object?>>())
    if (r['type'] != 'sdn')
      {...r, 'id': 'remote/$remote/${r['id']}', 'type': 'pve-${r['type']}', 'template': r['template'] == 1},
];

final pdmAnswers = <String, Object?>{
  '/version': {'version': '1.1', 'release': '0'},
  '/resources/list': [
    {'remote': 'home', 'resources': _remoteRows('home', pveAnswers['/cluster/resources']! as List)},
    {
      'remote': 'office',
      'resources': _remoteRows('office', [
        _node('mail', .18, .52),
        _node('files', .09, .41),
        _guest(201, 'mail', 'mail', cpu: .16, mem: .6, gb: 8),
        _guest(202, 'wiki', 'files', vm: false, cpu: .04, mem: .3, gb: 2),
        _guest(203, 'phones', 'files', cpu: .07, mem: .45),
      ]),
    },
    {
      'remote': 'vault',
      'resources': [
        {
          'id': 'remote/vault/node/vault',
          'type': 'pbs-node',
          'name': 'vault',
          'uptime': 902000,
          'cpu': .07,
          'maxcpu': 4,
          'mem': 5 * _gb,
          'maxmem': 16 * _gb,
        },
        {
          'id': 'remote/vault/datastore/main',
          'type': 'pbs-datastore',
          'name': 'main',
          'disk': 1840 * _gb,
          'maxdisk': 4000 * _gb,
        },
      ],
    },
  ],
  '/remotes/remote': [
    {
      'id': 'home',
      'type': 'pve',
      'authid': 'root@pam!pdm',
      'nodes': <String>['10.0.0.11', '10.0.0.12'],
    },
    {
      'id': 'office',
      'type': 'pve',
      'authid': 'root@pam!pdm',
      'nodes': <String>['10.8.0.21', '10.8.0.22'],
    },
    {
      'id': 'vault',
      'type': 'pbs',
      'authid': 'root@pam!pdm',
      'nodes': <String>['10.0.0.30'],
    },
  ],
  '/remotes/status': [
    for (final r in ['home', 'office', 'vault']) {'remote': r, 'status': 'Good', 'last-collection': _now - 20},
  ],
  '/resources/status': {
    'remotes': 3,
    'failed_remotes': 0,
    'pve_cpu_stats': {'max': 64, 'used': 11.2},
    'pve_memory_stats': {'total': 256 * _gb, 'used': 123 * _gb},
    'pve_storage_stats': {'total': 19600 * _gb, 'used': 10900 * _gb},
    'pbs_storage_stats': {'total': 4000 * _gb, 'used': 1840 * _gb},
    'pve_nodes': {'online': 4, 'offline': 0},
    'pbs_nodes': {'online': 1, 'offline': 0},
    'pbs_datastores': {'online': 1},
    'qemu': {'running': 4, 'stopped': 1, 'template': 1},
    'lxc': {'running': 4, 'stopped': 0},
    'storages': {'available': 6},
  },
  '/remotes/tasks/list': [
    for (final (remote, node, kind, id, ago, took) in [
      ('home', 'atlas', 'vzdump', '102', 900, 412),
      ('office', 'files', 'vzstart', '202', 4000, 3),
      ('home', 'borg', 'qmigrate', '104', 9200, 88),
    ])
      {
        'upid': '$remote!${_upid(node, kind, id, ago)}',
        'node': node,
        'worker_type': kind,
        'worker_id': id,
        'user': 'root@pam',
        'starttime': _now - ago,
        'endtime': _now - ago + took,
        'status': 'OK',
      },
  ],
};

Map<String, Object?> _snapshot(int running, int stopped, {bool swarm = false}) => {
  'Time': _now - 60,
  'DockerVersion': '29.1.0',
  'Swarm': swarm,
  'TotalCPU': 8,
  'TotalMemory': 32 * _gb,
  'ContainerCount': running + stopped,
  'RunningContainerCount': running,
  'StoppedContainerCount': stopped,
  'HealthyContainerCount': 2,
  'UnhealthyContainerCount': 0,
  'StackCount': 3,
  'PerformanceMetrics': {'CPUUsage': 21, 'MemoryUsage': 47},
};

Map<String, Object?> _box(String stack, String name, String image, {bool on = true, int port = 0, String note = ''}) =>
    {
      'Id': '${name.hashCode.toRadixString(16).padLeft(12, '7')}c0de',
      'Names': ['/$name'],
      'Image': image,
      'State': on ? 'running' : 'exited',
      'Status': on ? 'Up 3 days$note' : 'Exited (0) 2 days ago',
      'Created': _now - 300000,
      'Labels': {if (stack.isNotEmpty) 'com.docker.compose.project': stack},
      'Ports': [
        if (port > 0) {'IP': '0.0.0.0', 'PrivatePort': port, 'PublicPort': port, 'Type': 'tcp'},
      ],
      'Mounts': const <Object>[],
    };

Map<String, Object?> _app(String ns, String name, String image, int ready, int want) => {
  'Id': '$ns-$name',
  'Name': name,
  'Image': image,
  'ApplicationType': 'Deployment',
  'Kind': 'Deployment',
  'ResourcePool': ns,
  'Status': ready == want ? 'Ready' : 'Not ready',
  'RunningPodsCount': ready,
  'TotalPodsCount': want,
  'DeploymentType': 'Replicated',
};

Map<String, Object?> _namespace(String name, {bool system = false}) => {
  'Id': name,
  'Name': name,
  'Status': {'phase': 'Active'},
  'IsSystem': system,
  'IsDefault': name == 'default',
};

final _endpoints = [
  {
    'Id': 1,
    'Name': 'compose-host',
    'Type': 1,
    'URL': 'unix:///var/run/docker.sock',
    'GroupId': 2,
    'TagIds': [1],
    'Status': 1,
    'Snapshots': [_snapshot(8, 1)],
  },
  {
    'Id': 2,
    'Name': 'swarm',
    'Type': 2,
    'URL': 'tcp://10.0.0.41:9001',
    'GroupId': 1,
    'Status': 1,
    'Snapshots': [_snapshot(12, 0, swarm: true)],
  },
  {
    'Id': 3,
    'Name': 'cluster',
    'Type': 6,
    'URL': 'https://10.0.0.51:9001',
    'GroupId': 1,
    'Status': 1,
    'Kubernetes': {
      'Snapshots': [
        {'Time': _now - 60, 'KubernetesVersion': 'v1.35.0', 'NodeCount': 3, 'TotalCPU': 12, 'TotalMemory': 48 * _gb},
      ],
    },
  },
];

final portainerAnswers = <String, Object?>{
  '/system/status': {'Version': '2.45.6'},
  '/users/me': {'Id': 1, 'Username': 'admin', 'Role': 1},
  '/endpoints': _endpoints,
  '/endpoint_groups': [
    {'Id': 1, 'Name': 'Unassigned'},
    {'Id': 2, 'Name': 'Home'},
  ],
  '/tags': [
    {'ID': 1, 'Name': 'media'},
  ],
  for (final e in _endpoints) '/endpoints/${e['Id']}': e,
  '/endpoints/1/docker/info': {
    'Name': 'compose-host',
    'ServerVersion': '29.1.0',
    'OperatingSystem': 'Debian GNU/Linux 13',
    'Architecture': 'x86_64',
    'NCPU': 8,
    'MemTotal': 32 * _gb,
    'ContainersRunning': 8,
    'Swarm': {'LocalNodeState': 'inactive', 'ControlAvailable': false},
    'Driver': 'overlay2',
  },
  '/docker/1/dashboard': {
    'containers': {'running': 8, 'stopped': 1, 'healthy': 2, 'unhealthy': 0, 'total': 9},
    'services': 0,
    'images': {'total': 14, 'size': 5200000000},
    'volumes': 7,
    'networks': 5,
    'stacks': 3,
  },
  '/endpoints/1/docker/containers/json': [
    _box('photos', 'photos-server-1', 'photos/server:v2', port: 2283, note: ' (healthy)'),
    _box('photos', 'photos-worker-1', 'photos/server:v2'),
    _box('photos', 'photos-db-1', 'postgres:17-alpine', note: ' (healthy)'),
    _box('recipes', 'recipes-web-1', 'recipes:2.1', port: 9925),
    _box('recipes', 'recipes-db-1', 'postgres:17-alpine'),
    _box('proxy', 'proxy-caddy-1', 'caddy:2', port: 443),
    _box('', 'uptime', 'uptime:2', port: 3001),
    _box('', 'portainer', 'portainer/portainer-ce:lts', port: 9443),
    _box('', 'import-job', 'photos/cli:v2', on: false),
  ],
  '/stacks': [
    for (final (i, n) in ['photos', 'recipes', 'proxy'].indexed)
      {
        'Id': i + 1,
        'Name': n,
        'Type': 2,
        'EndpointId': 1,
        'Status': 1,
        'CreationDate': _now - 900000,
        'CreatedBy': 'admin',
      },
  ],
  '/kubernetes/3/version': {'gitVersion': 'v1.35.0', 'platform': 'linux/amd64'},
  '/kubernetes/3/dashboard': {
    'namespacesCount': 5,
    'applicationsCount': 5,
    'servicesCount': 7,
    'ingressesCount': 3,
    'configMapsCount': 9,
    'secretsCount': 6,
    'volumesCount': 4,
  },
  '/kubernetes/3/metrics/applications_resources': {'CpuRequest': 3.1, 'MemoryRequest': 14 * _gb},
  '/kubernetes/3/metrics/nodes': {
    'items': [
      for (final (n, cpu, mem) in [('cp-1', '620m', 6), ('worker-1', '1900m', 9), ('worker-2', '1100m', 7)])
        {
          'metadata': {'name': n},
          'usage': {'cpu': cpu, 'memory': '${mem}Gi'},
        },
    ],
  },
  '/kubernetes/3/nodes': [
    for (final n in ['cp-1', 'worker-1', 'worker-2'])
      {
        'metadata': {
          'name': n,
          'labels': {if (n == 'cp-1') 'node-role.kubernetes.io/control-plane': 'true'},
        },
        'spec': const <String, Object?>{},
        'status': {
          'capacity': {'cpu': '4', 'memory': '16Gi'},
          'allocatable': {'cpu': '4', 'memory': '16Gi'},
          'conditions': [
            {'type': 'Ready', 'status': 'True'},
          ],
          'nodeInfo': {'kubeletVersion': 'v1.35.0'},
        },
      },
  ],
  '/kubernetes/3/namespaces': [
    _namespace('default'),
    _namespace('shop'),
    _namespace('tools'),
    _namespace('kube-system', system: true),
  ],
  '/kubernetes/3/applications': [
    _app('shop', 'web', 'shop/web:3.4', 3, 3),
    _app('shop', 'checkout', 'shop/checkout:3.4', 1, 2),
    _app('shop', 'queue', 'redis:8', 1, 1),
    _app('tools', 'grafana', 'grafana/grafana:12', 1, 1),
    _app('tools', 'registry', 'registry:3', 1, 1),
  ],
};

SystemClient showcaseClient(String type, {String? id, String name = 'Home lab'}) {
  final profile = fakeSystem(type, id: id ?? type, name: name);
  return switch (type) {
    'pve' => FakeProxmox(ProxmoxProduct.pve, pveAnswers, profile: profile),
    'pbs' => FakeProxmox(ProxmoxProduct.pbs, pbsAnswers, profile: profile),
    'pdm' => FakeProxmox(ProxmoxProduct.pdm, pdmAnswers, profile: profile),
    _ => FakePortainer(portainerAnswers, profile: profile),
  };
}
