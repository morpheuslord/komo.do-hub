import 'dart:async';

import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/api/credentials.dart';
import 'package:komodo_hub/core/api/komodo_client.dart';
import 'package:komodo_hub/core/models/profile.dart';

final testProfile = ServerProfile(
  id: 'test',
  name: 'Home lab',
  address: Uri.parse('https://komodo.home.arpa'),
  method: AuthMethod.apiKey,
  lastVersion: '2.4.0',
);

/// One write or execute request the fake received.
class FakeCall {
  const FakeCall(this.api, this.type, this.params);

  /// `write` or `execute`.
  final String api;
  final String type;
  final Map<String, dynamic> params;

  @override
  String toString() => '$api/$type $params';
}

/// A [KomodoClient] that answers from [fixtures] without any network, and
/// records every write and execute request in [calls].
class FakeKomodoClient extends KomodoClient {
  FakeKomodoClient({Map<String, Object?>? fixtures, this.executed, this.failWrites = false})
    : fixtures = fixtures ?? demoFixtures(),
      super(
        profile: testProfile,
        credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
      );

  final Map<String, Object?> fixtures;
  final List<String>? executed;

  /// Every write and execute request, in order.
  final calls = <FakeCall>[];

  /// Answers every write with a server error, like Core refusing it.
  final bool failWrites;

  List<FakeCall> get writes => [
    for (final c in calls)
      if (c.api == 'write') c,
  ];

  @override
  Future<dynamic> read(String type, [Map<String, dynamic> params = const {}]) async {
    final byParams = fixtures['$type ${params.values.join(',')}'];
    if (byParams != null) return byParams;
    return fixtures[type] ?? (type.startsWith('List') ? <Object>[] : <String, Object>{});
  }

  @override
  Future<dynamic> write(String type, [Map<String, dynamic> params = const {}]) async {
    calls.add(FakeCall('write', type, params));
    if (failWrites) throw const ServerException('Not allowed', status: 500);
    // Answers like Core: a create or update gives back the resource.
    if (type.startsWith('Create')) {
      return {
        '_id': {r'$oid': 'new-1'},
        'name': params['name'],
        'config': params['config'],
        'info': <String, Object>{},
      };
    }
    if (type.startsWith('Update')) {
      return {
        '_id': {r'$oid': params['id']},
        'name': 'updated',
        'config': params['config'],
        'info': <String, Object>{},
      };
    }
    if (type.startsWith('Delete')) {
      return {
        '_id': {r'$oid': params['id']},
      };
    }
    return null;
  }

  @override
  Future<dynamic> execute(String type, [Map<String, dynamic> params = const {}]) async {
    calls.add(FakeCall('execute', type, params));
    executed?.add('$type ${params.values.join(',')}');
    return {
      '_id': {r'$oid': 'u-new'},
      'operation': type,
      'status': 'Complete',
      'success': true,
      'start_ts': 0,
    };
  }

  @override
  Future<dynamic> user() async => {'username': 'cj'};

  @override
  Future<String> version() async => '2.4.0';
}

final _now = DateTime(2026, 12, 22, 21).millisecondsSinceEpoch;

Map<String, Object?> demoFixtures() {
  Map<String, Object> stats(double cpu, double mem, double disk) => {
    'cpu_perc': cpu,
    'mem_used_gb': mem,
    'mem_total_gb': 32,
    'disk_used_gb': disk,
    'disk_total_gb': 512,
    'network_ingress_bytes': 182400,
    'network_egress_bytes': 96200,
    'load_average': {'one': 0.82, 'five': 0.64, 'fifteen': 0.51},
    'disks': [
      {'mount': '/', 'file_system': 'ext4', 'used_gb': disk * 0.6, 'total_gb': 256},
      {'mount': '/srv', 'file_system': 'ext4', 'used_gb': disk * 0.4, 'total_gb': 256},
    ],
  };
  final servers = [
    {
      'id': 's1',
      'name': 'atlas',
      'tags': ['t1'],
      'info': {
        'state': 'Ok',
        'region': 'Bengaluru',
        'version': '2.4.0',
        'core_count': 8,
        'stats': stats(23, 11.2, 182),
      },
    },
    {
      'id': 's2',
      'name': 'kestrel',
      'tags': [],
      'info': {
        'state': 'Ok',
        'region': 'Bengaluru',
        'version': '2.4.0',
        'core_count': 4,
        'stats': stats(81, 27.5, 470),
      },
    },
    {
      'id': 's3',
      'name': 'vault-backup',
      'tags': [],
      'info': {
        'state': 'NotOk',
        'region': 'Offsite',
        'err': {'error': 'connection refused'},
      },
    },
  ];
  final stacks = [
    {
      'id': 'st1',
      'name': 'immich',
      'tags': ['t1'],
      'info': {
        'state': 'running',
        'server_id': 's1',
        'server_name': 'atlas',
        'repo': 'morpheuslord/homelab',
        'branch': 'main',
        'services': [
          {'service': 'server', 'image': 'ghcr.io/immich-app/immich-server:v2', 'update_available': true},
          {'service': 'redis', 'image': 'redis:7', 'update_available': false},
          {'service': 'database', 'image': 'tensorchord/pgvecto-rs:pg16', 'update_available': false},
        ],
        'deployed_hash': 'a1b2c3d',
        'latest_hash': 'a1b2c3d',
      },
    },
    {
      'id': 'st2',
      'name': 'jellyfin',
      'tags': [],
      'info': {
        'state': 'deploying',
        'server_id': 's2',
        'server_name': 'kestrel',
        'services': [
          {'service': 'jellyfin', 'image': 'jellyfin/jellyfin:10.11', 'update_available': false},
        ],
      },
    },
    {
      'id': 'st3',
      'name': 'arr-stack',
      'tags': [],
      'info': {
        'state': 'unhealthy',
        'server_id': 's2',
        'server_name': 'kestrel',
        'services': [
          {'service': 'sonarr', 'image': 'lscr.io/linuxserver/sonarr', 'update_available': false},
          {'service': 'radarr', 'image': 'lscr.io/linuxserver/radarr', 'update_available': false},
        ],
      },
    },
  ];
  final containers = [
    {
      'server_id': 's1',
      'server_name': 'atlas',
      'name': 'immich_server',
      'id': '7f3c2a9b1e5d',
      'image': 'ghcr.io/immich-app/immich-server:v2',
      'state': 'running',
      'status': 'Up 3 days',
      'health': 'healthy',
      'compose_project': 'immich',
      'networks': ['immich_default'],
      'ports': [
        {'IP': '0.0.0.0', 'PrivatePort': 2283, 'PublicPort': 2283, 'Type': 'tcp'},
      ],
      'stats': {
        'cpu_perc': '3.20%',
        'mem_perc': '12.4%',
        'mem_usage': '1.9GiB / 15.5GiB',
        'net_io': '1.2GB / 340MB',
        'block_io': '2GB / 1GB',
        'pids': '41',
      },
      'labels': {'com.docker.compose.project': 'immich'},
    },
    {
      'server_id': 's1',
      'server_name': 'atlas',
      'name': 'immich_redis',
      'id': '2b9e',
      'image': 'redis:7',
      'state': 'running',
      'status': 'Up 3 days',
      'compose_project': 'immich',
    },
    {
      'server_id': 's2',
      'server_name': 'kestrel',
      'name': 'sonarr',
      'id': '9a1',
      'image': 'lscr.io/linuxserver/sonarr',
      'state': 'exited',
      'status': 'Exited (1) 2 hours ago',
      'compose_project': 'arr-stack',
    },
  ];
  final updates = [
    {
      'id': 'u1',
      'operation': 'DeployStack',
      'start_ts': _now - 120000,
      'success': true,
      'username': 'cj',
      'status': 'Complete',
      'target': {'type': 'Stack', 'id': 'st1'},
    },
    {
      'id': 'u2',
      'operation': 'RunBuild',
      'start_ts': _now - 3600000,
      'success': false,
      'username': 'cj',
      'status': 'Complete',
      'target': {'type': 'Build', 'id': 'b1'},
    },
    {
      'id': 'u3',
      'operation': 'PullRepo',
      'start_ts': _now - 7200000,
      'success': true,
      'username': 'webhook',
      'status': 'Complete',
      'target': {'type': 'Repo', 'id': 'r1'},
    },
  ];
  final history = [
    for (var i = 0; i < 120; i++)
      {
        'ts': _now - i * 180000,
        'cpu_perc': 20 + 15 * ((i % 17) / 17) + (i % 5 == 0 ? 25 : 0),
        'mem_used_gb': 10 + 2 * ((i % 23) / 23),
        'mem_total_gb': 32,
        'disk_used_gb': 182,
        'disk_total_gb': 512,
      },
  ];
  return {
    'ListServers': servers,
    'ListStacks': stacks,
    'ListDeployments': [
      {
        'id': 'd1',
        'name': 'uptime-kuma',
        'tags': [],
        'info': {
          'state': 'running',
          'image': 'louislam/uptime-kuma:2',
          'server_id': 's1',
          'server_name': 'atlas',
          'update_available': false,
        },
      },
    ],
    'ListBuilds': [
      {
        'id': 'b1',
        'name': 'stackweight',
        'tags': [],
        'info': {
          'state': 'Failed',
          'last_built_at': _now - 3600000,
          'version': {'major': 1, 'minor': 0, 'patch': 3},
        },
      },
    ],
    'ListRepos': [
      {
        'id': 'r1',
        'name': 'homelab',
        'tags': [],
        'info': {'state': 'Ok', 'repo': 'morpheuslord/homelab', 'branch': 'main', 'server_id': 's1'},
      },
    ],
    'ListTags': [
      {
        '_id': {r'$oid': 't1'},
        'name': 'prod',
      },
    ],
    'GetServersSummary': {'total': 3, 'healthy': 2, 'warning': 0, 'unhealthy': 1, 'disabled': 0},
    'GetStacksSummary': {'total': 3, 'running': 1, 'stopped': 0, 'down': 0, 'unhealthy': 1, 'unknown': 0},
    'GetDeploymentsSummary': {'total': 1, 'running': 1, 'stopped': 0, 'not_deployed': 0, 'unhealthy': 0, 'unknown': 0},
    'ListUpdates': {'updates': updates},
    'ListAlerts': {
      'alerts': [
        {
          '_id': {r'$oid': 'a1'},
          'ts': _now - 600000,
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
    'ListAllContainers': containers,
    'ListContainers s1': containers.where((c) => c['server_id'] == 's1').toList(),
    'ListContainers s2': containers.where((c) => c['server_id'] == 's2').toList(),
    'GetSystemStats s1': stats(23, 11.2, 182),
    'GetSystemInformation s1': {
      'name': 'Ubuntu',
      'os': '24.04',
      'kernel': '6.8.0-49',
      'host_name': 'atlas',
      'cpu_brand': 'AMD Ryzen 7 5700U',
      'cpu_arch': 'x86_64',
      'core_count': 8,
      'logical_core_count': 16,
    },
    'GetHistoricalServerStats': {'stats': history},
    // A stack with its compose file in a git repo.
    'GetStack st1': {
      '_id': {r'$oid': 'st1'},
      'name': 'immich',
      'config': {
        'server_id': 's1',
        'repo': 'morpheuslord/homelab',
        'branch': 'main',
        'git_provider': 'github.com',
        'file_paths': ['immich/compose.yaml'],
        'environment': 'UPLOAD_LOCATION=/srv/immich\nDB_PASSWORD=postgres',
        'env_file_path': '.env',
        'auto_pull': true,
        'send_alerts': true,
      },
      'info': {
        'remote_contents': [
          {
            'path': 'immich/compose.yaml',
            'contents': 'services:\n  server:\n    image: ghcr.io/immich-app/immich-server:v2',
          },
        ],
      },
    },
    // A stack with its compose file written in Komodo.
    'GetStack st2': {
      '_id': {r'$oid': 'st2'},
      'name': 'jellyfin',
      'config': {
        'server_id': 's2',
        'file_contents': 'services:\n  jellyfin:\n    image: jellyfin/jellyfin:10.11\n    network_mode: host',
        'environment': 'TZ=Asia/Kolkata',
        'env_file_path': '.env',
        'branch': 'main',
        'git_provider': 'github.com',
        'auto_pull': true,
        'send_alerts': true,
      },
      'info': <String, Object>{},
    },
    'GetDeployment d1': {
      '_id': {r'$oid': 'd1'},
      'name': 'uptime-kuma',
      'config': {
        'server_id': 's1',
        'image': {
          'type': 'Image',
          'params': {'image': 'louislam/uptime-kuma:2'},
        },
        'network': 'bridge',
        'restart': 'unless-stopped',
        'ports': '3001:3001',
        'volumes': '/srv/kuma:/app/data',
        'environment': 'TZ=Asia/Kolkata',
        'command': '',
      },
    },
    'ListStackServices': [
      {'service': 'server', 'image': 'ghcr.io/immich-app/immich-server:v2', 'container': containers[0]},
      {'service': 'redis', 'image': 'redis:7', 'container': containers[1]},
    ],
  };
}
