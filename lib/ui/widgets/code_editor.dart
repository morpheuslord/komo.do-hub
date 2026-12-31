import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/theme.dart';
import '../theme/tokens.dart';
import 'feedback.dart';

/// A plain text editor for files like a compose file or an `.env`: a
/// monospaced field with line numbers that scrolls sideways instead of
/// wrapping, so indentation stays readable.
///
/// It grows with its text, so put it in a vertical scroll view. It brings
/// the screen's side margin itself, like [InlineNotice], so its warnings
/// line up with it.
class CodeEditor extends StatefulWidget {
  const CodeEditor({
    super.key,
    required this.controller,
    this.hint,
    this.minLines = 14,
    this.onChanged,
    this.problems = const [],
    this.semanticLabel,
    this.readOnly = false,
    this.inset = true,
  });

  final TextEditingController controller;
  final String? hint;
  final int minLines;
  final ValueChanged<String>? onChanged;

  /// Shown as warnings under the editor.
  final List<String> problems;
  final String? semanticLabel;
  final bool readOnly;

  /// Keeps the distance to the edge of the screen itself. Off where the page
  /// around it does.
  final bool inset;

  @override
  State<CodeEditor> createState() => _CodeEditorState();
}

class _CodeEditorState extends State<CodeEditor> {
  static const _fontSize = 13.0;
  static const _lineHeight = 1.5;
  static const _pad = EdgeInsets.symmetric(vertical: Space.x3);

  final _horizontal = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(CodeEditor old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _horizontal.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = mono(context, size: _fontSize).copyWith(height: _lineHeight);
    const strut = StrutStyle(fontFamily: Fonts.mono, fontSize: _fontSize, height: _lineHeight, forceStrutHeight: true);
    final text = widget.controller.text;
    final lines = text.split('\n');
    final count = math.max(lines.length, widget.minLines);
    final longest = lines.fold<int>(0, (m, l) => math.max(m, l.length));
    final charWidth = (TextPainter(
      text: TextSpan(text: 'M', style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout()).width;

    final gutter = Container(
      padding: _pad.add(const EdgeInsets.symmetric(horizontal: Space.x2)),
      decoration: BoxDecoration(
        border: Border(right: BorderSide(color: p.hairline)),
      ),
      child: ExcludeSemantics(
        child: Text(
          [for (var i = 1; i <= count; i++) '$i'].join('\n'),
          textAlign: TextAlign.right,
          strutStyle: strut,
          style: style.copyWith(color: p.textMuted),
        ),
      ),
    );

    final field = LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(constraints.maxWidth, (longest + 4) * charWidth + Space.x3 * 2);
        return Scrollbar(
          controller: _horizontal,
          child: SingleChildScrollView(
            controller: _horizontal,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              child: TextField(
                controller: widget.controller,
                onChanged: widget.onChanged,
                readOnly: widget.readOnly,
                keyboardType: TextInputType.multiline,
                maxLines: null,
                minLines: widget.minLines,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                textCapitalization: TextCapitalization.none,
                inputFormatters: [FilteringTextInputFormatter.deny('\r')],
                style: style,
                strutStyle: strut,
                cursorWidth: 1.5,
                decoration: InputDecoration(
                  hintText: widget.hint,
                  hintStyle: style.copyWith(color: p.textMuted),
                  filled: false,
                  isCollapsed: true,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: _pad.add(const EdgeInsets.symmetric(horizontal: Space.x3)),
                ),
              ),
            ),
          ),
        );
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.inset ? Space.x4 : 0),
          child: Semantics(
            label: widget.semanticLabel,
            textField: true,
            child: Container(
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: Radii.cardAll,
                border: Border.all(color: p.hairline),
              ),
              clipBehavior: Clip.antiAlias,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  gutter,
                  Expanded(child: field),
                ],
              ),
            ),
          ),
        ),
        for (final problem in widget.problems) InlineNotice(problem),
      ],
    );
  }
}

/// A file shown in the editor's style that can't be changed, like a compose
/// file Komodo read from a repo.
class ReadOnlyCode extends StatefulWidget {
  const ReadOnlyCode({super.key, required this.text, this.semanticLabel});

  final String text;
  final String? semanticLabel;

  @override
  State<ReadOnlyCode> createState() => _ReadOnlyCodeState();
}

class _ReadOnlyCodeState extends State<ReadOnlyCode> {
  late final _controller = TextEditingController(text: widget.text);

  @override
  void didUpdateWidget(ReadOnlyCode old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _controller.text = widget.text;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CodeEditor(controller: _controller, readOnly: true, minLines: 3, semanticLabel: widget.semanticLabel);
}
