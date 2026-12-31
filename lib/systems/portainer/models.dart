import 'package:flutter/material.dart';

import '../../core/util/json.dart';
import '../../ui/drawings/containers.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/icons.dart';
import '../../ui/widgets/status.dart';
import 'portainer_client.dart';

/// One environment that Portainer manages.
class Env {
  const Env(this.j);

  final J j;

  int get id => j.integer('Id');
  String get name => j.str('Name');

  /// 1 Docker, 2 Docker agent, 3 Azure, 4 Docker edge agent, 5 Kubernetes,
  /// 6 Kubernetes agent, 7 Kubernetes edge agent.
  int get type => j.integer('Type');

  bool get isDocker => const {1, 2, 4}.contains(type);
  bool get isKube => const {5, 6, 7}.contains(type);
  bool get isAzure => type == 3;
  bool get isEdge => const {4, 7}.contains(type);
  bool get isAgent => const {2, 4, 6, 7}.contains(type);
  bool get isPodman => j.str('ContainerEngine') == 'podman';

  /// The network a container joins when none is named.
  String get bridge => isPodman ? 'podman' : 'bridge';

  J get snapshot => isKube ? _first(j.obj('Kubernetes').objs('Snapshots')) : _first(j.objs('Snapshots'));
  static J _first(List<J> all) => all.isEmpty ? const J({}) : all.first;

  bool get isSwarm => snapshot.boolean('Swarm');

  /// Edge agents call in by themselves, so silence says how they are.
  bool get waiting => isEdge && j.integer('LastCheckInDate') == 0 && !j.boolean('Heartbeat');
  bool get up => isEdge ? j.boolean('Heartbeat') : j.integer('Status', 1) != 2;

  (String, Tone) get state => waiting
      ? ('Not connected yet', Tone.idle)
      : up
      ? ('Up', Tone.success)
      : ('Down', Tone.danger);

  Link get link => waiting
      ? Link.unknown
      : up
      ? Link.ok
      : Link.lost;

  String get kind {
    final what = isKube
        ? 'Kubernetes'
        : isAzure
        ? 'Azure containers'
        : isPodman
        ? 'Podman'
        : isSwarm
        ? 'Docker Swarm'
        : 'Docker';
    return isEdge
        ? '$what, edge agent'
        : isAgent
        ? '$what, agent'
        : what;
  }

  IconData get icon => isKube
      ? Ic.shipWheel
      : isAzure
      ? Ic.cloud
      : Ic.container;

  /// The Docker API of this environment.
  String docker(String path) => PortainerClient.docker(id, path);

  /// The Kubernetes API itself, and Portainer's own calls about it.
  String kube(String path) => PortainerClient.kubernetes(id, path);
  String kubeInfo(String path) => '/kubernetes/$id$path';

  Map<String, String> get place => {'env': '$id'};
}

/// One container, from Docker's list.
class Box {
  const Box(this.j);

  final J j;

  String get id => j.str('Id');
  String get name {
    final names = j.strs('Names');
    return names.isEmpty ? id.substring(0, id.length < 12 ? id.length : 12) : names.first.replaceFirst('/', '');
  }

  String get image {
    // Without the digest a tag comes with.
    final at = j.str('Image').indexOf('@');
    return at > 0 ? j.str('Image').substring(0, at) : j.str('Image');
  }

  /// How many volumes it has that Docker named itself, like those an image
  /// asks for.
  int get nameless => j
      .objs('Mounts')
      .where((m) => m.str('Type') == 'volume' && RegExp(r'^[0-9a-f]{64}$').hasMatch(m.str('Name')))
      .length;

  Map<String, String> get labels => j.strMap('Labels');
  String get stack => labels['com.docker.compose.project'] ?? labels['com.docker.stack.namespace'] ?? '';
  String get service => labels['com.docker.compose.service'] ?? labels['com.docker.swarm.service.name'] ?? '';
  String get project => labels['com.docker.compose.project'] ?? '';
  bool get ofSwarm => labels.containsKey('com.docker.swarm.task.id');

  /// The machine of a swarm it runs on.
  String get node => j.obj('Portainer').obj('Agent').str('NodeName');
  Map<String, Object?> get at => {if (node.isNotEmpty) PortainerClient.nodeKey: node};

  /// Portainer itself. Acting on it would cut the app off.
  bool get isPortainer => j.boolean('IsPortainer');

  bool get running => j.str('State') == 'running';
  bool get paused => j.str('State') == 'paused';
  bool get unhealthy => running && j.str('Status').contains('unhealthy');
  bool get starting => running && j.str('Status').contains('health: starting');

  /// It ended by itself with an error, not because someone stopped it.
  bool get failed => _failed(j.str('State'), RegExp(r'\((\d+)\)').firstMatch(j.str('Status'))?[1]);

  static bool _failed(String state, String? code) {
    if (state == 'dead') return true;
    // 137 and 143 are what a normal stop leaves behind.
    return state == 'exited' && code != null && !const {'0', '137', '143'}.contains(code);
  }

  Look get look => switch (j.str('State')) {
    'running' =>
      unhealthy
          ? Look.unhealthy
          : starting
          ? Look.busy
          : Look.running,
    'paused' => Look.paused,
    'restarting' => Look.unhealthy,
    'removing' => Look.busy,
    'exited' || 'dead' => failed ? Look.unhealthy : Look.stopped,
    'created' => Look.stopped,
    _ => Look.unknown,
  };

  (String, Tone) get state => switch (j.str('State')) {
    'running' =>
      unhealthy
          ? ('Unhealthy', Tone.danger)
          : starting
          ? ('Starting', Tone.busy)
          : ('Running', Tone.success),
    'paused' => ('Paused', Tone.idle),
    'restarting' => ('Restarting', Tone.danger),
    'exited' => failed ? ('Ended with an error', Tone.danger) : ('Stopped', Tone.idle),
    'dead' => ('Dead', Tone.danger),
    'created' => ('Never started', Tone.idle),
    final s => (s.isEmpty ? 'Unknown' : '${s[0].toUpperCase()}${s.substring(1)}', Tone.idle),
  };

  /// Published ports, each once: Docker lists IPv4 and IPv6 apart.
  List<(int, int, String)> get ports {
    final out = <(int, int, String)>{
      for (final p in j.objs('Ports'))
        if (p.integer('PublicPort') > 0) (p.integer('PublicPort'), p.integer('PrivatePort'), p.str('Type', 'tcp')),
    }.toList();
    return out..sort((a, b) => a.$1.compareTo(b.$1));
  }

  Unit get unit => Unit(service.isEmpty ? name : service, look);
}

/// Asks Docker to count the running tasks of each service too.
const withStatus = {'status': true};

/// What one stack is, whether Portainer keeps its file or only sees its
/// containers.
class AppStack {
  const AppStack(this.name, {this.j, this.boxes = const [], this.services = const []});

  final String name;

  /// What Portainer knows, or null for one made elsewhere.
  final J? j;
  final List<Box> boxes;

  /// Its services in a swarm.
  final List<J> services;

  int get id => j?.integer('Id') ?? 0;
  bool get managed => j != null;

  /// 1 swarm, 2 Compose, 3 Kubernetes.
  bool get isSwarm => j?.integer('Type') == 1 || (j == null && services.isNotEmpty);
  bool get isGit => j?.has('GitConfig') ?? false;

  /// 1 active, 2 stopped, 3 deploying, 4 failed.
  int get status => j?.integer('Status', 1) ?? 1;

  (String, Tone) get state {
    if (status == 3) return ('Deploying', Tone.busy);
    if (status == 4) return ('Deployment failed', Tone.danger);
    if (managed && status == 2) return ('Stopped', Tone.idle);
    // On a swarm only what runs on this machine is among the containers.
    final counted = services.where((s) => s.has('ServiceStatus') && !s.obj('Spec').obj('Mode').has('ReplicatedJob'));
    if (counted.isNotEmpty) {
      final want = counted.fold(0, (a, s) => a + s.obj('ServiceStatus').integer('DesiredTasks'));
      final on = counted.fold(0, (a, s) => a + s.obj('ServiceStatus').integer('RunningTasks'));
      if (want == 0) return ('Scaled to none', Tone.idle);
      if (on >= want) return ('Running', Tone.success);
      return ('$on of $want running', on == 0 ? Tone.danger : Tone.warning);
    }
    if (boxes.isEmpty) return managed ? ('Active', Tone.success) : ('Unknown', Tone.idle);
    final bad = boxes.where((b) => b.state.$2 == Tone.danger).length;
    if (bad > 0) return ('$bad of ${boxes.length} in trouble', Tone.danger);
    final on = boxes.where((b) => b.running).length;
    if (on == boxes.length) return ('Running', Tone.success);
    return on == 0 ? ('Stopped', Tone.idle) : ('$on of ${boxes.length} running', Tone.idle);
  }

  List<Unit> get units => [for (final b in boxes) b.unit];
}

/// Puts Portainer's stacks and the containers and services that name one
/// together. [kubernetes] ones live elsewhere.
List<AppStack> stacksOf(int env, List<J> known, List<Box> boxes, [List<J> services = const []]) {
  final byName = <String, List<Box>>{};
  for (final b in boxes) {
    if (b.stack.isNotEmpty) byName.putIfAbsent(b.stack, () => []).add(b);
  }
  final inSwarm = <String, List<J>>{};
  for (final s in services) {
    final name = s.obj('Spec').obj('Labels').str('com.docker.stack.namespace');
    if (name.isNotEmpty) inSwarm.putIfAbsent(name, () => []).add(s);
  }
  final out = [
    for (final s in known)
      if (s.integer('EndpointId') == env)
        AppStack(
          s.str('Name'),
          j: s,
          boxes: byName[s.str('Name')] ?? const [],
          services: inSwarm[s.str('Name')] ?? const [],
        ),
  ];
  final have = {for (final s in out) s.name};
  for (final name in {...byName.keys, ...inSwarm.keys}) {
    if (!have.contains(name)) {
      out.add(AppStack(name, boxes: byName[name] ?? const [], services: inSwarm[name] ?? const []));
    }
  }
  return out..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// The use of a container now, from Docker's stats.
class BoxUse {
  const BoxUse({
    required this.cpu,
    required this.memory,
    required this.limit,
    required this.rx,
    required this.tx,
    required this.read,
    required this.write,
    required this.pids,
  });

  /// Percent of one core, so more than 100 with several.
  final double cpu;
  final double memory;
  final double limit;

  /// Bytes since it started.
  final double rx;
  final double tx;
  final double read;
  final double write;
  final int pids;

  double get memoryPercent => limit <= 0 ? 0 : (memory / limit * 100).clamp(0, 100).toDouble();

  static BoxUse? of(J s) {
    final now = s.obj('cpu_stats'), before = s.obj('precpu_stats'), mem = s.obj('memory_stats');
    if (!mem.has('usage') && !mem.has('privateworkingset')) return null;
    final used = now.obj('cpu_usage').number('total_usage') - before.obj('cpu_usage').number('total_usage');
    final whole = now.number('system_cpu_usage') - before.number('system_cpu_usage');
    final cores = now.integer('online_cpus', now.obj('cpu_usage').strs('percpu_usage').length);
    // The files Linux keeps in memory while nobody needs the space.
    final m = mem.obj('stats');
    final cache = m.numberOrNull('total_inactive_file') ?? m.numberOrNull('inactive_file') ?? m.number('cache');
    double net(String key) => s.obj('networks').raw.values.fold(0, (a, n) => a + J.of(n).number(key));
    double io(String op) => s
        .obj('blkio_stats')
        .objs('io_service_bytes_recursive')
        .where((e) => e.str('op').toLowerCase() == op)
        .fold(0, (a, e) => a + e.number('value'));
    return BoxUse(
      cpu: used <= 0 || whole <= 0 ? 0 : used / whole * (cores == 0 ? 1 : cores) * 100,
      memory: mem.has('privateworkingset') ? mem.number('privateworkingset') : mem.number('usage') - cache,
      limit: mem.number('limit'),
      rx: net('rx_bytes'),
      tx: net('tx_bytes'),
      read: io('read'),
      write: io('write'),
      pids: s.obj('pids_stats').integer('current'),
    );
  }
}

/// `sha256:0f1e…` as Docker shows it.
String shortId(String id) {
  final bare = id.startsWith('sha256:') ? id.substring(7) : id;
  return bare.length > 12 ? bare.substring(0, 12) : bare;
}

/// `KEY=value` lines as a map in their order, without comments.
Map<String, String> readPairs(String text) => {
  for (final line in text.split('\n'))
    if (line.trim().isNotEmpty && !line.trimLeft().startsWith('#'))
      line.split('=').first.trim(): line.contains('=') ? line.substring(line.indexOf('=') + 1) : '',
};

String writePairs(Map<String, Object?> pairs) => pairs.entries.map((e) => '${e.key}=${e.value}').join('\n');

/// `1g`, `512m` or plain megabytes as bytes. Null for what isn't a size.
int? readBytes(String text) {
  final m = RegExp(r'^([\d.]+)\s*([kmgt]?)i?b?$', caseSensitive: false).firstMatch(text.trim());
  final n = m == null ? null : double.tryParse(m[1]!);
  if (n == null) return null;
  const powers = {'k': 1, '': 2, 'm': 2, 'g': 3, 't': 4};
  var out = n;
  for (var i = 0; i < powers[m![2]!.toLowerCase()]!; i++) {
    out *= 1024;
  }
  return out.round();
}

/// Bytes the way [readBytes] takes them.
String writeBytes(num bytes) {
  if (bytes <= 0) return '';
  const units = {'g': 1 << 30, 'm': 1 << 20, 'k': 1 << 10};
  for (final e in units.entries) {
    if (bytes % e.value == 0) return '${bytes ~/ e.value}${e.key}';
  }
  return '${(bytes / (1 << 20)).toStringAsFixed(2)}m';
}
