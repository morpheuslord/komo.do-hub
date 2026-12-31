import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/icons.dart';
import '../core/system_profile.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import '../ui/system_editor_screen.dart';
import '../ui/system_home_screen.dart';
import 'models.dart';

/// The saved connection that reaches the same server without Datacenter
/// Manager in between, if there is one.
SystemProfile? directOf(WidgetRef ref, Remote remote) {
  final hosts = {for (final a in remote.addresses) _host(a)};
  final web = Uri.tryParse(remote.j.str('web-url'))?.host ?? '';
  if (web.isNotEmpty) hosts.add(web);
  return ref
      .watch(systemsProvider)
      .systems
      .where((s) => s.type == remote.type && hosts.contains(s.address.host.toLowerCase()))
      .firstOrNull;
}

String _host(String address) => (Uri.tryParse('https://$address')?.host ?? address).toLowerCase();

/// Leads to the same server with everything it can do, because Datacenter
/// Manager passes only part of it on.
class DirectPanel extends ConsumerWidget {
  const DirectPanel({super.key, required this.remote, required this.missing, this.open});

  final Remote remote;

  /// What needs the direct connection, like "Disks and backups".
  final String missing;

  /// What to open there. The server's home when null.
  final Widget Function(String system)? open;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final direct = directOf(ref, remote);
    final port = remote.isBackup ? 8007 : 8006;
    return LinkPanel([
      if (direct != null)
        LinkRow(
          Ic.arrowUpRight,
          'Open it directly',
          () => openPage<void>(context, open?.call(direct.id) ?? SystemHomeScreen(id: direct.id)),
          subtitle: '$missing, in ${direct.name}',
        )
      else
        LinkRow(Ic.plus, 'Add a direct connection', () {
          final at = remote.addresses.firstOrNull ?? '';
          openPage<void>(
            context,
            SystemEditorScreen(
              typeId: remote.type,
              address: at.isEmpty ? null : 'https://${at.contains(RegExp(r':\d+$')) ? at : '$at:$port'}',
              name: remote.name,
            ),
          );
        }, subtitle: '$missing: Datacenter Manager doesn’t pass that on'),
    ]);
  }
}
