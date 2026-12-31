import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../registry.dart';
import '../state/systems.dart';
import 'field_spec.dart';
import 'form_model.dart';
import 'system_form.dart';

/// A form of settings the app lists itself, for steps that a system takes in
/// one text or in several calls. Pops with `true` once [onSubmit] went well.
class FieldsFormScreen extends ConsumerStatefulWidget {
  const FieldsFormScreen({
    super.key,
    required this.system,
    required this.title,
    required this.fields,
    required this.onSubmit,
    this.plan = const FormPlan(),
    this.preset = const {},
    this.place = const {},
    this.typeKey,
    this.submit = 'Add',
    this.onChanged,
    this.actions = const [],
    this.top,
  });

  final String system;
  final String title;
  final List<FieldSpec> fields;
  final FormPlan plan;
  final Map<String, Object?> preset;
  final Map<String, String> place;

  /// The setting that decides which other ones there are.
  final String? typeKey;
  final String submit;

  /// Gets what was filled in and says whether it went well.
  final Future<bool> Function(BuildContext context, Map<String, Object?> values) onSubmit;

  /// Can fill in others after a change.
  final void Function(FormModel model)? onChanged;

  /// At the top, such as removing what the form is about.
  final List<Widget> actions;

  /// Above the settings.
  final Widget? top;

  @override
  ConsumerState<FieldsFormScreen> createState() => _FieldsFormScreenState();
}

class _FieldsFormScreenState extends ConsumerState<FieldsFormScreen> {
  late final _model = FormModel(fields: widget.fields, preset: widget.preset, typeKey: widget.typeKey);
  Map<String, String> _problems = const {};
  bool _busy = false, _done = false;
  bool _following = false;

  @override
  void initState() {
    super.initState();
    if (widget.onChanged != null) _model.addListener(_follow);
  }

  void _follow() {
    if (_following) return;
    _following = true;
    widget.onChanged!(_model);
    _following = false;
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final problems = _model.problems();
    setState(() => _problems = problems);
    if (problems.isNotEmpty) {
      showMessage(context, problems.values.first);
      return;
    }
    setState(() => _busy = true);
    var ok = false;
    try {
      ok = await widget.onSubmit(context, _model.changes());
    } on SystemException catch (e) {
      if (mounted) showMessage(context, e.message);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _done = ok;
    });
    if (!ok) return;
    // The guard has to hear of it first.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final type = systemType(ref.watch(systemProfileProvider(widget.system))?.type ?? '');
    return ListenableBuilder(
      listenable: _model,
      builder: (context, child) => UnsavedChangesGuard(dirty: _model.isTouched && !_busy && !_done, child: child!),
      child: Scaffold(
        appBar: AppBar(title: Text(widget.title), actions: widget.actions),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x8),
          children: [
            if (widget.top != null) ...[widget.top!, const SizedBox(height: Space.x4)],
            SystemForm(
              model: _model,
              system: widget.system,
              plan: widget.plan,
              place: widget.place,
              pickers: type?.picker,
              problems: _problems,
            ),
          ],
        ),
        bottomNavigationBar: ListenableBuilder(
          listenable: _model,
          builder: (context, _) =>
              EditorBar(dirty: _model.isTouched, busy: _busy, primaryLabel: widget.submit, onPrimary: _submit),
        ),
      ),
    );
  }
}
