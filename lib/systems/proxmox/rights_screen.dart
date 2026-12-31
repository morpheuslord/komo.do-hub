import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/surfaces.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';

/// What one user or token may do, path by path.
class RightsScreen extends ConsumerWidget {
  const RightsScreen({super.key, required this.system, required this.who, this.field = 'auth-id'});
  final String system;
  final String who;

  /// What the call names a user or token.
  final String field;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = {field: who};
    return Scaffold(
      appBar: AppBar(title: Text(who)),
      body: SystemBody(
        system: system,
        value: watchGet(ref, system, '/access/permissions', query),
        onRetry: () => refreshGet(ref, system, '/access/permissions', query),
        builder: (context, data) {
          final paths = J.of(data).raw.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
          if (paths.isEmpty) return const EmptyState(icon: Ic.shieldOff, title: 'No rights at all');
          return ListView.separated(
            padding: pagePadding,
            itemCount: paths.length,
            separatorBuilder: (_, _) => const SizedBox(height: Space.x2),
            itemBuilder: (context, i) {
              final privileges = J.of(paths[i].value).raw;
              return Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(paths[i].key, style: monoStyle(context, size: 13)),
                    const SizedBox(height: Space.x1),
                    Text(
                      [
                        for (final e in privileges.entries)
                          e.value == 1 || e.value == true ? e.key : '${e.key} (only here)',
                      ].join(', '),
                      style: context.text.bodySmall,
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
