import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/api/credentials.dart';
import 'package:komodo_hub/core/models/profile.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/features/auth/login_screen.dart';
import 'package:komodo_hub/features/overview/overview_screen.dart';
import 'package:komodo_hub/features/shell/welcome_screen.dart';
import 'package:komodo_hub/router.dart';
import 'package:komodo_hub/state/actions.dart';
import 'package:komodo_hub/state/session.dart';
import 'package:komodo_hub/state/settings.dart';
import 'package:komodo_hub/systems/core/system_profile.dart';
import 'package:komodo_hub/systems/registry.dart';
import 'package:komodo_hub/systems/state/systems.dart';
import 'package:komodo_hub/systems/ui/choose_system_screen.dart';
import 'package:komodo_hub/systems/ui/control_center_screen.dart';
import 'package:komodo_hub/systems/ui/system_editor_screen.dart';
import 'package:komodo_hub/ui/theme/theme.dart';

import '../support/fake_client.dart';
import '../support/fake_system.dart';
import '../support/harness.dart';
import '../support/systems_showcase.dart';

/// Signed out of a saved Komodo server, with a fixed answer to opening it.
class _SignedOut extends SessionController {
  _SignedOut(this.profile, {this.request, this.onSwitch});
  final ServerProfile profile;
  final SignInRequest? request;
  final SignInRequest? Function()? onSwitch;
  int switches = 0;

  @override
  SessionState build() => SignedOut(profiles: [profile], request: request);

  @override
  Future<SignInRequest?> switchTo(ServerProfile profile) async {
    switches++;
    return onSwitch!();
  }
}

/// The way from an app without a connection to its first one, and where the
/// app opens after that.
void main() {
  final screenshots = Platform.environment['SCREENSHOTS'] == '1';
  setUpAll(loadFonts);

  final lab = ServerProfile(
    id: 'lab',
    name: 'lab',
    address: Uri.parse('http://10.0.0.7:9120'),
    method: AuthMethod.password,
    allowInsecureHttp: true,
    username: 'cj',
  );

  /// The app with its own router, over [vault] or the given session.
  Future<ProviderContainer> start(
    WidgetTester tester, {
    Vault? vault,
    SessionController Function()? session,
    List<SystemProfile>? systems,
    bool dark = false,
    Size size = const Size(412, 1400),
  }) async {
    tester.view.physicalSize = size * 2.625;
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final client = showcaseClient('pve', id: 'sys', name: 'Rack');
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          vaultProvider.overrideWithValue(vault ?? Vault(MemoryKeyValueStore())),
          initialSettingsProvider.overrideWithValue(const AppSettings(refreshSeconds: 0, liveUpdates: false)),
          if (session != null) sessionProvider.overrideWith(session),
          if (systems != null) systemsProvider.overrideWith(() => FakeSystems(systems)),
          systemClientProvider('sys').overrideWith((ref) async => client),
        ],
        child: Consumer(
          builder: (_, ref, _) => MaterialApp.router(
            debugShowCheckedModeBanner: false,
            theme: buildTheme(dark ? Palette.dark : Palette.light),
            scaffoldMessengerKey: messengerKey,
            routerConfig: ref.watch(routerProvider),
          ),
        ),
      ),
    );
    await settle(tester);
    return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await settle(tester);
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    testWidgets('the way in, $theme', (tester) async {
      Future<void> picture(String name) async {
        expect(tester.takeException(), isNull);
        if (!screenshots) return;
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('../goldens/${name}_$theme.png'));
      }

      await start(tester, dark: dark, size: const Size(412, 915));
      await loadLogo(tester);
      await picture('welcome');
      await tap(tester, 'Get started');
      await picture('choose_system');
      await tap(tester, 'Komodo');
      await picture('login');
      await back(tester);
      await tap(tester, 'Proxmox VE');
      await picture('connect_pve');
      await leave(tester);
    });
  }

  for (final (what, size, text) in [
    ('a small phone', const Size(320, 568), 1.0),
    ('large text', const Size(360, 640), 2.0),
  ]) {
    testWidgets('the way in fits $what', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await start(tester, size: size);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Get started'));
      await tap(tester, 'Get started');
      expect(tester.takeException(), isNull);
      await tap(tester, 'Komodo');
      expect(tester.takeException(), isNull);
      await leave(tester);
    });
  }

  testWidgets('nothing saved: welcome, then every system alike, then its own page', (tester) async {
    await start(tester);
    expect(find.byType(WelcomeScreen), findsOneWidget);
    expect(find.text('Privacy policy'), findsOneWidget);

    await tap(tester, 'Get started');
    expect(find.byType(ChooseSystemScreen), findsOneWidget);
    for (final name in ['Komodo', for (final t in systemTypes) t.name]) {
      expect(find.text(name), findsOneWidget);
    }

    await tap(tester, 'Komodo');
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('Connect to Komodo'), findsOneWidget);
    await back(tester);
    for (final t in systemTypes) {
      await tap(tester, t.name);
      expect(find.byType(SystemEditorScreen), findsOneWidget);
      expect(find.text('Connect to ${t.name}'), findsOneWidget);
      await back(tester);
    }
    await back(tester);
    expect(find.byType(WelcomeScreen), findsOneWidget);
    await leave(tester);
  });

  testWidgets('what an earlier build saved is there, and the app opens on it', (tester) async {
    final vault = Vault(MemoryKeyValueStore());
    await vault.upsertProfile(lab);
    await vault.saveCredentials('lab', const JwtCredentials(jwt: '', username: 'cj', password: 'pw'));
    await vault.upsertSystem(fakeSystem('pve', name: 'Rack'));
    await vault.saveSystemCredentials('sys', const SystemCredentials(username: 'root@pam', password: 'pw'));
    await start(tester, vault: vault);
    expect(find.byType(ControlCenterScreen), findsOneWidget);
    expect(find.text('lab'), findsWidgets);
    expect(find.text('Rack'), findsWidgets);
    await leave(tester);
  });

  testWidgets('Komodo alone opens as before, and back from the list returns to it', (tester) async {
    await start(tester, session: () => FakeSession(FakeKomodoClient()), systems: const []);
    expect(find.byType(OverviewScreen), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    await tap(tester, 'More');
    await tester.scrollUntilVisible(find.text('Control center'), 200, scrollable: find.byType(Scrollable).last);
    await tap(tester, 'Control center');
    expect(find.byType(ControlCenterScreen), findsOneWidget);
    await back(tester);
    expect(find.byType(ControlCenterScreen), findsNothing);
    await leave(tester);
  });

  testWidgets('with other systems no one goes first, and back from Komodo leads to all', (tester) async {
    await start(
      tester,
      session: () => FakeSession(FakeKomodoClient()),
      systems: [fakeSystem('pve', name: 'Rack')],
    );
    expect(find.byType(ControlCenterScreen), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    await tap(tester, container.read(activeProfileProvider)!.name);
    expect(find.byType(OverviewScreen), findsOneWidget);
    await back(tester);
    expect(find.byType(ControlCenterScreen), findsOneWidget);
    await tap(tester, container.read(activeProfileProvider)!.name);
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    expect(find.byType(ControlCenterScreen), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a session that ended asks at once, with the connections behind it', (tester) async {
    await start(
      tester,
      session: () => _SignedOut(
        lab,
        request: SignInRequest(profile: lab, message: 'lab refused the saved sign-in'),
      ),
      systems: const [],
    );
    expect(find.text('Sign in to lab'), findsOneWidget);
    expect(find.text('lab refused the saved sign-in'), findsOneWidget);
    await back(tester);
    expect(find.byType(ControlCenterScreen), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a saved server that needs the person fills its page in', (tester) async {
    await start(
      tester,
      session: () => _SignedOut(
        lab,
        onSwitch: () => SignInRequest(profile: lab, message: 'Enter your password once more'),
      ),
      systems: const [],
    );
    expect(find.byType(ControlCenterScreen), findsOneWidget);
    await tap(tester, 'lab');
    expect(find.text('Sign in to lab'), findsOneWidget);
    final user = tester
        .widgetList<TextField>(find.byType(TextField))
        .firstWhere((f) => f.decoration!.labelText == 'Username');
    expect(user.controller!.text, 'cj');
    await leave(tester);
  });

  testWidgets('a saved server that can’t be reached offers a retry and no form', (tester) async {
    final session = _SignedOut(lab, onSwitch: () => throw const NetworkException('No route to 10.0.0.7'));
    await start(tester, session: () => session, systems: const []);
    await tap(tester, 'lab');
    expect(find.textContaining('No route to 10.0.0.7'), findsWidgets);
    expect(find.byType(LoginScreen), findsNothing);
    await tap(tester, 'Retry');
    expect(session.switches, 2);
    await leave(tester);
  });

  testWidgets('removing the last connection leads back to the welcome', (tester) async {
    final vault = Vault(MemoryKeyValueStore());
    await vault.upsertSystem(fakeSystem('pve', name: 'Rack'));
    final container = await start(tester, vault: vault);
    expect(find.byType(ControlCenterScreen), findsOneWidget);
    await container.read(systemsProvider.notifier).remove('sys');
    await settle(tester);
    expect(find.byType(WelcomeScreen), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a first connection does not lose its page while it is saved', (tester) async {
    final container = await start(tester);
    await tap(tester, 'Get started');
    await tap(tester, 'Proxmox VE');
    // Saved, while the page may still ask about a token.
    await container.read(systemsProvider.notifier).update(fakeSystem('pve', name: 'Rack'));
    await settle(tester);
    expect(find.byType(SystemEditorScreen), findsOneWidget);
    await leave(tester);
  });
}
