import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/format.dart';
import '../../../core/util/json.dart';
import '../../state/system_api.dart';
import '../../state/systems.dart';
import 'px_task.dart';

/// Steps that end in the same thing each time, so that a later one that
/// worked makes up for one that failed. Not in here, on purpose:
/// - backups of Proxmox VE, whose tasks don't name the storage: one job can
///   fail every night while another works
/// - checks of backups, which can skip what they found broken before
/// - changes, copies, snapshots and moves, which differ each time
const _repeats = {
  // Guests
  'qmstart', 'qmstop', 'qmshutdown', 'qmreboot', 'qmreset', 'qmresume', 'qmsuspend', 'qmdestroy', //
  'vzstart', 'vzstop', 'vzshutdown', 'vzreboot', 'vzresume', 'vzsuspend', 'vzdestroy', //
  // Nodes
  'srvstart', 'srvstop', 'srvrestart', 'srvreload', 'download', //
  'dircreate', 'lvmcreate', 'lvmthincreate', 'zfscreate', 'auth-realm-sync', 'realm-sync', //
  // Backup Server
  'backup', 'garbage_collection', 'prune', 'prunejob', 'syncjob', 'tape-backup-job', 'mount-device', 'unmount-device',
};

/// The same for steps that concern a whole node, so no name comes with them.
const _wholeNode = {
  'aptupdate', 'logrotate', 'acmenewcert', 'acmerenew', 'acme-new-cert', 'acme-renew-cert', //
};

const _joins = {'clusterjoin', 'clustercreate'};
const _starts = {'qmstart', 'vzstart', 'qmresume', 'vzresume'};
const _stops = {'qmstop', 'qmshutdown', 'vzstop', 'vzshutdown'};

bool _ofGuest(String type) => type.startsWith('qm') || type.startsWith('vz');

/// Whether a later try can settle a failed task of this kind.
bool canRepeat(PxTask t) => _wholeNode.contains(t.type) || (_repeats.contains(t.type) && t.id.isNotEmpty);

/// When each step last worked, from a list of tasks.
class Worked {
  Worked(Iterable<PxTask> tasks) {
    for (final t in tasks) {
      if (t.status != 'OK' || !canRepeat(t)) continue;
      final key = _key(t), had = _last[key];
      if (had == null || t.start > had) _last[key] = t.start;
    }
  }

  static final none = Worked(const []);

  final _last = <String, int>{};

  /// A guest keeps its number on every node of a cluster.
  static String _key(PxTask t) => [t.remote, if (!_ofGuest(t.type)) t.node, t.type, t.id].join('\n');

  /// When the same step worked after [t], in milliseconds.
  int? after(PxTask t) {
    if (!canRepeat(t)) return null;
    final at = _last[_key(t)];
    return at != null && at > t.start ? at : null;
  }
}

/// The cluster that [node] is in by the answer of `/cluster/status`, or null.
String? clusterOf(Iterable<J> status, String node) {
  final cluster = status.where((j) => j.str('type') == 'cluster').firstOrNull;
  if (cluster == null || !status.any((j) => j.str('type') == 'node' && j.str('name') == node)) return null;
  return cluster.str('name');
}

/// Why a failed task needs nothing any more, going by what the server says
/// now. Null while nothing shows that: a failure that may still matter stays
/// one.
///
/// [cluster] is the answer of `/cluster/status`, [guests] of
/// `/cluster/resources`.
String? settledBy(
  PxTask t, {
  required Worked worked,
  Iterable<J> cluster = const [],
  Iterable<J> guests = const [],
  DateTime? now,
}) {
  if (!t.failed) return null;
  if (_joins.contains(t.type)) {
    final name = clusterOf(cluster, t.node);
    return name == null ? null : '${t.node} is in the cluster $name now';
  }
  if (_starts.contains(t.type) || _stops.contains(t.type)) {
    final guest = guests.where((g) => const {'qemu', 'lxc'}.contains(g.str('type')) && g.str('vmid') == t.id);
    final status = guest.firstOrNull?.str('status');
    if (status == 'running' && _starts.contains(t.type)) return 'It is running now';
    if (status == 'stopped' && _stops.contains(t.type)) return 'It is off now';
  }
  final later = worked.after(t);
  return later == null ? null : 'The same step worked ${Fmt.agoWords(later, now: now)}';
}

/// [settledBy] with what the connection says at the moment. Asks only for
/// what the kind of task needs.
String? watchSettled(WidgetRef ref, String system, PxTask t, Worked worked) {
  if (!t.failed) return null;
  // Datacenter Manager's own calls have other names.
  final here = t.remote.isEmpty && ref.watch(systemProfileProvider(system))?.type == 'pve';
  List<J> rows(Set<String> types, String path) =>
      here && types.contains(t.type) ? jList(watchGet(ref, system, path).value) : const [];
  return settledBy(
    t,
    worked: worked,
    cluster: rows(_joins, '/cluster/status'),
    guests: rows({..._starts, ..._stops}, '/cluster/resources'),
  );
}
