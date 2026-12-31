import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/util/format.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../proxmox/words.dart';
import '../ui/pages.dart';
import 'guest_screen.dart';
import 'models.dart';

void openGuest(BuildContext context, String system, Guest g) =>
    unawaited(openPage<void>(context, GuestScreen(system: system, vmid: g.vmid, first: g)));

/// One guest in a list, with what it uses now.
class GuestTile extends StatelessWidget {
  const GuestTile({super.key, required this.system, required this.guest, this.showNode = false, this.open});

  final String system;
  final Guest guest;
  final bool showNode;

  /// Opens it another way than as a guest of this server.
  final void Function(BuildContext context, Guest g)? open;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, g = guest;
    return Panel(
      onTap: () => open == null ? openGuest(context, system, g) : open!(context, g),
      child: Row(
        children: [
          Icon(g.isVm ? Ic.monitor : Ic.container, size: 18, color: p.textSecondary),
          const SizedBox(width: Space.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        g.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: Space.x2),
                    Text('${g.vmid}', style: monoStyle(context, size: 12, color: p.textMuted)),
                  ],
                ),
                Text(
                  dots([
                    if (showNode) g.node,
                    if (g.running) ...[
                      'CPU ${Fmt.percent(g.cpu)}',
                      '${Fmt.bytes(g.j.number('mem'))} of ${Fmt.bytes(g.j.number('maxmem'))}',
                    ] else ...[
                      many(g.j.integer('maxcpu'), 'CPU'),
                      Fmt.bytes(g.j.number('maxmem')),
                    ],
                    if (g.pool.isNotEmpty) g.pool,
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall!.copyWith(color: p.textSecondary),
                ),
                if (g.tags.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.x1),
                    child: Wrap(spacing: Space.x1, children: [for (final t in g.tags.take(5)) Tag(t)]),
                  ),
              ],
            ),
          ),
          const SizedBox(width: Space.x2),
          StatusLabel('', text: g.words, tone: g.tone, dense: true),
        ],
      ),
    );
  }
}
