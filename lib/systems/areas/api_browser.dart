import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/redact.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../forms/api_schema.dart';
import '../forms/field_spec.dart';
import '../forms/form_model.dart';
import '../forms/system_form.dart';
import '../registry.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';

/// Every function of a server's API, each with a form of its own. What has
/// no page in the app can still be done from here.
class ApiBrowserScreen extends ConsumerStatefulWidget {
  const ApiBrowserScreen({super.key, required this.system, this.place = const {}, this.below = ''});

  final String system;

  /// Only what starts with this path.
  final String below;

  /// Filled into the paths that need it.
  final Place place;

  @override
  ConsumerState<ApiBrowserScreen> createState() => _ApiBrowserScreenState();
}

class _ApiBrowserScreenState extends ConsumerState<ApiBrowserScreen> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final schema = ref.watch(apiSchemaProvider(widget.system));
    final rights = ref.watch(apiRightsProvider(widget.system)).value ?? ApiRights.unknown;
    return Scaffold(
      appBar: AppBar(title: const Text('All functions')),
      body: SystemBody(
        system: widget.system,
        value: schema,
        onRetry: () => ref.invalidate(apiSchemaProvider(widget.system)),
        builder: (context, s) {
          final words = _filter.split(' ').where((w) => w.isNotEmpty);
          final shown = [
            for (final m in s.all)
              if (m.path.startsWith(widget.below) && (m.help.isNotEmpty || m.verb != 'GET'))
                if (words.every('${m.verb} ${m.path} ${m.help}'.toLowerCase().contains)) m,
          ]..sort((a, b) => a.path == b.path ? a.verb.compareTo(b.verb) : a.path.compareTo(b.path));
          return Column(
            children: [
              ListFilterField(
                hint: 'Search ${s.all.length} functions',
                onChanged: (v) => setState(() => _filter = v.toLowerCase().trim()),
              ),
              Expanded(
                child: shown.isEmpty
                    ? const NoMatches()
                    : ListView.separated(
                        padding: pagePadding,
                        itemCount: shown.length,
                        separatorBuilder: (_, _) => const SizedBox(height: Space.x2),
                        itemBuilder: (context, i) => _tile(context, shown[i], rights),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _tile(BuildContext context, ApiMethod m, ApiRights rights) {
    final p = context.palette;
    final allowed = rights.allows(m, widget.place);
    return Panel(
      onTap: () => openPage<void>(context, ApiCallScreen(system: widget.system, method: m, place: widget.place)),
      padding: const EdgeInsets.all(Space.x3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Tag(verbWords(m.verb), tone: m.verb == 'DELETE' ? Tone.danger : null),
              if (!allowed) ...[const SizedBox(width: Space.x2), const Tag('Not allowed for this account')],
            ],
          ),
          const SizedBox(height: Space.x2),
          Text(m.path, style: monoStyle(context, size: 12)),
          if (m.help.isNotEmpty)
            Text(
              m.help.split('\n').first,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall!.copyWith(color: p.textSecondary),
            ),
        ],
      ),
    );
  }
}

String verbWords(String verb) => switch (verb) {
  'GET' => 'Read',
  'POST' => 'Create or run',
  'PUT' => 'Change',
  'DELETE' => 'Delete',
  _ => verb,
};

/// One function: its settings and those in its path, and what it answers.
class ApiCallScreen extends ConsumerStatefulWidget {
  const ApiCallScreen({super.key, required this.system, required this.method, this.place = const {}});

  final String system;
  final ApiMethod method;
  final Place place;

  @override
  ConsumerState<ApiCallScreen> createState() => _ApiCallScreenState();
}

class _ApiCallScreenState extends ConsumerState<ApiCallScreen> {
  late final _model = FormModel(
    fields: [
      for (final n in widget.method.pathNames)
        FieldSpec(n, optional: false, help: 'In the path', format: _formats[n] ?? ''),
      ...widget.method.fields,
    ],
    preset: {
      for (final n in widget.method.pathNames)
        if (widget.place[n] != null) n: widget.place[n],
    },
    typeKey: widget.method.typeKey,
  );
  Map<String, String> _problems = const {};
  String? _answer, _safe;
  bool _open = false;
  bool _busy = false;

  static const _formats = {
    'node': 'pve-node',
    'vmid': 'pve-vmid',
    'storage': 'pve-storage-id',
    'store': 'datastore',
    'remote': 'remote',
  };

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final m = widget.method, problems = _model.problems();
    setState(() => _problems = problems);
    if (problems.isNotEmpty) return;
    final values = _model.changes();
    final place = <String, String>{for (final n in m.pathNames) n: '${values.remove(n)}'};
    final path = fillPath(m.path, place);
    void show(Object? a) => setState(() {
      String print(Object? a) => a is String ? a : const JsonEncoder.withIndent('  ').convert(a);
      _answer = a == null ? 'Done. The server had nothing to add' : print(a);
      _safe = a == null ? _answer : print(redactInspect(a));
      _open = false;
    });
    setState(() => _busy = true);
    try {
      if (m.verb == 'GET') {
        final client = await ref.read(systemClientProvider(widget.system).future);
        final a = await client.get(path, query: values);
        if (mounted) show(a);
      } else {
        final ok = await runCall(
          context,
          system: widget.system,
          verb: m.verb,
          path: path,
          values: values,
          label: '${verbWords(m.verb)} ${m.path.split('/').lastWhere((s) => s.isNotEmpty && !s.startsWith('{'))}',
          confirm: 'This is sent to the server as it is: ${m.verb} $path',
          destructive: m.verb == 'DELETE',
          typeToConfirm: m.verb == 'DELETE' ? (place.values.lastOrNull ?? 'delete') : null,
          onAnswer: (a) {
            if (mounted) show(a);
          },
        );
        if (!ok && mounted) setState(() {});
      }
    } on SystemException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.method, p = context.palette;
    final answer = _open ? _answer : _safe;
    final type = systemType(ref.watch(systemProfileProvider(widget.system))?.type ?? '');
    return Scaffold(
      appBar: AppBar(title: Text(verbWords(m.verb))),
      body: ListView(
        padding: pagePadding,
        children: [
          SelectableText(m.path, style: monoStyle(context, size: 13)),
          if (m.help.isNotEmpty) ...[
            const SizedBox(height: Space.x2),
            Text(m.help, style: context.text.bodyMedium!.copyWith(color: p.textSecondary)),
          ],
          if (m.permissionNote.isNotEmpty) ...[
            const SizedBox(height: Space.x2),
            Text(m.permissionNote, style: context.text.bodySmall!.copyWith(color: p.textMuted)),
          ],
          const SizedBox(height: Space.x5),
          SystemForm(
            model: _model,
            system: widget.system,
            place: widget.place,
            pickers: type?.picker,
            problems: _problems,
          ),
          if (answer != null) ...[
            PageHeader(
              'Answer',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_safe != _answer)
                    IconButton(
                      tooltip: _open ? 'Hide secrets' : 'Show secrets',
                      onPressed: () => setState(() => _open = !_open),
                      icon: Icon(_open ? Ic.eyeOff : Ic.eye, size: 16),
                    ),
                  IconButton(
                    tooltip: 'Copy the answer',
                    onPressed: () => _open && _safe != _answer
                        ? copyToClipboard(
                            context,
                            answer,
                            what: 'Answer',
                            secret: true,
                            clearAfter: const Duration(minutes: 1),
                          )
                        : copyToClipboard(context, answer, what: 'Answer'),
                    icon: const Icon(Ic.copy, size: 16),
                  ),
                ],
              ),
            ),
            Panel(
              child: SelectableText(
                answer.length > 60000 ? '${answer.substring(0, 60000)}\n…' : answer,
                style: monoStyle(context, size: 11.5),
              ),
            ),
          ],
        ],
      ),
      bottomNavigationBar: EditorBar(
        dirty: false,
        busy: _busy,
        status: m.verb == 'GET' ? 'Only reads' : 'Changes the server',
        primaryLabel: verbWords(m.verb),
        onPrimary: () => unawaited(_run()),
      ),
    );
  }
}
