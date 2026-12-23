import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';

/// The signed in frame: a navigation bar on phones and a rail on wide
/// screens, around the five main sections.
class HomeShell extends StatelessWidget {
  const HomeShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  static const _destinations = [
    (Ic.layoutDashboard, 'Overview'),
    (Ic.server, 'Servers'),
    (Ic.layers, 'Stacks'),
    (Ic.box, 'Containers'),
    (Ic.ellipsis, 'More'),
  ];

  void _go(int index) {
    HapticFeedback.selectionClick();
    // Tapping the open section again goes back to its first screen.
    shell.goBranch(index, initialLocation: index == shell.currentIndex);
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final p = context.palette;
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: shell.currentIndex,
              onDestinationSelected: _go,
              labelType: NavigationRailLabelType.all,
              destinations: [
                for (final (icon, label) in _destinations)
                  NavigationRailDestination(icon: Icon(icon), label: Text(label)),
              ],
            ),
            VerticalDivider(width: 1, color: p.hairline),
            Expanded(child: shell),
          ],
        ),
      );
    }
    return Scaffold(
      body: shell,
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: p.hairline)),
        ),
        child: NavigationBar(
          selectedIndex: shell.currentIndex,
          onDestinationSelected: _go,
          destinations: [
            for (final (icon, label) in _destinations) NavigationDestination(icon: Icon(icon), label: label),
          ],
        ),
      ),
    );
  }
}
