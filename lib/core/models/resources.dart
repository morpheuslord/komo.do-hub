import '../util/json.dart';

/// The resource types of Komodo the app works with.
enum ResourceKind {
  server('Server', 'Servers', 'ListServers', 'server'),
  stack('Stack', 'Stacks', 'ListStacks', 'stack'),
  deployment('Deployment', 'Deployments', 'ListDeployments', 'deployment'),
  build('Build', 'Builds', 'ListBuilds', 'build'),
  repo('Repo', 'Repos', 'ListRepos', 'repo'),
  procedure('Procedure', 'Procedures', 'ListProcedures', 'procedure'),
  action('Action', 'Actions', 'ListActions', 'action'),
  sync('ResourceSync', 'Resource syncs', 'ListResourceSyncs', 'sync'),
  builder('Builder', 'Builders', 'ListBuilders', 'builder'),
  alerter('Alerter', 'Alerters', 'ListAlerters', 'alerter'),
  swarm('Swarm', 'Swarms', 'ListSwarms', 'swarm');

  const ResourceKind(this.type, this.plural, this.listRequest, this.param);

  /// The `type` of a ResourceTarget.
  final String type;
  final String plural;
  final String listRequest;

  /// The name of the id parameter in requests, like `{"stack": id}`.
  final String param;

  String get singular => switch (this) {
    sync => 'Resource sync',
    _ => type,
  };

  String get getRequest => 'Get$type';

  /// The write requests, like `CreateStack {name, config}`,
  /// `UpdateStack {id, config}` and `DeleteStack {id}`.
  String get createRequest => 'Create$type';
  String get updateRequest => 'Update$type';
  String get deleteRequest => 'Delete$type';

  static ResourceKind? ofType(String type) {
    for (final k in values) {
      if (k.type == type) return k;
    }
    return null;
  }
}

/// A row of a `List*` response: `{id, type, name, template, tags, info}`.
class ResourceItem {
  ResourceItem(this.kind, this.json, {Map<String, String> tagNames = const {}})
    : info = json.obj('info'),
      _tagNames = tagNames;

  factory ResourceItem.parse(ResourceKind kind, Object? raw) => ResourceItem(kind, J.of(raw));

  final ResourceKind kind;
  final J json;
  final J info;
  final Map<String, String> _tagNames;

  String get id => json.str('id');
  String get name => json.str('name', id);
  bool get template => json.boolean('template');

  /// Tag names. Komodo sends tag ids; they are named from `ListTags`.
  List<String> get tags => [for (final t in json.strs('tags')) _tagNames[t] ?? t];

  /// The state as Komodo reports it, like `running`, `Ok` or `NotOk`.
  String get state => info.str('state', 'Unknown');

  String? get status => info.strOrNull('status');
  String? get serverId => info.strOrNull('server_id');
  String? get serverName => info.strOrNull('server_name');
  String? get swarmName => info.strOrNull('swarm_name');
  String get repo => info.str('repo');
  String get branch => info.str('branch');

  /// Unix ms timestamps of the last run, build, pull or sync.
  int? get lastRunAt =>
      _nonZero(info.intOrNull('last_run_at')) ??
      _nonZero(info.intOrNull('last_built_at')) ??
      _nonZero(info.intOrNull('last_sync_ts'));
  int? get nextScheduledRun => _nonZero(info.intOrNull('next_scheduled_run'));

  static int? _nonZero(int? v) => v == null || v == 0 ? null : v;
}

/// The `info.stats` of a server list item: Komodo's latest snapshot.
class SystemStatsView {
  SystemStatsView(this.json);
  final J json;

  double get cpu => json.number('cpu_perc');
  double get memUsedGb => json.number('mem_used_gb');
  double get memTotalGb => json.number('mem_total_gb');
  double get diskUsedGb => _disk.$1;
  double get diskTotalGb => _disk.$2;
  double? get networkIn => json.numberOrNull('network_ingress_bytes');
  double? get networkOut => json.numberOrNull('network_egress_bytes');
  double? get swapUsedGb => json.numberOrNull('swap_used_gb');
  double? get swapTotalGb => json.numberOrNull('swap_total_gb');
  J get loadAverage => json.obj('load_average');
  int? get refreshTs => json.intOrNull('refresh_ts');
  String? get pollingRate => json.strOrNull('polling_rate');

  List<J> get disks => json.objs('disks');

  (double, double) get _disk {
    if (json.has('disk_total_gb')) return (json.number('disk_used_gb'), json.number('disk_total_gb'));
    var used = 0.0, total = 0.0;
    for (final d in disks) {
      used += d.number('used_gb');
      total += d.number('total_gb');
    }
    return (used, total);
  }

  double get memPercent => memTotalGb <= 0 ? 0 : (memUsedGb / memTotalGb * 100).clamp(0, 100);
  double get diskPercent => diskTotalGb <= 0 ? 0 : (diskUsedGb / diskTotalGb * 100).clamp(0, 100);
}

/// A docker container as `ListContainers` / `ListAllContainers` report it.
class ContainerItem {
  ContainerItem(this.json);
  final J json;

  String get name => json.str('name');
  String? get id => json.strOrNull('id');
  String get image => json.str('image');
  String get state => json.str('state', 'unknown').isEmpty ? 'unknown' : json.str('state', 'unknown');
  String? get status => json.strOrNull('status');
  String? get health => json.strOrNull('health');
  String? get serverId => json.strOrNull('server_id');
  String? get serverName => json.strOrNull('server_name');
  String? get composeProject => json.strOrNull('compose_project');
  List<String> get networks => json.strs('networks');
  List<String> get volumes => json.strs('volumes');
  Map<String, String> get labels => json.strMap('labels');
  int? get created => json.intOrNull('created');
  J get stats => json.obj('stats');

  List<PortMapping> get ports {
    final seen = <String>{};
    final out = <PortMapping>[];
    for (final p in json.objs('ports')) {
      final m = PortMapping(
        ip: p.strOrNull('IP'),
        privatePort: p.intOrNull('PrivatePort'),
        publicPort: p.intOrNull('PublicPort'),
        protocol: p.str('Type', 'tcp'),
      );
      if (seen.add(m.key)) out.add(m);
    }
    out.sort((a, b) => (a.privatePort ?? 0).compareTo(b.privatePort ?? 0));
    return out;
  }
}

class PortMapping {
  const PortMapping({this.ip, this.privatePort, this.publicPort, this.protocol = 'tcp'});
  final String? ip;
  final int? privatePort;
  final int? publicPort;
  final String protocol;

  String get key => '${publicPort ?? ''}:${privatePort ?? ''}/$protocol';

  String get label {
    final proto = protocol.isEmpty ? 'tcp' : protocol;
    if (publicPort == null) return '${privatePort ?? '?'}/$proto';
    return '$publicPort → ${privatePort ?? '?'}/$proto';
  }
}

/// A service of a stack (`ListStackServices`).
class StackServiceItem {
  StackServiceItem(this.json);
  final J json;

  String get service => json.str('service');
  String get image => json.str('image');
  ContainerItem? get container => json.has('container') ? ContainerItem(json.obj('container')) : null;
  String get state {
    final c = container;
    if (c != null) return c.state;
    final s = json.str('state');
    if (s.isNotEmpty) return s;
    return json.boolean('not_deployed') ? 'not deployed' : 'down';
  }
}

/// An entry of the Updates feed.
class UpdateItem {
  UpdateItem(this.json);
  final J json;

  String get id => json.strOrNull('id') ?? json.oid();
  String get operation => json.str('operation');
  int get startTs => json.integer('start_ts');
  int? get endTs => json.intOrNull('end_ts');
  bool get success => json.boolean('success');
  String get status => json.str('status', 'Complete');
  String get operator => json.str('username', json.str('operator'));
  String get targetType => json.obj('target').str('type');
  String get targetId => json.obj('target').str('id');
  bool get inProgress => status != 'Complete';
  String? get otherData => json.strOrNull('other_data');
  List<J> get logs => json.objs('logs');
  String? get version {
    final v = json.obj('version');
    if (!v.has('major')) return null;
    return '${v.integer('major')}.${v.integer('minor')}.${v.integer('patch')}';
  }
}

/// An alert from `ListAlerts`.
class AlertItem {
  AlertItem(this.json);
  final J json;

  String get id => json.oid();
  int get ts => json.integer('ts');
  bool get resolved => json.boolean('resolved');
  String get level => json.str('level', 'WARNING');
  String get targetType => json.obj('target').str('type');
  String get targetId => json.obj('target').str('id');
  String get type => json.obj('data').str('type');
  J get data => json.obj('data').obj('data');
}

/// Splits Komodo operation names like `DeployStack` into words.
String humanizeOperation(String op) {
  if (op.isEmpty) return 'Update';
  final words = op.replaceAllMapped(RegExp(r'(?<=[a-z0-9])([A-Z])'), (m) => ' ${m[1]}');
  final lower = words.toLowerCase();
  return lower[0].toUpperCase() + lower.substring(1);
}
