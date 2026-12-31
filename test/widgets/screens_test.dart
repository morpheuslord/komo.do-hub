import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/models/resources.dart';
import 'package:komodo_hub/features/alerts/alerts_screen.dart';
import 'package:komodo_hub/features/auth/login_screen.dart';
import 'package:komodo_hub/features/containers/container_detail_screen.dart';
import 'package:komodo_hub/features/containers/containers_screen.dart';
import 'package:komodo_hub/features/deployments/deployment_detail_screen.dart';
import 'package:komodo_hub/features/deployments/deployment_editor_screen.dart';
import 'package:komodo_hub/features/deployments/deployments_screen.dart';
import 'package:komodo_hub/features/overview/overview_screen.dart';
import 'package:komodo_hub/features/resources/resource_list_screen.dart';
import 'package:komodo_hub/features/servers/server_detail_screen.dart';
import 'package:komodo_hub/features/servers/servers_screen.dart';
import 'package:komodo_hub/features/settings/settings_screen.dart';
import 'package:komodo_hub/features/shell/more_screen.dart';
import 'package:komodo_hub/features/stacks/stack_detail_screen.dart';
import 'package:komodo_hub/features/stacks/stack_editor_screen.dart';
import 'package:komodo_hub/features/stacks/stacks_screen.dart';
import 'package:komodo_hub/features/updates/updates_screen.dart';
import 'package:komodo_hub/ui/drawings/drawing.dart';
import 'package:komodo_hub/ui/drawings/servers.dart';

import '../support/fake_client.dart';
import '../support/harness.dart';
import '../support/showcase.dart';

/// Renders every main screen in both themes against a fake Komodo and fails
/// on any exception or overflow. With SCREENSHOTS=1 it also writes PNGs to
/// test/goldens for reviewing the design.
void main() {
  final screenshots = Platform.environment['SCREENSHOTS'] == '1';

  setUpAll(loadFonts);

  final screens = <String, Widget Function()>{
    'login': () => const LoginScreen(),
    'overview': () => const OverviewScreen(),
    'servers': () => const ServersScreen(),
    'server_detail': () => const ServerDetailScreen(id: 's1'),
    'stacks': () => const StacksScreen(),
    'stack_detail': () => const StackDetailScreen(id: 'st1'),
    'containers': () => const ContainersScreen(),
    'container_detail': () => const ContainerDetailScreen(serverId: 's1', name: 'immich_server'),
    'deployments': () => const DeploymentsScreen(),
    'deployment_detail': () => const DeploymentDetailScreen(id: 'd1'),
    'stack_create': () => const StackCreateScreen(),
    'stack_edit': () => const StackEditScreen(id: 'st2'),
    'stack_edit_repo': () => const StackEditScreen(id: 'st1'),
    'deployment_create': () => const DeploymentEditorScreen(),
    'deployment_edit': () => const DeploymentEditorScreen(id: 'd1'),
    'builds': () => const ResourceListScreen(kind: ResourceKind.build),
    'updates': () => const UpdatesScreen(),
    'alerts': () => const AlertsScreen(),
    'more': () => const MoreScreen(),
    'settings': () => const SettingsScreen(),
  };

  for (final dark in [false, true]) {
    for (final entry in screens.entries) {
      final name = '${entry.key}_${dark ? 'dark' : 'light'}';
      testWidgets(name, (tester) async {
        await pumpScreen(
          tester,
          entry.value(),
          dark: dark,
          client: FakeKomodoClient(fixtures: showcaseFixtures()),
        );
        expect(tester.takeException(), isNull);
        if (screenshots) {
          await loadLogo(tester);
          await expectLater(find.byType(MaterialApp), matchesGoldenFile('../goldens/$name.png'));
        }
        if (entry.key == 'overview') {
          // The rack sits below what needs attention.
          final rack = find.byWidgetPredicate((w) => w is DrawingView && w.drawing is RackDrawing);
          await tester.scrollUntilVisible(rack, 300, scrollable: find.byType(Scrollable).first);
          await Scrollable.ensureVisible(tester.element(rack));
          await settle(tester);
          expect(tester.takeException(), isNull);
          if (screenshots) {
            await expectLater(
              find.byType(MaterialApp),
              matchesGoldenFile('../goldens/overview_rack_${dark ? 'dark' : 'light'}.png'),
            );
          }
        }
        // Let pending animations and timers finish before teardown.
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      });
    }

    // The other tabs of the stack editor, for both kinds of stack.
    for (final id in ['st1', 'st2']) {
      for (final tab in ['Environment', 'Settings']) {
        final name = 'stack_edit_${id}_${tab.toLowerCase()}_${dark ? 'dark' : 'light'}';
        testWidgets(name, (tester) async {
          await pumpScreen(tester, StackEditScreen(id: id), dark: dark);
          await tester.tap(find.text(tab));
          for (var i = 0; i < 6; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(tester.takeException(), isNull);
          if (screenshots) {
            await expectLater(find.byType(MaterialApp), matchesGoldenFile('../goldens/$name.png'));
          }
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 2));
        });
      }
    }
  }
}
