import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/code_editor.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/file_loader.dart';
import '../../ui/widgets/forms.dart';
import '../core/system_client.dart';
import '../state/systems.dart';
import 'pages.dart';

/// Writes or changes one text, such as a script or a YAML file.
class TextEditorScreen extends ConsumerStatefulWidget {
  const TextEditorScreen({
    super.key,
    required this.system,
    required this.title,
    required this.action,
    required this.onSave,
    this.text = '',
    this.load,
    this.hint,
    this.note,
    this.nothingYet = 'Nothing is sent before you press the button',
  });

  final String system;
  final String title;

  /// What the button says.
  final String action;

  /// Sends the text and says whether it went well.
  final Future<bool> Function(BuildContext context, String text) onSave;
  final String text;

  /// Gets the present text, for something that is there already.
  final Future<String> Function(SystemClient client)? load;
  final String? hint;
  final String? note;
  final String nothingYet;

  @override
  ConsumerState<TextEditorScreen> createState() => _TextEditorScreenState();
}

class _TextEditorScreenState extends ConsumerState<TextEditorScreen> {
  late final _text = TextEditingController(text: widget.text);
  late String _saved = widget.text;
  late bool _loaded = widget.load == null;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!_loaded) unawaited(_load());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final text = await widget.load!(client);
      if (!mounted) return;
      setState(() {
        _text.text = _saved = text;
        _loaded = true;
      });
    } on SystemException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save() async {
    if (_text.text.trim().isEmpty) return showMessage(context, 'There is no text yet');
    setState(() => _busy = true);
    final ok = await widget.onSave(context, _text.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final dirty = _text.text != _saved, isNew = widget.load == null;
    return UnsavedChangesGuard(
      dirty: dirty && !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(widget.title, overflow: TextOverflow.ellipsis)),
        body: _error != null
            ? SystemError(system: widget.system, error: _error!, onRetry: _load)
            : !_loaded
            ? const Center(child: CircularProgressIndicator(strokeWidth: 1.5))
            : ListView(
                padding: pagePadding,
                children: [
                  if (widget.note != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x3),
                      child: Text(widget.note!, style: context.text.bodySmall),
                    ),
                  FileLoader(inset: false, controller: _text, onChanged: () => setState(() {})),
                  const SizedBox(height: Space.x2),
                  CodeEditor(
                    inset: false,
                    controller: _text,
                    hint: widget.hint,
                    onChanged: (_) => setState(() {}),
                    semanticLabel: widget.title,
                  ),
                ],
              ),
        bottomNavigationBar: !_loaded
            ? null
            : EditorBar(
                dirty: dirty,
                busy: _busy,
                status: isNew ? widget.nothingYet : null,
                primaryLabel: widget.action,
                onPrimary: isNew || dirty ? _save : null,
              ),
      ),
    );
  }
}
