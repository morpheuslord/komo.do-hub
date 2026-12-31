import '../../../core/util/format.dart';
import '../../../core/util/json.dart';
import '../../../ui/widgets/status.dart';
import 'task_words.dart';

/// One task as every Proxmox product lists it.
class PxTask {
  const PxTask(this.j);
  final J j;

  String get upid => j.str('upid');
  String get type => j.str('type', j.str('worker_type', _part(5)));
  String get id => j
      .str('id', j.str('worker_id', _part(6)))
      .replaceAllMapped(RegExp(r'\\x([0-9a-f]{2})'), (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)));
  String get user => j.str('user', _part(7));
  String get node => j.str('node', _part(1));
  int get start => (j.intOrNull('starttime') ?? int.tryParse(_part(4), radix: 16) ?? 0) * 1000;
  int? get end => j.intOrNull('endtime') == null ? null : j.integer('endtime') * 1000;
  String get status => j.str('status', j.str('exitstatus'));
  bool get running => end == null && (status.isEmpty || status == 'running');

  /// The remote it ran on, in Datacenter Manager.
  String get remote => upid.contains('!UPID:') ? upid.substring(0, upid.indexOf('!UPID:')) : '';

  String get title => taskWords(type, id);

  /// It ended badly. One whose end the server doesn't know isn't one.
  bool get failed => tone == Tone.danger && status.isNotEmpty;

  /// A failure with its age, so that an old one doesn't look like a new one.
  String failedWords({DateTime? now}) => start <= 0 ? 'Failed' : 'Failed ${Fmt.agoWords(end ?? start, now: now)}';

  Tone get tone => running
      ? Tone.busy
      : status == 'OK'
      ? Tone.success
      : status.startsWith('WARNINGS')
      ? Tone.warning
      : Tone.danger;

  String get words => running
      ? 'Running'
      : status == 'OK'
      ? 'Finished'
      : status.startsWith('WARNINGS')
      ? 'Finished with warnings'
      : status.isEmpty
      ? 'Unknown'
      : status;

  String _part(int i) {
    final text = upid.contains('!UPID:') ? upid.substring(upid.indexOf('!') + 1) : upid;
    final p = text.split(':');
    // Backup Server and Datacenter Manager count tasks in one field more.
    final at = p.length > 9 && i > 3 ? i + 1 : i;
    return at < p.length ? p[at] : '';
  }
}
