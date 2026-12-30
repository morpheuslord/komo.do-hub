import 'fake_client.dart';

/// A home lab of a believable size with something in every state, for the
/// screens in the README and on the docs site. All names are made up.
Map<String, Object?> showcaseFixtures() {
  final base = demoFixtures();
  final now = DateTime(2026, 12, 22, 21).millisecondsSinceEpoch;

  Map<String, Object> server(int i, String name, double cpu, double mem, double disk, {String state = 'Ok'}) => {
    'id': 's$i',
    'name': name,
    'tags': i == 1 ? ['t1'] : <String>[],
    'info': {
      'state': state,
      'region': i > 6 ? 'Offsite' : 'Rack 1',
      if (state == 'Ok') ...{
        'version': '2.4.0',
        'core_count': 8,
        'stats': {
          'cpu_perc': cpu,
          'mem_used_gb': mem * 0.32,
          'mem_total_gb': 32,
          'disk_used_gb': disk * 5.12,
          'disk_total_gb': 512,
          'network_ingress_bytes': 182400,
          'network_egress_bytes': 96200,
        },
      } else
        'err': {'error': 'connection refused'},
    },
  };

  Map<String, Object> container(
    String server,
    String serverName,
    String project,
    String name,
    String image, {
    String state = 'running',
    String status = 'Up 3 days',
    String? health,
    List<int> ports = const [],
    List<String> volumes = const [],
    String cpu = '1.10%',
    String mem = '4.2%',
  }) => {
    'server_id': server,
    'server_name': serverName,
    'name': name,
    'id': '${name.hashCode.toRadixString(16).padLeft(12, '7')}9b1e',
    'image': image,
    'state': state,
    'status': status,
    'health': ?health,
    if (project.isNotEmpty) 'compose_project': project,
    'networks': ['${project.isEmpty ? name : project}_default'],
    'volumes': volumes,
    'ports': [
      for (final p in ports) {'IP': '0.0.0.0', 'PrivatePort': p, 'PublicPort': p, 'Type': 'tcp'},
    ],
    if (state == 'running')
      'stats': {
        'cpu_perc': cpu,
        'mem_perc': mem,
        'mem_usage': '1.3GiB / 31.2GiB',
        'net_io': '1.2GB / 340MB',
        'block_io': '2GB / 1GB',
        'pids': '41',
      },
  };

  final immich = [
    container(
      's1',
      'atlas',
      'immich',
      'immich_server',
      'ghcr.io/immich-app/immich-server:v2',
      health: 'healthy',
      ports: [2283],
      volumes: ['upload', 'thumbs'],
      cpu: '18.20%',
      mem: '42.4%',
    ),
    container(
      's1',
      'atlas',
      'immich',
      'immich_machine_learning',
      'ghcr.io/immich-app/immich-machine-learning:v2',
      health: 'unhealthy',
      status: 'Up 3 days (unhealthy)',
      volumes: ['model-cache'],
    ),
    container('s1', 'atlas', 'immich', 'immich_redis', 'redis:7', health: 'healthy'),
    container(
      's1',
      'atlas',
      'immich',
      'immich_postgres',
      'tensorchord/pgvecto-rs:pg16',
      health: 'healthy',
      volumes: ['pgdata'],
    ),
    container(
      's1',
      'atlas',
      'immich',
      'immich_backup',
      'offen/docker-volume-backup:v2',
      state: 'exited',
      status: 'Exited (0) 6 hours ago',
    ),
    container('s1', 'atlas', 'immich', 'immich_proxy', 'caddy:2', ports: [443]),
  ];
  final kuma = container(
    's1',
    'atlas',
    '',
    'uptime-kuma',
    'louislam/uptime-kuma:2',
    health: 'healthy',
    ports: [3001, 3002],
    volumes: ['data', 'certs'],
    cpu: '18.00%',
    mem: '42.0%',
  );
  final containers = [
    ...immich,
    kuma,
    container('s2', 'kestrel', 'jellyfin', 'jellyfin', 'jellyfin/jellyfin:10.11', ports: [8096]),
    container('s2', 'kestrel', 'arr-stack', 'sonarr', 'lscr.io/linuxserver/sonarr', health: 'unhealthy'),
    container('s2', 'kestrel', 'arr-stack', 'radarr', 'lscr.io/linuxserver/radarr', health: 'healthy'),
  ];

  Map<String, Object> stack(
    int i,
    String name,
    String state,
    String server,
    String serverName,
    List<String> services,
  ) => {
    'id': 'st$i',
    'name': name,
    'tags': i == 1 ? ['t1'] : <String>[],
    'info': {
      'state': state,
      'server_id': server,
      'server_name': serverName,
      'services': [
        for (final s in services) {'service': s, 'image': '$s:latest', 'update_available': i == 1 && s == 'server'},
      ],
      if (i == 1) ...{
        'repo': 'example/homelab',
        'branch': 'main',
        'deployed_hash': 'a1b2c3d',
        'latest_hash': 'a1b2c3d',
      },
    },
  };

  Map<String, Object> update(int i, String operation, String type, String target, int minutes, {bool ok = true}) => {
    'id': 'u$i',
    'operation': operation,
    'start_ts': now - minutes * 60000,
    'end_ts': now - minutes * 60000 + 9000,
    'success': ok,
    'username': 'cj',
    'status': 'Complete',
    'target': {'type': type, 'id': target},
  };
  final updates = [
    update(1, 'DeployStack', 'Stack', 'st1', 2),
    update(2, 'DeployStack', 'Stack', 'st6', 25, ok: false),
    update(3, 'RunBuild', 'Build', 'b1', 60, ok: false),
    update(4, 'DestroyStack', 'Stack', 'st7', 180),
    update(5, 'Deploy', 'Deployment', 'd1', 4320),
    update(6, 'RestartStack', 'Stack', 'st1', 5760),
  ];
  Map<String, Object> updatesOf(String id) => {
    'updates': [
      for (final u in updates)
        if ((u['target']! as Map)['id'] == id) u,
    ],
  };

  return {
    ...base,
    'ListUpdates': {'updates': updates},
    'ListUpdates {target.type: Stack, target.id: st1},0': updatesOf('st1'),
    'ListUpdates {target.type: Deployment, target.id: d1},0': updatesOf('d1'),
    'ListServers': [
      server(1, 'atlas', 23, 35, 36),
      server(2, 'kestrel', 81, 64, 92),
      server(3, 'vault-backup', 0, 0, 0, state: 'NotOk'),
      server(4, 'merlin', 12, 28, 37),
      server(5, 'osprey', 41, 68, 58),
      server(6, 'harrier', 9, 21, 16),
      server(7, 'swift', 34, 47, 63),
      server(8, 'wren', 3, 11, 8),
    ],
    'ListStacks': [
      stack(1, 'immich', 'unhealthy', 's1', 'atlas', [
        'backup', 'database', 'machine-learning', 'proxy', 'redis', 'server', //
      ]),
      stack(2, 'jellyfin', 'deploying', 's2', 'kestrel', ['jellyfin']),
      stack(3, 'arr-stack', 'running', 's2', 'kestrel', ['sonarr', 'radarr']),
      stack(4, 'paperless', 'running', 's4', 'merlin', ['web', 'worker', 'broker', 'db']),
      stack(5, 'reverse-proxy', 'running', 's5', 'osprey', ['caddy']),
      stack(6, 'grafana', 'down', 's5', 'osprey', ['grafana', 'prometheus', 'loki']),
      stack(7, 'old-wiki', 'down', 's6', 'harrier', ['wiki', 'db']),
      stack(8, 'offsite-sync', 'unknown', 's3', 'vault-backup', ['restic']),
    ],
    'ListDeployments': [
      {
        'id': 'd1',
        'name': 'uptime-kuma',
        'tags': <String>[],
        'info': {
          'state': 'running',
          'status': 'Up 3 days',
          'image': 'louislam/uptime-kuma:2',
          'server_id': 's1',
          'server_name': 'atlas',
          'update_available': false,
        },
      },
      {
        'id': 'd2',
        'name': 'speedtest',
        'tags': <String>[],
        'info': {
          'state': 'exited',
          'status': 'Exited (0) 2 days ago',
          'image': 'openspeedtest/latest',
          'server_id': 's4',
          'server_name': 'merlin',
        },
      },
      {
        'id': 'd3',
        'name': 'registry',
        'tags': <String>[],
        'info': {'state': 'not_deployed', 'image': 'registry:3', 'server_id': 's5', 'server_name': 'osprey'},
      },
    ],
    'GetDeploymentContainer': {'state': 'running', 'container': kuma},
    'GetDeploymentStats': kuma['stats'],
    'GetServersSummary': {'total': 8, 'healthy': 7, 'warning': 0, 'unhealthy': 1, 'disabled': 0},
    'GetStacksSummary': {'total': 8, 'running': 3, 'stopped': 0, 'down': 2, 'unhealthy': 1, 'unknown': 1},
    'GetDeploymentsSummary': {'total': 3, 'running': 1, 'stopped': 1, 'not_deployed': 1, 'unhealthy': 0, 'unknown': 0},
    'ListAllContainers': containers,
    'ListContainers s1': [
      for (final c in containers)
        if (c['server_id'] == 's1') c,
    ],
    'ListContainers s2': [
      for (final c in containers)
        if (c['server_id'] == 's2') c,
    ],
    'GetSystemStats s1': {
      'cpu_perc': 23.0,
      'mem_used_gb': 11.2,
      'mem_total_gb': 32,
      'network_ingress_bytes': 182400,
      'network_egress_bytes': 96200,
      'load_average': {'one': 0.82, 'five': 0.64, 'fifteen': 0.51},
      'disks': [
        {'mount': '/', 'file_system': 'ext4', 'used_gb': 109, 'total_gb': 256},
        {'mount': '/srv', 'file_system': 'ext4', 'used_gb': 820, 'total_gb': 1024},
        {'mount': '/media', 'file_system': 'xfs', 'used_gb': 5200, 'total_gb': 8000},
        {'mount': '/backup', 'file_system': 'xfs', 'used_gb': 640, 'total_gb': 4000},
      ],
    },
    'ListStackServices': [
      for (final (service, c) in [
        ('backup', immich[4]),
        ('database', immich[3]),
        ('machine-learning', immich[1]),
        ('proxy', immich[5]),
        ('redis', immich[2]),
        ('server', immich[0]),
      ])
        {'service': service, 'image': c['image'], 'container': c, 'update_available': service == 'server'},
    ],
    'ListAlerts': {
      'alerts': [
        {
          '_id': {r'$oid': 'a1'},
          'ts': now - 600000,
          'resolved': false,
          'level': 'CRITICAL',
          'target': {'type': 'Server', 'id': 's3'},
          'data': {
            'type': 'ServerUnreachable',
            'data': {'id': 's3', 'name': 'vault-backup'},
          },
        },
      ],
    },
  };
}
