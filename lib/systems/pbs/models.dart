import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/widgets/status.dart';
import '../areas/area.dart';
import '../proxmox/tasks/task_screen.dart';
import '../proxmox/words.dart';

/// One datastore with how full it is.
class Datastore {
  const Datastore(this.j);
  final J j;

  String get name => j.str('store');
  String get error => j.str('error');
  double get used => j.number('used');
  double get avail => j.number('avail');

  /// Space people can use. The server's own total counts reserved blocks.
  double get size => used + avail;
  double? get percent => size <= 0 ? null : used / size * 100;
  bool get removable => mount.isNotEmpty && mount != 'nonremovable';
  String get mount => j.str('mount-status');
  bool get away => mount == 'notmounted';
  bool get s3 => j.str('backend-type') == 's3';
  J get gc => j.obj('gc-status');

  /// `read-only`, `offline`, or empty.
  String get maintenance {
    final m = RegExp('^(?:type=)?([a-z0-9-]+)').firstMatch(j.str('maintenance', j.str('maintenance-mode')));
    return m?[1] ?? '';
  }

  String get maintenanceMessage => RegExp('message="?([^"]*)').firstMatch(j.str('maintenance'))?[1] ?? '';

  /// How often each piece of data is used, on average.
  double get dedup {
    final disk = gc.number('disk-bytes');
    return disk <= 0 ? 1 : gc.number('index-data-bytes') / disk;
  }

  int get broken => gc.integer('still-bad');

  /// When it is full at the present pace, as words.
  String get fullOn {
    if (s3 || !j.has('estimated-full-date')) return '';
    final at = j.integer('estimated-full-date') * 1000;
    if (at < DateTime.now().millisecondsSinceEpoch) return avail <= 0 ? 'Now' : 'Never, at this pace';
    // The day is as much as a guess is good for.
    return Fmt.dateTime(at).split(RegExp(r' \d\d?:')).first;
  }

  (String, Tone) get state {
    if (away) return ('Not mounted', Tone.idle);
    if (error.isNotEmpty) return (error, Tone.danger);
    return switch (maintenance) {
      '' => ('Online', Tone.success),
      'read-only' => ('Read only', Tone.warning),
      'offline' => ('Offline for maintenance', Tone.idle),
      'delete' => ('Being removed', Tone.danger),
      final m => (Fmt.state(m), Tone.warning),
    };
  }
}

/// A snapshot of a group: `vm/100/2026-12-30T10:00:00Z`.
class Snapshot {
  const Snapshot(this.j);
  final J j;

  int get time => j.integer('backup-time');
  String get group => '${j.str('backup-type')}/${j.str('backup-id')}';
  List<J> get files => j.objs('files');

  /// Still being written, or cut off.
  bool get unfinished => !j.has('size');

  String get name {
    final t = DateTime.fromMillisecondsSinceEpoch(time * 1000, isUtc: true).toIso8601String();
    return '$group/${t.substring(0, 19)}Z';
  }

  Map<String, Object?> get id => {
    'backup-type': j.str('backup-type'),
    'backup-id': j.str('backup-id'),
    'backup-time': time,
  };

  bool get encrypted => files.any((f) => f.str('crypt-mode') == 'encrypt');
  String get crypt {
    final modes = {
      for (final f in files)
        if (f.str('filename') != 'index.json.blob') f.str('crypt-mode', 'none'),
    };
    if (modes.length == 1 && modes.first == 'encrypt') return 'Encrypted';
    if (modes.length == 1 && modes.first == 'sign-only') return 'Signed';
    return modes.any((m) => m == 'encrypt') ? 'Partly encrypted' : 'Not encrypted';
  }

  (String, Tone) get verified {
    final v = j.obj('verification');
    if (unfinished) return ('Unfinished', Tone.warning);
    if (v.str('state').isEmpty) return ('Not verified', Tone.idle);
    if (v.str('state') != 'ok') return ('Verification failed', Tone.danger);
    final at = PxTask(J({'upid': v.str('upid')})).start ~/ 1000;
    final old = at > 0 && DateTime.now().millisecondsSinceEpoch ~/ 1000 - at > 30 * 86400;
    return old ? ('Verified over 30 days ago', Tone.warning) : ('Verified', Tone.success);
  }
}

String typeWord(String t) => switch (t) {
  'vm' => 'VM',
  'ct' => 'Container',
  'host' => 'Host',
  _ => t,
};

/// The query for a namespace; the root one is left out.
Map<String, Object?> inNs(String ns) => {if (ns.isNotEmpty) 'ns': ns};

/// How the last run of a job went.
(String, Tone) lastRun(J j) {
  final state = j.str('last-run-state');
  if (_upid(j).isEmpty) return ('Never ran', Tone.idle);
  if (j.integer('last-run-endtime') == 0) return ('Running', Tone.busy);
  if (state == 'OK') return ('OK', Tone.success);
  return (state.isEmpty ? 'Unknown' : state, state.startsWith('WARN') ? Tone.warning : Tone.danger);
}

String _upid(J j) => j.str('last-run-upid', j.str('upid'));

String jobTimes(J j) => dots([
  j.str('schedule').isEmpty ? 'No schedule' : j.str('schedule'),
  if (j.integer('last-run-endtime') > 0) 'ran ${Fmt.ago(j.integer('last-run-endtime') * 1000)}',
  if (j.integer('next-run') > 0) 'next ${next(j, 'next-run')}',
]);

/// Opens the log of the last run of a job.
final lastLog = AreaStep.open(
  'Last log',
  Ic.scrollText,
  (system, place, j) => TaskScreen(system: system, upid: _upid(j)),
  when: (j) => _upid(j).isNotEmpty,
);
