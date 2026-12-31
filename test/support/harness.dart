import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/state/actions.dart';
import 'package:komodo_hub/state/session.dart';
import 'package:komodo_hub/state/settings.dart';
import 'package:komodo_hub/ui/theme/theme.dart';

import 'fake_client.dart';

class FakeSession extends SessionController {
  FakeSession(this.client);
  final FakeKomodoClient client;

  @override
  SessionState build() => SignedIn(profile: client.profile, client: client, profiles: [client.profile]);
}

/// Loads the app's fonts so text renders as on a device instead of boxes.
Future<void> loadFonts() async {
  Future<void> load(String family, List<String> assets) async {
    final loader = FontLoader(family);
    for (final a in assets) {
      loader.addFont(rootBundle.load(a));
    }
    await loader.load();
  }

  await load('SpaceGrotesk', [
    'assets/fonts/SpaceGrotesk-400.ttf',
    'assets/fonts/SpaceGrotesk-500.ttf',
    'assets/fonts/SpaceGrotesk-600.ttf',
  ]);
  await load('SpaceMono', ['assets/fonts/SpaceMono-Regular.ttf', 'assets/fonts/SpaceMono-Bold.ttf']);
  await load('packages/lucide_icons_flutter/Lucide300', [
    'packages/lucide_icons_flutter/assets/build_font/LucideVariable-w300.ttf',
  ]);
  // The back arrow of a pushed screen.
  await load('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']);
}

List<Override> _overrides(FakeKomodoClient c) => [
  vaultProvider.overrideWithValue(Vault(MemoryKeyValueStore())),
  initialSettingsProvider.overrideWithValue(const AppSettings(refreshSeconds: 0, liveUpdates: false)),
  sessionProvider.overrideWith(() => FakeSession(c)),
];

/// Pumps a few frames, without waiting for endless animations to settle.
Future<void> settle(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Pumps an app with a router of [routes] at [location], signed in to a
/// fake Komodo, for tests that navigate.
Future<GoRouter> pumpRouted(
  WidgetTester tester, {
  required String location,
  required List<RouteBase> routes,
  FakeKomodoClient? client,
}) async {
  tester.view.physicalSize = const Size(412, 915) * 2.625;
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  final router = GoRouter(initialLocation: location, routes: routes);
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: _overrides(client ?? FakeKomodoClient()),
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Palette.light),
        scaffoldMessengerKey: messengerKey,
        routerConfig: router,
      ),
    ),
  );
  await settle(tester);
  return router;
}

/// Pumps [screen] signed in to a fake Komodo, at a phone's size.
Future<void> pumpScreen(
  WidgetTester tester,
  Widget screen, {
  bool dark = false,
  FakeKomodoClient? client,
  Size size = const Size(412, 915),
}) async {
  tester.view.physicalSize = size * 2.625;
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  final c = client ?? FakeKomodoClient();
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: _overrides(c),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Palette.light),
        darkTheme: buildTheme(Palette.dark),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        scaffoldMessengerKey: messengerKey,
        home: screen,
      ),
    ),
  );
  await settle(tester);
}

/// Decodes the logo, which a test does not wait for by itself, so that
/// screenshots show it.
Future<void> loadLogo(WidgetTester tester) async {
  final context = tester.element(find.byType(MaterialApp));
  await tester.runAsync(() => precacheImage(const AssetImage('assets/images/logo-mark.png'), context));
  await tester.pump();
}
