import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/util/format.dart';
import '../../../core/util/json.dart';
import '../../../state/data.dart' show foregroundProvider;
import '../../../ui/icons.dart';
import '../../../ui/theme/theme.dart';
import '../../../ui/theme/tokens.dart';
import '../../../ui/widgets/feedback.dart';
import '../../../ui/widgets/list_tools.dart';
import '../../../ui/widgets/status.dart';
import '../../../ui/widgets/surfaces.dart';
import '../../state/system_api.dart';
import '../../state/systems.dart';
import '../../ui/pages.dart';
import '../proxmox_api.dart';
import '../proxmox_client.dart';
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

/// The log of one task while it runs and after, with a way to stop it.
class TaskScreen extends ConsumerStatefulWidget {
  const TaskScreen({super.key, required this.system, required this.upid, this.remoteKind});

  final String system;
  final String upid;

  /// `pve` or `pbs` for a task of a remote.
  final String? remoteKind;

  @override
  ConsumerState<TaskScreen> createState() => _TaskScreenState();
}

class _TaskScreenState extends ConsumerState<TaskScreen> {
  final _lines = <String>[];
  final _scroll = ScrollController();
  Timer? _timer;
  J? _status;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_running && ref.read(foregroundProvider)) unawaited(_load());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  bool get _running => _status == null || _status!.str('status') == 'running';

  Future<void> _load() async {
    if (_busy) return;
    _busy = true;
    try {
      final client = await ref.read(systemClientProvider(widget.system).future) as ProxmoxClient;
      final path = taskPath(client.kind, widget.upid, remoteKind: widget.remoteKind);
      final status = J.of(await client.get('$path/status'));
      while (true) {
        final got = jList(await client.get('$path/log', query: {'start': _lines.length, 'limit': 500}));
        if (!mounted) return;
        // An empty log answers with a line that says so.
        final fresh = [
          for (final l in got)
            if (l.integer('n') > _lines.length && l.str('t') != 'no content') l.str('t'),
        ];
        setState(() => _lines.addAll(fresh));
        if (fresh.length < 500) break;
      }
      if (!mounted) return;
      final atEnd = !_scroll.hasClients || _scroll.offset < 80;
      setState(() {
        _status = status;
        _error = null;
      });
      if (atEnd && _scroll.hasClients) _scroll.jumpTo(0);
    } on SystemException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final task = PxTask(J.of({'upid': widget.upid}));
    final s = _status;
    final end = s?.str('exitstatus') ?? '';
    final shown = PxTask(
      J.of({
        'upid': widget.upid,
        if (s != null && !_running) ...{'endtime': 1, 'status': end},
      }),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(task.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Copy the log',
            onPressed: _lines.isEmpty ? null : () => copyToClipboard(context, _lines.join('\n'), what: 'Log'),
            icon: const Icon(Ic.copy, size: 20),
          ),
          if (s != null && _running)
            IconButton(
              tooltip: 'Stop this task',
              icon: const Icon(Ic.circleStop, size: 20),
              onPressed: () async {
                final client = await ref.read(systemClientProvider(widget.system).future) as ProxmoxClient;
                if (!context.mounted) return;
                await runCall(
                  context,
                  system: widget.system,
                  verb: 'DELETE',
                  path: taskPath(client.kind, widget.upid, remoteKind: widget.remoteKind),
                  label: 'Stop this task',
                  confirm: 'The step is cut off where it is now. What it was changing can be left half done',
                  destructive: true,
                  done: 'Asked the task to stop',
                );
                unawaited(_load());
              },
            ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (s != null) StatusLabel('', text: shown.words, tone: shown.tone),
                const SizedBox(height: Space.x1),
                Text(
                  [
                    if (task.remote.isNotEmpty) task.remote,
                    if (task.node.isNotEmpty) task.node,
                    task.user,
                    if (s != null) Fmt.dateTime(s.integer('starttime') * 1000),
                  ].join(' · '),
                  style: monoStyle(context, size: 11.5, color: context.palette.textMuted),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (_error != null && _lines.isNotEmpty) InlineNotice('Couldn’t refresh: ${describeError(_error!).$2}'),
          Expanded(
            child: _lines.isEmpty
                ? (_error != null
                      ? SystemError(system: widget.system, error: _error!, onRetry: _load)
                      : _status == null
                      ? const Center(child: CircularProgressIndicator(strokeWidth: 1.5))
                      : const EmptyState(icon: Ic.scrollText, title: 'Nothing in the log yet'))
                : SelectionArea(
                    child: ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x8),
                      itemCount: _lines.length,
                      itemBuilder: (context, i) {
                        final line = _lines[_lines.length - 1 - i];
                        final bad =
                            line.contains(RegExp('error|failed', caseSensitive: false)) && !line.contains('0 error');
                        return Text(
                          line.isEmpty ? ' ' : line,
                          style: monoStyle(context, size: 12, color: bad ? context.palette.tones.danger : null),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Every task of a server, a node or a cluster, newest first, with filters.
class TaskListScreen extends ConsumerStatefulWidget {
  const TaskListScreen({
    super.key,
    required this.system,
    required this.path,
    this.title = 'Tasks',
    this.query = const {},
    this.canFilter = true,
    this.remoteKind,
  });

  final String system;

  /// `/cluster/tasks`, `/nodes/pve/tasks` or `/remotes/tasks/list`.
  final String path;
  final String title;
  final Map<String, Object?> query;

  /// The path takes filters; the cluster's list only holds the latest ones.
  final bool canFilter;
  final String? remoteKind;

  @override
  ConsumerState<TaskListScreen> createState() => _TaskListScreenState();
}

class _TaskListScreenState extends ConsumerState<TaskListScreen> {
  bool _failed = false;
  bool _runningOnly = false;
  String _filter = '';
  int _limit = 100;

  /// Only Proxmox VE tells running tasks apart by where it keeps them.
  bool get _hasSource => widget.path.startsWith('/nodes/') && !widget.path.startsWith('/nodes/localhost');

  Map<String, Object?> get _query => {
    ...widget.query,
    if (widget.canFilter) ...{
      'limit': _limit,
      if (_failed) 'errors': 1,
      if (_runningOnly) _hasSource ? 'source' : 'running': _hasSource ? 'active' : 1,
    },
  };

  @override
  Widget build(BuildContext context) {
    final value = watchGet(ref, widget.system, widget.path, _query);
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          ListFilterField(hint: 'Search tasks', onChanged: (v) => setState(() => _filter = v.toLowerCase().trim())),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.x4),
            child: Row(
              children: [
                FilterChip(
                  label: const Text('Failed'),
                  selected: _failed,
                  showCheckmark: false,
                  onSelected: (v) => setState(() => _failed = v),
                ),
                const SizedBox(width: Space.x2),
                FilterChip(
                  label: const Text('Running'),
                  selected: _runningOnly,
                  showCheckmark: false,
                  onSelected: (v) => setState(() => _runningOnly = v),
                ),
              ],
            ),
          ),
          Expanded(
            child: SystemBody(
              system: widget.system,
              value: value,
              onRetry: () => refreshGet(ref, widget.system, widget.path, _query),
              builder: (context, data) {
                final all = [for (final j in jList(data)) PxTask(j)];
                final shown = [
                  for (final t in all)
                    if ((_filter.isEmpty ||
                            '${t.title} ${t.user} ${t.node} ${t.type} ${t.status}'.toLowerCase().contains(_filter)) &&
                        (!_failed || t.tone == Tone.danger) &&
                        (!_runningOnly || t.running))
                      t,
                ];
                if (shown.isEmpty) {
                  return EmptyState(icon: Ic.listChecks, title: all.isEmpty ? 'No tasks yet' : 'Nothing matches');
                }
                final more = widget.canFilter && all.length >= _limit;
                return RefreshIndicator(
                  onRefresh: () => refreshGet(ref, widget.system, widget.path, _query),
                  child: ListView.separated(
                    padding: pagePadding,
                    itemCount: shown.length + (more ? 1 : 0),
                    separatorBuilder: (_, _) => const SizedBox(height: Space.x2),
                    itemBuilder: (context, i) => i == shown.length
                        ? TextButton(
                            onPressed: () => setState(() => _limit += 200),
                            child: const Text('Show older tasks'),
                          )
                        : TaskTile(system: widget.system, task: shown[i], remoteKind: widget.remoteKind),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class TaskTile extends StatelessWidget {
  const TaskTile({super.key, required this.system, required this.task, this.remoteKind});

  final String system;
  final PxTask task;
  final String? remoteKind;

  @override
  Widget build(BuildContext context) {
    final t = task, end = task.end;
    return Panel(
      onTap: () => openPage(context, TaskScreen(system: system, upid: t.upid, remoteKind: remoteKind)),
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x2, Space.x3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
                const SizedBox(height: Space.x1),
                StatusLabel('', text: t.words, tone: t.tone, dense: true),
                const SizedBox(height: 2),
                Text(
                  [
                    Fmt.ago(t.start),
                    if (end != null) Fmt.duration(Duration(milliseconds: end - t.start)),
                    if (t.remote.isNotEmpty) t.remote,
                    if (t.node.isNotEmpty && t.node != 'localhost') t.node,
                    t.user,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelSmall!.copyWith(color: context.palette.textMuted),
                ),
              ],
            ),
          ),
          Icon(Ic.chevronRight, size: 18, color: context.palette.textMuted),
        ],
      ),
    );
  }
}
