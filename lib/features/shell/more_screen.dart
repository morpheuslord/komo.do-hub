import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/resources.dart';
import '../../router.dart';
import '../../state/session.dart';
import '../../systems/ui/system_choices.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/systems.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/surfaces.dart';

/// Everything that doesn't fit in the navigation bar.
class MoreScreen extends ConsumerWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(activeProfileProvider);
    final p = context.palette;
    Widget entry(IconData icon, String label, String route, {String? detail}) => ListTile(
      leading: Icon(icon, size: 20, color: p.textSecondary),
      title: Text(label),
      subtitle: detail == null ? null : Text(detail),
      trailing: Icon(Ic.chevronRight, size: 18, color: p.textMuted),
      onTap: () => context.push(route),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('More')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: Space.x8),
        children: [
          if (profile != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
              child: Panel(
                onTap: () => openConnections(context),
                child: Row(
                  children: [
                    ExcludeSemantics(child: SizedBox(width: 40, child: DrawingView(SystemMark(komodoChoice.mark)))),
                    const SizedBox(width: Space.x3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(profile.name, style: context.text.titleSmall),
                          const SizedBox(height: 2),
                          Text(
                            profile.displayAddress,
                            style: monoStyle(context, size: 11.5, color: p.textMuted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    if (profile.lastVersion != null)
                      Text('v${profile.lastVersion}', style: monoStyle(context, size: 11.5, color: p.textSecondary)),
                    const SizedBox(width: Space.x2),
                    Icon(Ic.arrowLeftRight, size: 18, color: p.textMuted),
                  ],
                ),
              ),
            ),
          const SectionHeader('Resources'),
          entry(Ic.rocket, 'Deployments', Routes.deployments),
          entry(Ic.hammer, 'Builds', Routes.resources(ResourceKind.build)),
          entry(Ic.gitBranch, 'Repos', Routes.resources(ResourceKind.repo)),
          entry(Ic.workflow, 'Procedures', Routes.resources(ResourceKind.procedure)),
          entry(Ic.zap, 'Actions', Routes.resources(ResourceKind.action)),
          entry(Ic.folderSync, 'Resource syncs', Routes.resources(ResourceKind.sync)),
          entry(Ic.network, 'Swarms', Routes.resources(ResourceKind.swarm)),
          entry(Ic.factory, 'Builders', Routes.resources(ResourceKind.builder)),
          entry(Ic.megaphone, 'Alerters', Routes.resources(ResourceKind.alerter)),
          const SectionHeader('Activity'),
          entry(Ic.history, 'Updates', Routes.updates, detail: 'Everything that ran, with its logs'),
          entry(Ic.bell, 'Alerts', Routes.alerts),
          const SectionHeader('App'),
          ListTile(
            leading: Icon(Ic.layoutGrid, size: 20, color: p.textSecondary),
            title: const Text('Control center'),
            subtitle: const Text('Every connection side by side, and new ones'),
            trailing: Icon(Ic.chevronRight, size: 18, color: p.textMuted),
            onTap: () => openConnections(context),
          ),
          entry(Ic.search, 'Search', Routes.search),
          entry(Ic.settings, 'Settings', Routes.settings),
        ],
      ),
    );
  }
}
