import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/resources.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/data.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import 'past.dart';

final _ansi = RegExp(r'\x1B\[[0-9;?]*[ -/]*[@-~]');

String _clean(String s) => s.replaceAll(_ansi, '').replaceAll('\r\n', '\n').trimRight();

/// Output longer than this many lines is folded to its last lines.
const _foldAt = 40;

/// One Update: what ran, on what, by whom, how long it took, and the log of
/// every stage. Refreshes every two seconds while it runs.
class UpdateDetailScreen extends ConsumerStatefulWidget {
  const UpdateDetailScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<UpdateDetailScreen> createState() => _UpdateDetailScreenState();
}

class _UpdateDetailScreenState extends ConsumerState<UpdateDetailScreen> {
  Timer? _fast;

  Query get _query => Query('GetUpdate', {'id': widget.id});

  @override
  void initState() {
    super.initState();
    ref.listenManual(queryProvider(_query), (_, next) {
      final raw = next.value;
      _follow(raw != null && UpdateItem(J.of(raw)).inProgress);
    }, fireImmediately: true);
  }

  void _follow(bool running) {
    if (!running) {
      _fast?.cancel();
      _fast = null;
      return;
    }
    _fast ??= Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) unawaited(ref.read(queryProvider(_query).notifier).refreshSilently());
    });
  }

  @override
  void dispose() {
    _fast?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(queryProvider(_query));
    final update = value.hasValue ? UpdateItem(J.of(value.value)) : null;
    Future<void> refresh() => ref.read(queryProvider(_query).notifier).refresh();

    return Scaffold(
      appBar: AppBar(
        title: Text(update == null ? 'Update' : humanizeOperation(update.operation)),
        actions: [
          if (update != null && update.logs.isNotEmpty)
            IconButton(
              tooltip: 'Copy all logs',
              icon: const Icon(Ic.copy, size: 20),
              onPressed: () => copyToClipboard(context, _allLogs(update), what: 'Logs'),
            ),
          const SizedBox(width: Space.x1),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: AsyncBody(
          value: value,
          onRetry: refresh,
          builder: (context, raw, notice) {
            final u = UpdateItem(J.of(raw));
            if (J.of(raw).raw.isEmpty) {
              return const EmptyState(icon: Ic.history, title: 'Update not found', message: 'It may have been removed');
            }
            final logs = u.logs;
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: Space.x10),
              children: [
                ?notice,
                _Header(update: u),
                _Facts(update: u),
                SectionHeader(logs.isEmpty ? 'Logs' : 'Logs (${logs.length})'),
                if (logs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.x4),
                    child: Text(
                      u.inProgress ? 'Waiting for the first stage' : 'This update has no logs',
                      style: context.text.bodySmall,
                    ),
                  )
                else
                  for (final (i, log) in logs.indexed)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
                      child: _LogPanel(log: log, running: u.inProgress && i == logs.length - 1 && !log.has('end_ts')),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }

  String _allLogs(UpdateItem u) {
    final b = StringBuffer();
    for (final log in u.logs) {
      b.writeln('== ${log.str('stage')} ==');
      final command = log.str('command');
      if (command.isNotEmpty) b.writeln('\$ ${_clean(command)}');
      final out = _clean(log.str('stdout'));
      final err = _clean(log.str('stderr'));
      if (out.isNotEmpty) b.writeln(out);
      if (err.isNotEmpty) b.writeln(err);
      b.writeln();
    }
    return b.toString().trimRight();
  }
}

(Tone, String) _result(UpdateItem u) {
  if (u.inProgress) return (Tone.busy, 'Running');
  return u.success ? (Tone.success, 'Succeeded') : (Tone.danger, failedWords(u));
}

/// The latest updates of the same thing.
Query _ofTarget(UpdateItem u) => Query('ListUpdates', {
  'query': {'target.type': u.targetType, 'target.id': u.targetId},
  'page': 0,
});

Iterable<UpdateItem> _around(Object? answer) => J.of(answer).objs('updates').map(UpdateItem.new);

class _Header extends ConsumerWidget {
  const _Header({required this.update});

  final UpdateItem update;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final kind = ResourceKind.ofType(update.targetType);
    final names = ref.watch(resourceNamesProvider);
    var name = names[update.targetId];
    if (name == null && kind != null && update.targetId.isNotEmpty) {
      name = ref.watch(resourcesProvider(kind)).value?.where((r) => r.id == update.targetId).firstOrNull?.name;
    }
    final label = update.targetType == 'System' || update.targetType.isEmpty
        ? 'System'
        : (name ?? Fmt.shortId(update.targetId));
    final (tone, text) = _result(update);
    final later = tone == Tone.danger && canRepeat(update)
        ? workedAfter(update, _around(ref.watch(queryProvider(_ofTarget(update))).value))
        : null;
    final tappable = kind != null && update.targetId.isNotEmpty;
    final state = switch (tone) {
      Tone.busy => 'in progress',
      Tone.success => 'success',
      _ => 'failed',
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
      child: Panel(
        onTap: tappable ? () => context.push(Routes.detail(kind, update.targetId)) : null,
        padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x3, Space.x3),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(kind?.singular ?? 'Target', style: context.text.labelSmall),
                  const SizedBox(height: 2),
                  Text(label, style: context.text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: Space.x1),
                  StatusLabel(state, text: text, tone: later == null ? null : Tone.idle),
                  if (later != null)
                    Text(
                      'The same step worked ${Fmt.agoWords(later)}, so this error is in the past',
                      style: context.text.bodySmall,
                    ),
                ],
              ),
            ),
            if (tappable) Icon(Ic.chevronRight, size: 18, color: p.textMuted),
          ],
        ),
      ),
    );
  }
}

class _Facts extends StatelessWidget {
  const _Facts({required this.update});

  final UpdateItem update;

  @override
  Widget build(BuildContext context) {
    final u = update;
    final end = u.endTs;
    final Duration? took = end != null && end > 0 && u.startTs > 0
        ? Duration(milliseconds: end - u.startTs)
        : (u.inProgress && u.startTs > 0
              ? DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(u.startTs))
              : null);
    final commit = u.json.str('commit_hash');
    final other = u.otherData ?? '';
    final rows = <Widget>[
      if (u.operator.isNotEmpty) KeyValueRow('By', u.operator),
      if (u.startTs > 0) KeyValueRow('Started', Fmt.dateTime(u.startTs), mono: true),
      if (took != null) KeyValueRow(u.inProgress ? 'Running for' : 'Took', Fmt.duration(took), mono: true),
      if (u.version != null && u.version != '0.0.0') KeyValueRow('Version', 'v${u.version}', mono: true),
      if (commit.isNotEmpty) KeyValueRow('Commit', commit, mono: true, copyable: true),
      if (other.isNotEmpty) KeyValueRow('Details', other, mono: true),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
      child: Panel(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            for (final (i, row) in rows.indexed) ...[if (i > 0) const Divider(indent: Space.x4), row],
          ],
        ),
      ),
    );
  }
}

/// The log of one stage: its command, then its output and errors.
class _LogPanel extends StatefulWidget {
  const _LogPanel({required this.log, required this.running});

  final J log;
  final bool running;

  @override
  State<_LogPanel> createState() => _LogPanelState();
}

class _LogPanelState extends State<_LogPanel> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final log = widget.log;
    final stage = log.str('stage').isEmpty ? 'Stage' : log.str('stage');
    final success = log.boolean('success');
    final tone = widget.running ? Tone.busy : (success ? Tone.success : Tone.danger);
    final start = log.integer('start_ts');
    final end = log.integer('end_ts');
    final took = start > 0 && end >= start ? Fmt.duration(Duration(milliseconds: end - start)) : null;
    final command = _clean(log.str('command'));
    final out = _clean(log.str('stdout'));
    final err = _clean(log.str('stderr'));

    final outLines = out.isEmpty ? const <String>[] : out.split('\n');
    final errLines = err.isEmpty ? const <String>[] : err.split('\n');
    final total = outLines.length + errLines.length;
    final fold = !_all && total > _foldAt;
    // Folded, the last lines stay: that is where a failure shows.
    var hiddenOut = 0, hiddenErr = 0;
    if (fold) {
      final keepErr = errLines.length.clamp(0, _foldAt);
      hiddenErr = errLines.length - keepErr;
      hiddenOut = (outLines.length - (_foldAt - keepErr)).clamp(0, outLines.length);
    }
    final shownOut = outLines.skip(hiddenOut).join('\n');
    final shownErr = errLines.skip(hiddenErr).join('\n');
    final hidden = hiddenOut + hiddenErr;

    final base = monoStyle(context, size: 12);
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x2),
            child: Row(
              children: [
                Semantics(
                  label: widget.running ? 'Running' : (success ? 'Succeeded' : 'Failed'),
                  child: StatusDot(tone),
                ),
                const SizedBox(width: Space.x3),
                Expanded(
                  child: Text(stage, style: context.text.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
                if (took != null) Text(took, style: monoStyle(context, size: 11.5, color: p.textMuted)),
              ],
            ),
          ),
          if (command.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
              child: SelectableText(command, style: monoStyle(context, size: 11.5, color: p.textMuted)),
            ),
          if (total > 0)
            Container(
              color: p.surfaceSunken,
              padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (hidden > 0)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$hidden earlier lines folded',
                            style: context.text.labelSmall!.copyWith(color: p.textMuted),
                          ),
                        ),
                        TextButton(onPressed: () => setState(() => _all = true), child: Text('Show all $total lines')),
                      ],
                    ),
                  SelectableText.rich(
                    TextSpan(
                      style: base,
                      children: [
                        if (shownOut.isNotEmpty) TextSpan(text: shownOut),
                        if (shownOut.isNotEmpty && shownErr.isNotEmpty) const TextSpan(text: '\n'),
                        if (shownErr.isNotEmpty)
                          TextSpan(
                            text: shownErr,
                            style: base.copyWith(color: p.tones.danger),
                          ),
                      ],
                    ),
                  ),
                  if (_all && total > _foldAt)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(onPressed: () => setState(() => _all = false), child: const Text('Fold')),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
