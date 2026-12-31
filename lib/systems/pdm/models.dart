import '../../core/util/json.dart';
import '../../ui/widgets/status.dart';
import '../pbs/models.dart';
import '../pve/models.dart';

/// A guest on a server that Datacenter Manager looks after.
class RemoteGuest extends Guest {
  const RemoteGuest(super.j, this.remote);

  @override
  final String remote;

  @override
  String get kind => j.str('type', 'qemu').replaceFirst('pve-', '');

  @override
  String get path => '/pve/remotes/${Uri.encodeComponent(remote)}/$kind/$vmid';

  @override
  String get base => '/pve/remotes/{remote}/$kind/{vmid}';

  @override
  Map<String, String> get place => {'remote': remote, 'node': node, 'vmid': '$vmid', 'kind': kind};
}

/// One server or cluster, with everything on it.
class Remote {
  Remote(this.name, {this.type = '', this.error = '', this.status = '', this.j = const J({}), List<J> rows = const []})
    : resources = ClusterResources([
        for (final r in rows)
          {
            ...r.raw,
            'type': r.str('type').replaceFirst(RegExp('^p[bv][es]-'), ''),
            if (r.str('type') == 'pbs-node') ...{
              'node': r.str('name'),
              'status': r.integer('uptime') > 0 ? 'online' : 'offline',
            },
          },
      ]);

  final String name;

  /// `pve` or `pbs`.
  final String type;
  final String error;

  /// `Good`, `Warning`, `Error`, `Unknown`, or empty.
  final String status;

  /// Its entry in the settings.
  final J j;
  final ClusterResources resources;

  bool get isBackup => type == 'pbs';
  bool get disabled => j.boolean('disable');
  String get folder => j.str('folder');
  String get path => '/$type/remotes/${Uri.encodeComponent(name)}';

  late final guests = [for (final g in resources.guests) RemoteGuest(g.j, name)];
  late final datastores = [
    for (final j in resources.all)
      if (j.str('type') == 'datastore') Datastore(J({...j.raw, 'store': j.str('name'), ..._usage(j)})),
  ]..sort((a, b) => a.name.compareTo(b.name));

  static Map<String, Object?> _usage(J j) => {
    'used': j['disk'],
    if (!j.has('avail')) 'avail': j.number('maxdisk') - j.number('disk'),
    if (j.has('gc-summary'))
      'gc-status': {
        'still-bad': j.obj('gc-summary')['bad-chunks'],
        'disk-bytes': 1,
        'index-data-bytes': j.obj('gc-summary')['deduplication-factor'],
      },
  };

  (String, Tone) get state {
    if (disabled) return ('Turned off', Tone.idle);
    if (error.isNotEmpty || status == 'Error') return ('Can’t be reached', Tone.danger);
    if (status == 'Warning') return ('Partly reached', Tone.warning);
    if (status == 'Good' || resources.all.isNotEmpty) {
      return ('Connected', Tone.success);
    }
    return ('Not asked yet', Tone.idle);
  }

  double sum(double Function(NodeRow n) f) => resources.nodes.where((n) => n.online).fold(0, (a, n) => a + f(n));

  /// The host names and ports it is reached at.
  List<String> get addresses => [for (final n in j.strs('nodes')) n.split(',').first];
}

/// Every server in one list, from what each of them last said and from the
/// settings.
List<Remote> readRemotes({Object? list, Object? settings, Object? status}) {
  final rows = {for (final r in jList(list)) r.str('remote'): r};
  final known = {for (final r in jList(settings)) r.str('id'): r};
  final states = {for (final r in jList(status)) r.str('remote'): r};
  final names = {...known.keys, ...rows.keys}.toList()..sort();
  return [
    for (final n in names)
      Remote(
        n,
        j: known[n] ?? const J({}),
        type:
            known[n]?.str('type') ??
            (rows[n]!.objs('resources').any((r) => r.str('type').startsWith('pbs-')) ? 'pbs' : 'pve'),
        error: rows[n]?.str('error') ?? states[n]?.str('error') ?? '',
        status: states[n]?.str('status') ?? '',
        rows: rows[n]?.objs('resources') ?? const [],
      ),
  ];
}
