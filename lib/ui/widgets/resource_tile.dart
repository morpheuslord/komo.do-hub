import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/actions.dart';
import '../icons.dart';
import '../theme/theme.dart';
import '../theme/tokens.dart';
import 'status.dart';
import 'surfaces.dart';

/// One row of a resource list: state, name, a line of detail and an
/// optional quick action.
class ResourceTile extends StatelessWidget {
  const ResourceTile({
    super.key,
    required this.name,
    required this.state,
    this.stateText,
    this.tone,
    this.subtitle,
    this.meta,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.leading,
  });

  final String name;
  final String state;
  final String? stateText;

  /// Overrides the tone of [state].
  final Tone? tone;
  final String? subtitle;

  /// Quiet figures on the right of the state line, like "3/3".
  final String? meta;
  final Widget? trailing;
  final Widget? leading;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Panel(
      onTap: onTap,
      onLongPress: onLongPress,
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x2, Space.x3),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: Space.x3)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: Space.x1),
                Row(
                  children: [
                    Flexible(
                      child: StatusLabel(state, text: stateText, tone: tone, dense: true),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Space.x2),
                        child: Text('·', style: context.text.labelSmall),
                      ),
                      Flexible(
                        flex: 2,
                        child: Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.labelSmall!.copyWith(color: p.textMuted),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          if (meta != null)
            Padding(
              padding: const EdgeInsets.only(left: Space.x2),
              child: Text(meta!, style: monoStyle(context, size: 12, color: p.textSecondary)),
            ),
          if (trailing != null)
            trailing!
          else if (onTap != null)
            Padding(
              padding: const EdgeInsets.only(left: Space.x1, right: Space.x2),
              child: Icon(Ic.chevronRight, size: 18, color: p.textMuted),
            ),
        ],
      ),
    );
  }
}

/// An icon button that runs an [Execution] and shows progress while it runs.
class ExecutionButton extends ConsumerWidget {
  const ExecutionButton({super.key, required this.execution, required this.icon, this.tooltip});

  final Execution execution;
  final IconData icon;
  final String? tooltip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(runningProvider.select((s) => s.contains(execution.key)));
    return IconButton(
      tooltip: tooltip ?? execution.label,
      onPressed: running ? null : () => runExecution(context, execution),
      icon: running
          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 1.5))
          : Icon(icon, size: 18),
    );
  }
}

/// A row of labelled buttons for the main steps of a detail screen.
class ExecutionBar extends ConsumerWidget {
  const ExecutionBar({super.key, required this.items});

  final List<ExecutionItem> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(runningProvider);
    return Wrap(
      spacing: Space.x2,
      runSpacing: Space.x2,
      children: [
        for (final (i, item) in items.indexed)
          _button(context, item, running.contains(item.execution.key), primary: i == 0 && item.primary),
      ],
    );
  }

  Widget _button(BuildContext context, ExecutionItem item, bool busy, {required bool primary}) {
    final p = context.palette;
    final icon = busy
        ? SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 1.5, color: primary ? p.onInk : p.ink),
          )
        : Icon(item.icon, size: 16, color: item.execution.destructive && !primary ? p.tones.danger : null);
    final label = Text(item.execution.label.split(' ').first);
    void run() => runExecution(context, item.execution);
    if (primary) {
      return FilledButton.icon(onPressed: busy ? null : run, icon: icon, label: label);
    }
    return OutlinedButton.icon(
      onPressed: busy ? null : run,
      icon: icon,
      label: label,
      style: item.execution.destructive ? OutlinedButton.styleFrom(foregroundColor: p.tones.danger) : null,
    );
  }
}

class ExecutionItem {
  const ExecutionItem(this.execution, this.icon, {this.primary = false});
  final Execution execution;
  final IconData icon;
  final bool primary;
}
