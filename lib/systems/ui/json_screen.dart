import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/redact.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/code_editor.dart';
import '../../ui/widgets/surfaces.dart';
import '../state/system_api.dart';
import 'pages.dart';

/// What a system says about one thing, as it came. What reads like a secret
/// is hidden until the person asks for it.
class JsonScreen extends ConsumerStatefulWidget {
  const JsonScreen({super.key, required this.system, required this.title, required this.path, this.query = const {}});

  final String system;
  final String title;
  final String path;
  final Map<String, Object?> query;

  @override
  ConsumerState<JsonScreen> createState() => _JsonScreenState();
}

class _JsonScreenState extends ConsumerState<JsonScreen> {
  final _text = TextEditingController();
  bool _open = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = watchGet(ref, widget.system, widget.path, widget.query);
    final whole = value.value, safe = redactInspect(whole);
    String print(Object? v) => const JsonEncoder.withIndent('  ').convert(v);
    final text = !value.hasValue ? '' : print(_open ? whole : safe);
    if (_text.text != text) _text.text = text;
    final hides = value.hasValue && print(safe) != print(whole);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
        actions: [
          if (hides)
            IconButton(
              tooltip: _open ? 'Hide secrets' : 'Show secrets',
              onPressed: () => setState(() => _open = !_open),
              icon: Icon(_open ? Ic.eyeOff : Ic.eye, size: 20),
            ),
          IconButton(
            tooltip: 'Copy',
            onPressed: text.isEmpty
                ? null
                : () => copyToClipboard(
                    context,
                    text,
                    what: 'JSON',
                    secret: _open && hides,
                    clearAfter: const Duration(minutes: 1),
                  ),
            icon: const Icon(Ic.copy, size: 20),
          ),
        ],
      ),
      body: SystemBody(
        system: widget.system,
        value: value,
        onRetry: () => refreshGet(ref, widget.system, widget.path, widget.query),
        builder: (context, _) => ListView(
          padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x12),
          children: [CodeEditor(inset: false, controller: _text, readOnly: true, semanticLabel: widget.title)],
        ),
      ),
    );
  }
}

/// Names with values that can be secrets, hidden until asked for.
class PairsPanel extends StatefulWidget {
  const PairsPanel(this.pairs, {super.key, this.hide = true, this.empty = 'None'});

  final Map<String, String> pairs;
  final bool hide;
  final String empty;

  @override
  State<PairsPanel> createState() => _PairsPanelState();
}

class _PairsPanelState extends State<PairsPanel> {
  late bool _open = !widget.hide;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (widget.pairs.isEmpty) {
      return Panel(child: Text(widget.empty, style: context.text.bodySmall));
    }
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, e) in widget.pairs.entries.indexed) ...[
            if (i > 0) const Divider(indent: Space.x4),
            InkWell(
              onLongPress: () => copyToClipboard(
                context,
                e.value,
                what: e.key,
                secret: widget.hide,
                clearAfter: const Duration(minutes: 1),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e.key, style: monoStyle(context, size: 12, color: p.textSecondary)),
                    const SizedBox(height: 2),
                    Text(
                      _open ? (e.value.isEmpty ? '–' : e.value) : '••••••••',
                      style: monoStyle(context, size: 12.5),
                      semanticsLabel: _open ? null : 'Hidden',
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (widget.hide) ...[
            const Divider(),
            TextButton.icon(
              onPressed: () => setState(() => _open = !_open),
              icon: Icon(_open ? Ic.eyeOff : Ic.eye, size: 16),
              label: Text(_open ? 'Hide values' : 'Show values'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Said in place of a list that has nothing in it.
class NothingHere extends StatelessWidget {
  const NothingHere(this.title, {super.key, this.message});

  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) => EmptyState(icon: Ic.circleDashed, title: title, message: message);
}
