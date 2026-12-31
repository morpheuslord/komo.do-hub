import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/files/text_file.dart';
import '../../core/util/format.dart';
import '../icons.dart';
import '../theme/theme.dart';
import '../theme/tokens.dart';
import 'feedback.dart';
import 'surfaces.dart';

/// Sits above an editor: replaces its whole text with a file from the phone,
/// and shows how many lines and bytes the editor holds, so a cut paste is
/// easy to see before it is saved.
class FileLoader extends StatefulWidget {
  const FileLoader({super.key, required this.controller, required this.onChanged, this.hint, this.inset = true});

  final TextEditingController controller;

  /// Called after the text was replaced or put back.
  final VoidCallback onChanged;

  /// A line under the button, for what isn't obvious about the file.
  final String? hint;

  /// Keeps the distance to the edge of the screen itself.
  final bool inset;

  @override
  State<FileLoader> createState() => _FileLoaderState();
}

class _FileLoaderState extends State<FileLoader> {
  bool _picking = false;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _undo;

  @override
  void dispose() {
    // The offer to undo ends with the editor it belongs to.
    _undo?.close();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() => _picking = true);
    try {
      final file = await TextFilePicker.pick();
      if (file != null && mounted) _replace(file);
    } on TextFileException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _replace(TextFile file) {
    final before = widget.controller.value;
    _set(TextEditingValue(text: file.text, selection: const TextSelection.collapsed(offset: 0)));
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    final undo = messenger.showSnackBar(
      SnackBar(
        content: Text('Loaded ${file.name}, ${_lines(file.text)}. Not saved yet'),
        duration: const Duration(seconds: 8),
        persist: false,
        action: SnackBarAction(label: 'Undo', onPressed: () => _set(before)),
      ),
    );
    _undo = undo;
    unawaited(
      undo.closed.then((_) {
        if (_undo == undo) _undo = null;
      }),
    );
  }

  void _set(TextEditingValue value) {
    if (!mounted) return;
    widget.controller.value = value;
    widget.onChanged();
  }

  static String _lines(String text) {
    // A line break at the end of a file doesn't start another line.
    final body = text.endsWith('\n') ? text.substring(0, text.length - 1) : text;
    final n = '\n'.allMatches(body).length + 1;
    return n == 1 ? '1 line' : '${Fmt.count(n)} lines';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(widget.inset ? Space.x4 : 0, 0, widget.inset ? Space.x4 : 0, Space.x2),
      child: ValueListenableBuilder(
        valueListenable: widget.controller,
        builder: (context, value, _) {
          final text = value.text;
          final row = Row(
            children: [
              OutlinedButton.icon(
                onPressed: _picking ? null : _pick,
                icon: const Icon(Ic.fileUp, size: 16),
                label: Text(text.trim().isEmpty ? 'Load a file' : 'Replace with a file'),
              ),
              const SizedBox(width: Space.x3),
              Expanded(
                child: Text(
                  text.isEmpty ? '' : '${_lines(text)} · ${Fmt.bytes(utf8.encode(text).length)}',
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: monoStyle(context, size: 12, color: context.palette.textMuted),
                ),
              ),
            ],
          );
          if (widget.hint == null) return row;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              row,
              const SizedBox(height: Space.x1),
              Text(widget.hint!, style: context.text.labelSmall!.copyWith(color: context.palette.textMuted)),
            ],
          );
        },
      ),
    );
  }
}
