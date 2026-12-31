import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/icons.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/surfaces.dart';
import '../registry.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import '../ui/whereabouts.dart';
import 'api_schema.dart';
import 'field_spec.dart';
import 'form_model.dart';
import 'system_form.dart';

/// A form for one call of a system's API, built from the settings that this
/// version of it has. Pops with `true` once the call went well.
class CallFormScreen extends ConsumerStatefulWidget {
  const CallFormScreen({
    super.key,
    required this.system,
    required this.verb,
    required this.path,
    required this.title,
    this.actions = const [],
    this.place = const {},
    this.initial,
    this.preset = const {},
    this.fixed = const {},
    this.type,
    this.plan = const FormPlan(),
    this.submit = 'Save',
    this.confirm,
    this.destructive = false,
    this.typeToConfirm,
    this.done,
    this.prepare,
    this.onAnswer,
    this.whole = false,
  });

  final String system;
  final String verb;

  /// With its variables, like `/nodes/{node}/qemu`.
  final String path;
  final String title;

  /// At the top, beside the title.
  final List<Widget> actions;
  final Place place;

  /// The present values, for an edit: only what changes is sent.
  final Map<String, Object?>? initial;

  /// Filled in already, for something new.
  final Map<String, Object?> preset;

  /// Sent as they are and not shown.
  final Map<String, Object?> fixed;

  /// The type of what is edited, where the call has no setting for it.
  final String? type;
  final FormPlan plan;
  final String submit;

  /// Asked before it is sent. Null asks nothing.
  final String? Function(Map<String, Object?> values)? confirm;
  final bool destructive;
  final String? typeToConfirm;
  final String? done;

  /// Changes what is sent, for a setting the API wants in another shape.
  final Map<String, Object?> Function(Map<String, Object?> values)? prepare;
  final void Function(Object? answer)? onAnswer;

  /// Sends every setting again, not only what changed.
  final bool whole;

  @override
  ConsumerState<CallFormScreen> createState() => _CallFormScreenState();
}

class _CallFormScreenState extends ConsumerState<CallFormScreen> {
  FormModel? _model;
  Map<String, String> _problems = const {};
  bool _busy = false;

  bool get _isEdit => widget.initial != null;

  @override
  void dispose() {
    _model?.dispose();
    super.dispose();
  }

  /// What the path needs and the place doesn't have, like the name of
  /// something new.
  late final _missing = [
    for (final m in RegExp(r'\{([\w-]+)\}').allMatches(widget.path))
      if (!widget.place.containsKey(m[1])) m[1]!,
  ];

  FormModel _modelFor(ApiMethod m) => _model ??= FormModel(
    fields: [
      for (final n in _missing) FieldSpec(n, optional: false, help: 'What to call it'),
      for (final f in m.fields)
        if (!widget.fixed.containsKey(f.name)) f,
    ],
    initial: widget.initial ?? const {},
    preset: widget.preset,
    typeKey: m.typeKey,
    isEdit: _isEdit,
    fixedType: widget.type ?? widget.fixed[m.typeKey] as String?,
  );

  Future<void> _submit(ApiMethod m) async {
    final model = _model!;
    final problems = model.problems();
    setState(() => _problems = problems);
    if (problems.isNotEmpty) {
      showMessage(context, problems.values.first);
      return;
    }
    var values = <String, Object?>{if (m.whole) ...?widget.initial, ...model.changes(), ...widget.fixed};
    final cleared = model.cleared();
    if (cleared.isNotEmpty) {
      final field = m.field('delete');
      if (field == null) {
        for (final k in cleared) {
          values[k] = m.whole ? null : '';
        }
      } else {
        values['delete'] = field.kind == FieldKind.list ? cleared : cleared.join(',');
      }
    }
    // The server refuses the change when someone else changed it meanwhile.
    final digest = widget.initial?['digest'];
    if (_isEdit && digest != null && m.field('digest') != null) values['digest'] = digest;
    if (widget.prepare != null) values = widget.prepare!(values);
    if (_isEdit &&
        values.keys.every((k) => k == 'digest' || widget.fixed.containsKey(k)) &&
        !m.whole &&
        !widget.whole) {
      Navigator.of(context).pop(false);
      return;
    }
    if (widget.confirm?.call(values) case final question?) {
      final ok = await confirmAction(
        context,
        title: '${widget.submit}?',
        message: question,
        confirmLabel: widget.submit,
        destructive: widget.destructive,
        typeToConfirm: widget.typeToConfirm,
        where: whereLine(context, widget.system),
      );
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    final place = {...widget.place, for (final n in _missing) n: '${values.remove(n)}'};
    final ok = await runCall(
      context,
      system: widget.system,
      verb: widget.verb,
      path: fillPath(widget.path, place),
      values: values,
      label: widget.title,
      done: widget.done,
      onAnswer: widget.onAnswer,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final schema = ref.watch(apiSchemaProvider(widget.system));
    final type = systemType(ref.watch(systemProfileProvider(widget.system))?.type ?? '');
    final method = schema.value?.method(widget.verb, widget.path);
    final model = method == null ? null : _modelFor(method);
    final page = Scaffold(
      appBar: AppBar(title: Text(widget.title), actions: widget.actions),
      body: SystemBody(
        system: widget.system,
        value: schema,
        onRetry: () => ref.invalidate(apiSchemaProvider(widget.system)),
        builder: (context, _) => model == null
            ? const EmptyState(
                icon: Ic.circleSlash,
                title: 'Not in this version',
                message: 'This server’s version doesn’t have this step',
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x8),
                children: [
                  SystemForm(
                    model: model,
                    system: widget.system,
                    plan: widget.plan.hide(const ['digest', 'delete']),
                    place: widget.place,
                    pickers: type?.picker,
                    problems: _problems,
                  ),
                ],
              ),
      ),
      bottomNavigationBar: model == null
          ? null
          : ListenableBuilder(
              listenable: model,
              builder: (context, _) => EditorBar(
                dirty: model.isDirty,
                busy: _busy,
                status: _isEdit ? null : 'Nothing is sent before you press ${widget.submit}',
                primaryLabel: widget.submit,
                onPrimary: _isEdit && !model.isDirty ? null : () => unawaited(_submit(method!)),
              ),
            ),
    );
    if (model == null) return page;
    return ListenableBuilder(
      listenable: model,
      builder: (context, child) => UnsavedChangesGuard(dirty: _isEdit && model.isDirty && !_busy, child: child!),
      child: page,
    );
  }
}
