import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
      overrides: [
        vaultProvider.overrideWithValue(Vault(MemoryKeyValueStore())),
        initialSettingsProvider.overrideWithValue(const AppSettings(refreshSeconds: 0, liveUpdates: false)),
        sessionProvider.overrideWith(() => FakeSession(c)),
      ],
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
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
