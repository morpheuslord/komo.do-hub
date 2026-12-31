import 'package:flutter/material.dart';

import '../../core/util/diff.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/surfaces.dart';
import 'json_screen.dart' show NothingHere;
import 'pages.dart';

/// Two texts line by line, with what changed and a few lines around it. One
/// that can hold secrets asks before it shows.
class DiffScreen extends StatefulWidget {
  const DiffScreen({super.key, required this.title, required this.before, required this.after, this.secret = false});

  final String title;
  final String before;
  final String after;
  final bool secret;

  @override
  State<DiffScreen> createState() => _DiffScreenState();
}

class _DiffScreenState extends State<DiffScreen> {
  late bool _open = !widget.secret;
  late final _lines = diffLines(widget.before.trimRight(), widget.after.trimRight());

  /// Lines next to a change, and gaps as null.
  late final List<(DiffKind, String)?> _shown = _near();

  List<(DiffKind, String)?> _near() {
    const around = 3;
    final keep = <int>{};
    for (final (i, l) in _lines.indexed) {
      if (l.$1 == DiffKind.same) continue;
      for (var k = i - around; k <= i + around; k++) {
        keep.add(k);
      }
    }
    final out = <(DiffKind, String)?>[];
    var last = -1;
    for (final (i, l) in _lines.indexed) {
      if (!keep.contains(i)) continue;
      if (i != last + 1) out.add(null);
      out.add(l);
      last = i;
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, base = monoStyle(context, size: 12);
    final into = _lines.where((l) => l.$1 == DiffKind.into).length;
    final out = _lines.where((l) => l.$1 == DiffKind.out).length;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: !_open
          ? ListView(
              padding: pagePadding,
              children: [
                Text('This can hold passwords and keys.', style: context.text.bodyMedium),
                const SizedBox(height: Space.x3),
                FilledButton(onPressed: () => setState(() => _open = true), child: const Text('Show it')),
              ],
            )
          : _shown.isEmpty
          ? ListView(padding: pagePadding, children: const [NothingHere('Both are the same')])
          : ListView.builder(
              padding: pagePadding,
              itemCount: _shown.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: Space.x3),
                    child: Text('$into added, $out taken out', style: context.text.bodySmall),
                  );
                }
                final l = _shown[i - 1];
                if (l == null) return Text('···', style: base.copyWith(color: p.textMuted));
                final (sign, color) = switch (l.$1) {
                  DiffKind.into => ('+', p.tones.success),
                  DiffKind.out => ('-', p.tones.danger),
                  DiffKind.same => (' ', null),
                };
                return ColoredBox(
                  color: color?.withValues(alpha: 0.08) ?? Colors.transparent,
                  child: Text('$sign ${l.$2}', style: base.copyWith(color: color ?? p.textSecondary)),
                );
              },
            ),
    );
  }
}
