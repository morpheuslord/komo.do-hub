import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/resources.dart';
import '../../core/util/format.dart';
import '../../router.dart';
import '../../state/data.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import 'past.dart';

/// One entry of the Updates feed: what ran, on what, by whom, and how it
/// ended.
class UpdateRow extends ConsumerWidget {
  const UpdateRow({super.key, required this.update, required this.among});

  final UpdateItem update;

  /// The updates around it, to tell a failure that a later try made up for.
  final Iterable<UpdateItem> among;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final names = ref.watch(resourceNamesProvider);
    final target = names[update.targetId] ?? (update.targetType == 'System' ? 'System' : update.targetType);
    final past = workedAfter(update, among) != null;
    final tone = update.inProgress ? Tone.busy : (update.success ? Tone.success : (past ? Tone.idle : Tone.danger));
    final result = update.inProgress
        ? 'Running'
        : (update.success ? 'Done' : (past ? 'Failed, worked later' : 'Failed'));
    return InkWell(
      onTap: update.id.isEmpty ? null : () => context.push(Routes.update(update.id)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x3),
        child: Row(
          children: [
            StatusDot(tone),
            const SizedBox(width: Space.x3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${humanizeOperation(update.operation)} · $target',
                    style: context.text.bodyMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$result${update.operator.isEmpty ? '' : ' · ${update.operator}'}',
                    style: context.text.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: Space.x2),
            Text(Fmt.ago(update.startTs), style: monoStyle(context, size: 11, color: p.textMuted)),
          ],
        ),
      ),
    );
  }
}
