import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../state/actions.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import '../core/system_client.dart';
import '../state/system_data.dart';
import '../state/systems.dart';
import 'pages.dart';

/// Where work that takes several steps says how far it is.
class WorkLog extends ChangeNotifier {
  final _lines = <(String key, String text)>[];
  bool _closed = false;

  List<String> get lines => [for (final (_, t) in _lines) t];

  void say(String text) => put('', text);

  /// Writes [text] in the place of the last line with the same [key].
  void put(String key, String text) {
    if (_closed || text.trim().isEmpty) return;
    final i = key.isEmpty ? -1 : _lines.lastIndexWhere((l) => l.$1 == key);
    i < 0 ? _lines.add((key, text)) : _lines[i] = (key, text);
    if (_lines.length > 3000) _lines.removeRange(0, 500);
    notifyListeners();
  }

  /// A line of Docker's while it pulls, pushes, builds or loads.
  void docker(J line) {
    final text = line.str('stream').isNotEmpty ? line.str('stream') : line.str('status');
    if (text.isEmpty) return;
    final id = line.str('id'), p = line.obj('progressDetail');
    final part = p.number('total') > 0 ? ' ${Fmt.bytes(p.number('current'))} of ${Fmt.bytes(p.number('total'))}' : '';
    for (final (i, t) in text.trimRight().split('\n').indexed) {
      i == 0 && id.isNotEmpty ? put(id, '$id: $t$part') : say(t);
    }
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}

/// Does something that takes a while and shows what is going on. Returns
/// whether it went well.
Future<bool> showWork(
  BuildContext context, {
  required String system,
  required String title,
  required String done,
  required Future<void> Function(SystemClient client, WorkLog log) run,
}) async => await openPage<bool>(context, _WorkScreen(system: system, title: title, done: done, run: run)) ?? false;

class _WorkScreen extends ConsumerStatefulWidget {
  const _WorkScreen({required this.system, required this.title, required this.done, required this.run});

  final String system;
  final String title;
  final String done;
  final Future<void> Function(SystemClient client, WorkLog log) run;

  @override
  ConsumerState<_WorkScreen> createState() => _WorkScreenState();
}

class _WorkScreenState extends ConsumerState<_WorkScreen> {
  final _log = WorkLog(), _scroll = ScrollController();
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  @override
  void dispose() {
    _log.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final container = ProviderScope.containerOf(context, listen: false);
    String? error;
    try {
      final client = await container.read(systemClientProvider(widget.system).future);
      await widget.run(client, _log);
    } on SystemException catch (e) {
      error = e.message;
    } catch (e) {
      error = describeError(e).$2;
    }
    container.invalidate(systemQueryProvider);
    unawaited(error == null ? HapticFeedback.lightImpact() : HapticFeedback.heavyImpact());
    if (!mounted) return showAppMessage(error == null ? widget.done : '${widget.title} failed: $error');
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ok = !_busy && _error == null;
    return PopScope(
      canPop: !ok,
      onPopInvokedWithResult: (did, _) {
        if (!did) Navigator.of(context).pop(true);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.title, overflow: TextOverflow.ellipsis)),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: 2, child: _busy ? const LinearProgressIndicator(minHeight: 2) : null),
            if (_error != null) InlineNotice(_error!, tone: NoticeTone.danger),
            if (ok)
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
                child: Row(
                  children: [
                    Icon(Ic.check, size: 18, color: p.tones.success),
                    const SizedBox(width: Space.x2),
                    Expanded(child: Text(widget.done, style: context.text.bodyMedium)),
                  ],
                ),
              ),
            Expanded(
              child: ListenableBuilder(
                listenable: _log,
                builder: (context, _) {
                  final lines = _log.lines;
                  if (lines.isEmpty && _busy) {
                    return Center(child: Text('Working…', style: context.text.bodySmall));
                  }
                  return SelectionArea(
                    child: ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.all(Space.x4),
                      itemCount: lines.length,
                      itemBuilder: (context, i) =>
                          Text(lines[lines.length - 1 - i], style: monoStyle(context, size: 12)),
                    ),
                  );
                },
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(Space.x4),
                child: _busy
                    ? Text(
                        'It goes on when you leave this page',
                        textAlign: TextAlign.center,
                        style: context.text.bodySmall,
                      )
                    : FilledButton(onPressed: () => Navigator.of(context).pop(ok), child: Text(ok ? 'Done' : 'Back')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
