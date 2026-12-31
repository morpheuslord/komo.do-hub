import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/code_editor.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/surfaces.dart';
import '../state/system_api.dart';
import 'pages.dart';

/// Notes of a cluster, a node or a guest: text to read and change.
class NotesScreen extends ConsumerStatefulWidget {
  const NotesScreen({
    super.key,
    required this.system,
    required this.path,
    this.field = 'description',
    this.title = 'Notes',
    this.verb = 'PUT',
    this.send,
    this.clears = true,
    this.extra = const {},
    this.query = const {},
    this.warn,
  });

  final String system;
  final String path;

  /// Where the text is in the answer. Empty when the answer is the text.
  final String field;
  final String title;
  final String verb;

  /// What it is called when it is sent, if not [field].
  final String? send;

  /// An empty text is sent as `delete`.
  final bool clears;
  final Map<String, Object?> extra;

  /// Which one is meant, sent with reading and with saving.
  final Map<String, Object?> query;

  /// Asked before it is saved.
  final String? warn;

  @override
  ConsumerState<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends ConsumerState<NotesScreen> {
  final _text = TextEditingController();
  String? _saved;
  Object? _digest;
  bool _editing = false;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final text = _text.text;
    final name = widget.send ?? widget.field;
    final ok = await runCall(
      context,
      system: widget.system,
      verb: widget.verb,
      path: widget.path,
      label: widget.title,
      done: 'Saved',
      confirm: widget.warn,
      confirmLabel: 'Save',
      values: {
        ...widget.query,
        ...widget.extra,
        if (text.trim().isEmpty && widget.clears) 'delete': name else name: text,
        'digest': ?_digest,
      },
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) {
        _saved = text;
        _editing = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final access = watchAccess(ref, widget.system);
    final value = watchGet(ref, widget.system, widget.path, widget.query);
    if (value.hasValue && !_editing) {
      final data = value.value;
      final text = widget.field.isEmpty ? '${data ?? ''}' : J.of(data).str(widget.field);
      _digest = J.of(data)['digest'];
      if (_saved != text) _text.text = _saved = text;
    }
    final canEdit = access.schema != null && access.can(widget.verb, widget.path);
    return UnsavedChangesGuard(
      dirty: _editing && _text.text != _saved,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: [
            if (!_editing && canEdit && value.hasValue)
              IconButton(
                tooltip: 'Edit',
                icon: const Icon(Ic.pencil, size: 20),
                onPressed: () => setState(() => _editing = true),
              ),
            if (!_editing && (_saved ?? '').isNotEmpty)
              IconButton(
                tooltip: 'Copy',
                icon: const Icon(Ic.copy, size: 20),
                onPressed: () => copyToClipboard(context, _saved!, what: widget.title),
              ),
          ],
        ),
        body: SystemBody(
          system: widget.system,
          value: value,
          onRetry: () => refreshGet(ref, widget.system, widget.path, widget.query),
          builder: (context, _) => _editing
              ? ListView(
                  padding: const EdgeInsets.symmetric(vertical: Space.x3),
                  children: [
                    CodeEditor(
                      inset: false,
                      controller: _text,
                      semanticLabel: widget.title,
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                )
              : (_saved ?? '').isEmpty
              ? EmptyState(icon: Ic.notebookPen, title: 'Nothing written yet')
              : ListView(
                  padding: pagePadding,
                  children: [Panel(child: SelectableText(_saved!, style: mono(context, size: 12.5)))],
                ),
        ),
        bottomNavigationBar: _editing
            ? EditorBar(
                dirty: _text.text != _saved,
                busy: _busy,
                primaryLabel: 'Save',
                onPrimary: _text.text == _saved ? null : _save,
                secondaryLabel: 'Cancel',
                onSecondary: () => setState(() {
                  _text.text = _saved ?? '';
                  _editing = false;
                }),
              )
            : null,
      ),
    );
  }
}
