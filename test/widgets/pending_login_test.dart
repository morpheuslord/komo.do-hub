import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/models/profile.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/features/auth/login_screen.dart';
import 'package:komodo_hub/state/session.dart';
import 'package:komodo_hub/state/settings.dart';
import 'package:komodo_hub/ui/theme/theme.dart';

import '../support/harness.dart';

class _SignedOut extends SessionController {
  @override
  SessionState build() => const SignedOut(profiles: <ServerProfile>[]);
}

/// A Core that asks for a one-time code, and keeps what it was sent.
Future<(HttpServer, List<String>)> _core() async {
  final seen = <String>[];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    seen.add('${req.uri} ${req.headers} ${await utf8.decoder.bind(req).join()}');
    req.response.headers.contentType = ContentType.json;
    req.response.write(
      req.uri.path.contains('GetLoginOptions')
          ? jsonEncode({'local': true})
          : jsonEncode({
              'type': 'Totp',
              'data': {'token': 'first-step'},
            }),
    );
    await req.response.close();
  });
  return (server, seen);
}

void main() {
  setUpAll(loadFonts);

  testWidgets('a login waiting for its code does not follow to another address', (tester) async {
    tester.view.physicalSize = const Size(412, 1600) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    HttpOverrides.global = null;
    await tester.runAsync(() async {
      final (first, firstSeen) = await _core();
      final (second, secondSeen) = await _core();
      Future<void> wait() async {
        for (var i = 0; i < 8; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            vaultProvider.overrideWithValue(Vault(MemoryKeyValueStore())),
            sessionProvider.overrideWith(_SignedOut.new),
          ],
          child: MaterialApp(theme: buildTheme(Palette.dark), home: const LoginScreen()),
        ),
      );
      await wait();
      Finder field(String label) =>
          find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText ?? '').startsWith(label));
      // The keyboard follows the focus, which moves only between frames.
      Future<void> enter(String label, String text) async {
        await tester.showKeyboard(field(label));
        await wait();
        tester.testTextInput.enterText(text);
        await wait();
      }

      Future<void> press(String text) async {
        await tester.tap(find.widgetWithText(FilledButton, text));
        await wait();
      }

      await tester.tap(find.text('Password'));
      await wait();
      await enter('Komodo Core address', 'http://127.0.0.1:${first.port}');
      await enter('Username', 'cj');
      await enter('Password', 'pw');
      await wait();
      await tester.tap(find.byType(Checkbox));
      await wait();
      await press('Connect');
      expect(field('Six digit code'), findsOneWidget);
      final before = firstSeen.length;

      await enter('Komodo Core address', 'http://127.0.0.1:${second.port}');
      await enter('Six digit code', '123456');
      await wait();
      await press('Verify code');
      expect(firstSeen.length, before, reason: 'the code went to the first server');
      expect(secondSeen.join('\n'), isNot(anyOf(contains('123456'), contains('first-step'))));

      await tester.pumpWidget(const SizedBox());
      await first.close(force: true);
      await second.close(force: true);
    });
  });
}
