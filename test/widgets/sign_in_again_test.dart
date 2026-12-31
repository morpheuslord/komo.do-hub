import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/auth_api.dart';
import 'package:komodo_hub/core/api/credentials.dart';
import 'package:komodo_hub/core/models/profile.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/features/auth/login_screen.dart';
import 'package:komodo_hub/state/session.dart';
import 'package:komodo_hub/state/settings.dart';
import 'package:komodo_hub/ui/theme/theme.dart';

import '../support/harness.dart';

/// A session that is signed out, with one saved server.
class _SignedOutSession extends SessionController {
  _SignedOutSession(this.profile, {this.request});
  final ServerProfile profile;
  final SignInRequest? request;

  @override
  SessionState build() => SignedOut(profiles: [profile], request: request);
}

/// Signing in again asks only for what is missing.
void main() {
  final screenshots = Platform.environment['SCREENSHOTS'] == '1';

  setUpAll(loadFonts);

  ServerProfile profile(AuthMethod method) => ServerProfile(
    id: 'lab',
    name: 'lab',
    address: Uri.parse('http://10.0.0.7:9120'),
    method: method,
    allowInsecureHttp: true,
    username: method == AuthMethod.password ? 'cj' : null,
  );

  Future<void> pump(WidgetTester tester, _SignedOutSession session) async {
    tester.view.physicalSize = const Size(412, 915) * 2.625;
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          vaultProvider.overrideWithValue(Vault(MemoryKeyValueStore())),
          sessionProvider.overrideWith(() => session),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Palette.dark),
          home: const LoginScreen(again: true),
        ),
      ),
    );
    await settle(tester);
  }

  /// The labels of the fields on screen.
  List<String> fields(WidgetTester tester) => [
    for (final f in tester.widgetList<TextField>(find.byType(TextField))) f.decoration!.labelText!,
  ];

  String textOf(WidgetTester tester, String label) => tester
      .widgetList<TextField>(find.byType(TextField))
      .firstWhere((f) => f.decoration!.labelText == label)
      .controller!
      .text;

  Future<void> shot(WidgetTester tester, String name) async {
    if (screenshots) await expectLater(find.byType(MaterialApp), matchesGoldenFile('../goldens/$name.png'));
  }

  testWidgets('a password server asks only for the password', (tester) async {
    final p = profile(AuthMethod.password);
    await pump(
      tester,
      _SignedOutSession(
        p,
        request: SignInRequest(
          profile: p,
          message: 'lab refused the saved sign-in: Invalid login credentials',
          saved: const JwtCredentials(jwt: 'a.b.c', username: 'cj', password: 'old'),
        ),
      ),
    );
    expect(find.text('Sign in to lab'), findsOneWidget);
    expect(fields(tester), ['Username', 'Password']);
    expect(textOf(tester, 'Username'), 'cj');
    expect(textOf(tester, 'Password'), isEmpty);
    await shot(tester, 'sign_in_again_password');

    // The rest is one tap away, filled in.
    await tester.tap(find.text('Change server details'));
    await settle(tester);
    expect(textOf(tester, 'Komodo Core address'), 'http://10.0.0.7:9120');
    expect(textOf(tester, 'Name (optional)'), 'lab');
  });

  testWidgets('an API key server asks for the secret', (tester) async {
    final p = profile(AuthMethod.apiKey);
    await pump(
      tester,
      _SignedOutSession(
        p,
        request: SignInRequest(
          profile: p,
          message: 'refused',
          saved: const ApiKeyCredentials(key: 'K-1', secret: 'S-1'),
        ),
      ),
    );
    expect(fields(tester), ['API key', 'API secret']);
    expect(textOf(tester, 'API key'), 'K-1');
    expect(textOf(tester, 'API secret'), isEmpty);
  });

  testWidgets('a signing key server keeps its key and shows the public half', (tester) async {
    final p = profile(AuthMethod.signingKey);
    await tester.runAsync(
      () => pump(
        tester,
        _SignedOutSession(
          p,
          request: SignInRequest(
            profile: p,
            message: 'refused',
            saved: SigningKeyCredentials(seed: Uint8List(32)),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(fields(tester), isEmpty);
    expect(find.text('Add this public key in Komodo'), findsOneWidget);
    expect(find.text('Create a key pair'), findsNothing);
  });

  testWidgets('an accepted password asks only for the code', (tester) async {
    final p = profile(AuthMethod.password);
    await pump(
      tester,
      _SignedOutSession(
        p,
        request: SignInRequest(
          profile: p,
          message: 'Your session ended. Enter a new code to sign in again',
          saved: const JwtCredentials(jwt: '', username: 'cj', password: 'pw'),
          login: LocalLogin(p),
        ),
      ),
    );
    expect(fields(tester), ['Six digit code']);
    expect(find.text('Verify code'), findsOneWidget);
    await shot(tester, 'sign_in_again_code');
  });
}
