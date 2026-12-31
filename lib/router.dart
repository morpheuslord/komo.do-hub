import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/api/sockets.dart';
import 'core/models/resources.dart';
import 'features/alerts/alerts_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/containers/container_detail_screen.dart';
import 'features/containers/containers_screen.dart';
import 'features/deployments/deployment_detail_screen.dart';
import 'features/deployments/deployment_editor_screen.dart';
import 'features/deployments/deployments_screen.dart';
import 'features/logs/log_screen.dart';
import 'features/overview/overview_screen.dart';
import 'features/resources/resource_detail_screen.dart';
import 'features/resources/resource_list_screen.dart';
import 'features/search/search_screen.dart';
import 'features/servers/server_detail_screen.dart';
import 'features/servers/servers_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/shell/home_shell.dart';
import 'features/shell/more_screen.dart';
import 'features/shell/splash_screen.dart';
import 'features/shell/welcome_screen.dart';
import 'features/stacks/stack_detail_screen.dart';
import 'features/stacks/stack_editor_screen.dart';
import 'features/stacks/stacks_screen.dart';
import 'features/terminal/terminal_screen.dart';
import 'features/updates/update_detail_screen.dart';
import 'features/updates/updates_screen.dart';
import 'state/actions.dart';
import 'state/session.dart';
import 'systems/state/komodo_health.dart' show manyConnectionsProvider;
import 'systems/state/systems.dart';
import 'systems/ui/choose_system_screen.dart';
import 'systems/ui/control_center_screen.dart';
import 'systems/ui/pages.dart';
import 'systems/ui/system_editor_screen.dart';
import 'systems/ui/system_home_screen.dart';

final _rootKey = GlobalKey<NavigatorState>(debugLabel: 'root');

/// Paths of the app, in one place.
abstract final class Routes {
  static const splash = '/splash';
  static const welcome = '/welcome';
  static const overview = '/overview';
  static const servers = '/servers';
  static const stacks = '/stacks';
  static const containers = '/containers';
  static const more = '/more';
  static const deployments = '/deployments';
  static const updates = '/updates';
  static const alerts = '/alerts';
  static const settings = '/settings';
  static const search = '/search';
  static const terminal = '/terminal';
  static const logs = '/logs';

  /// Every connection, of any kind: the app's home once there is one.
  static const control = '/control';
  static const addKomodo = '/control/add/komodo';

  /// Signing in again to the saved Komodo server that needs the person.
  static const signInAgain = '/control/sign-in';
  static const addSystem = '/control/add';
  static String system(String id) => '/systems/${Uri.encodeComponent(id)}';
  static String editSystem(String id) => '/systems/${Uri.encodeComponent(id)}/edit';
  static String newSystem(String type) => '/control/add/$type';
  static String editKomodo(String id) => '/control/komodo/${Uri.encodeComponent(id)}';

  static const newStack = '/stacks/new';
  static const newDeployment = '/deployments/new';

  static String server(String id) => '/servers/${Uri.encodeComponent(id)}';
  static String editStack(String id) => '/stacks/${Uri.encodeComponent(id)}/edit';
  static String editDeployment(String id) => '/deployments/${Uri.encodeComponent(id)}/edit';
  static String stack(String id) => '/stacks/${Uri.encodeComponent(id)}';
  static String deployment(String id) => '/deployments/${Uri.encodeComponent(id)}';
  static String container(String serverId, String name) =>
      '/containers/${Uri.encodeComponent(serverId)}/${Uri.encodeComponent(name)}';
  static String resources(ResourceKind kind) => '/r/${kind.name}';
  static String resource(ResourceKind kind, String id) => '/r/${kind.name}/${Uri.encodeComponent(id)}';
  static String update(String id) => '/updates/${Uri.encodeComponent(id)}';

  /// Whether [location] needs no open Komodo server.
  static bool worksSignedOut(String location) =>
      location == welcome || location.startsWith(control) || location.startsWith('/systems/') || location == settings;

  /// The detail screen of any resource.
  static String detail(ResourceKind kind, String id) => switch (kind) {
    ResourceKind.server => server(id),
    ResourceKind.stack => stack(id),
    ResourceKind.deployment => deployment(id),
    _ => resource(kind, id),
  };
}

/// Goes to all connections. For someone with Komodo alone that is a side
/// step from their server, so back leads there again.
void openConnections(BuildContext context) {
  final komodoOnly = !ProviderScope.containerOf(context, listen: false).read(manyConnectionsProvider);
  komodoOnly ? unawaited(context.push(Routes.control)) : context.go(Routes.control);
}

/// Where the app starts, and where it goes when a page has nothing to show.
///
/// Someone whose only connections are Komodo servers starts in the one that
/// was open. With anything else beside it, no system goes first.
String _home(SessionState session, SystemsState systems) {
  final (saved, request) = switch (session) {
    SignedIn() => (true, null),
    SignedOut(:final profiles, :final request) => (profiles.isNotEmpty, request),
    SessionLoading() => (false, null),
  };
  if (!saved && systems.systems.isEmpty) return Routes.welcome;
  if (systems.systems.isNotEmpty) return Routes.control;
  if (session is SignedIn) return Routes.overview;
  return request != null ? Routes.signInAgain : Routes.control;
}

/// Re-runs the router's redirect when the session or the connections change.
class _SessionListenable extends ChangeNotifier {
  _SessionListenable(Ref ref) {
    ref
      ..listen(sessionProvider, (_, _) => notifyListeners())
      ..listen(systemsProvider.select((s) => (s.loaded, s.systems.isEmpty)), (_, _) => notifyListeners());
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final listenable = _SessionListenable(ref);
  ref.onDispose(listenable.dispose);

  final router = GoRouter(
    navigatorKey: _rootKey,
    initialLocation: Routes.splash,
    refreshListenable: listenable,
    debugLogDiagnostics: false,
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      final systems = ref.read(systemsProvider);
      final loc = state.matchedLocation;
      if (session is SessionLoading || !systems.loaded) return loc == Routes.splash ? null : Routes.splash;
      final home = _home(session, systems);
      if (loc == Routes.splash) return home;
      // The last connection was removed.
      if (loc == Routes.control && home == Routes.welcome) return home;
      // Other systems work without a Komodo server.
      if (session is SignedOut && !Routes.worksSignedOut(loc)) {
        return session.request != null ? Routes.signInAgain : home;
      }
      return null;
    },
    routes: [
      GoRoute(path: Routes.splash, builder: (_, _) => const SplashScreen()),
      GoRoute(path: Routes.welcome, builder: (_, _) => const WelcomeScreen()),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => HomeShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: Routes.overview, builder: (_, _) => const OverviewScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: Routes.servers, builder: (_, _) => const ServersScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: Routes.stacks, builder: (_, _) => const StacksScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: Routes.containers, builder: (_, _) => const ContainersScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: Routes.more, builder: (_, _) => const MoreScreen())],
          ),
        ],
      ),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: '/servers/:id',
        builder: (_, s) => ServerDetailScreen(id: s.pathParameters['id']!),
      ),
      // Before /stacks/:id, so "new" isn't read as an id.
      GoRoute(parentNavigatorKey: _rootKey, path: Routes.newStack, builder: (_, _) => const StackCreateScreen()),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: '/stacks/:id',
        builder: (_, s) => StackDetailScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: '/stacks/:id/edit',
        builder: (_, s) => StackEditScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: '/containers/:server/:name',
        builder: (_, s) =>
            ContainerDetailScreen(serverId: s.pathParameters['server']!, name: s.pathParameters['name']!),
      ),
      GoRoute(parentNavigatorKey: _rootKey, path: Routes.deployments, builder: (_, _) => const DeploymentsScreen()),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: Routes.newDeployment,
        builder: (_, _) => const DeploymentEditorScreen(),
      ),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: '/deployments/:id',
        builder: (_, s) => DeploymentDetailScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: '/deployments/:id/edit',
        builder: (_, s) => DeploymentEditorScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: '/r/:kind',
        builder: (_, s) => ResourceListScreen(kind: _kind(s.pathParameters['kind'])),
      ),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: '/r/:kind/:id',
        builder: (_, s) => ResourceDetailScreen(kind: _kind(s.pathParameters['kind']), id: s.pathParameters['id']!),
      ),
      GoRoute(parentNavigatorKey: _rootKey, path: Routes.updates, builder: (_, _) => const UpdatesScreen()),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: '/updates/:id',
        builder: (_, s) => UpdateDetailScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(parentNavigatorKey: _rootKey, path: Routes.alerts, builder: (_, _) => const AlertsScreen()),
      GoRoute(parentNavigatorKey: _rootKey, path: Routes.search, builder: (_, _) => const SearchScreen()),
      GoRoute(parentNavigatorKey: _rootKey, path: Routes.settings, builder: (_, _) => const SettingsScreen()),
      // Nested, so that back from any of them leads to the connections.
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: Routes.control,
        builder: (_, _) => const ControlCenterScreen(),
        routes: [
          GoRoute(
            parentNavigatorKey: _rootKey,
            path: 'sign-in',
            builder: (_, s) =>
                LoginScreen(again: true, request: s.extra is SignInRequest ? s.extra! as SignInRequest : null),
          ),
          GoRoute(
            parentNavigatorKey: _rootKey,
            path: 'komodo/:id',
            builder: (_, s) => EditKomodoScreen(id: s.pathParameters['id']!),
          ),
          GoRoute(
            parentNavigatorKey: _rootKey,
            path: 'add',
            builder: (_, _) => const ChooseSystemScreen(),
            routes: [
              // Before :type, so "komodo" isn't read as one.
              GoRoute(parentNavigatorKey: _rootKey, path: 'komodo', builder: (_, _) => const LoginScreen()),
              GoRoute(
                parentNavigatorKey: _rootKey,
                path: ':type',
                builder: (_, s) => SystemEditorScreen(typeId: s.pathParameters['type']),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: '/systems/:id',
        builder: (_, s) => SystemHomeScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: '/systems/:id/edit',
        builder: (_, s) => SystemEditorScreen(systemId: s.pathParameters['id']),
      ),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: Routes.terminal,
        builder: (_, s) => TerminalScreen(target: s.extra! as TerminalTarget),
      ),
      GoRoute(
        parentNavigatorKey: _rootKey,
        path: Routes.logs,
        builder: (_, s) => LogScreen(source: s.extra! as LogSource),
      ),
    ],
  );

  openUpdate = (id) => router.push(Routes.update(id));
  appNavigator = () => _rootKey.currentState;
  ref.onDispose(() {
    openUpdate = null;
    router.dispose();
  });
  return router;
});

ResourceKind _kind(String? name) =>
    ResourceKind.values.firstWhere((k) => k.name == name, orElse: () => ResourceKind.build);
