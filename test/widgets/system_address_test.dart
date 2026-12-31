import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/state/settings.dart';
import 'package:komodo_hub/systems/core/system_profile.dart';
import 'package:komodo_hub/systems/state/systems.dart';
import 'package:komodo_hub/systems/ui/system_editor_screen.dart';
import 'package:komodo_hub/ui/theme/theme.dart';

import '../support/harness.dart';

/// A Proxmox VE that asks for a one-time code, and keeps what it was sent.
Future<(HttpServer, List<String>)> _pve() async {
  final seen = <String>[];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final body = await utf8.decoder.bind(req).join();
    seen.add('${req.uri} ${req.headers} $body');
    req.response.headers.contentType = ContentType.json;
    final code = body.contains('tfa-challenge');
    req.response.write(
      jsonEncode({
        'data': switch (req.uri.path.split('/').last) {
          'domains' => [
            {'realm': 'pam', 'type': 'pam', 'default': 1},
          ],
          'ticket' => {
            'username': 'root@pam',
            'ticket': code ? 'PVE:root@pam:whole' : 'PVE:!tfa!${Uri.encodeComponent('{"totp":true}')}:half',
            'CSRFPreventionToken': 'csrf',
            if (!code) 'NeedTFA': 1,
          },
          'version' => {'version': '9.1.2', 'release': '9.1'},
          _ => null,
        },
      }),
    );
    await req.response.close();
  });
  return (server, seen);
}

void main() {
  setUpAll(loadFonts);

  testWidgets('a saved password goes to another address only after a yes', (tester) async {
    tester.view.physicalSize = const Size(412, 1600) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    HttpOverrides.global = null;
    await tester.runAsync(() async {
      final (first, firstSeen) = await _pve();
      final (second, secondSeen) = await _pve();
      Future<void> wait() async {
        for (var i = 0; i < 10; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      final vault = Vault(MemoryKeyValueStore());
      await vault.upsertSystem(
        SystemProfile(
          id: 's',
          type: 'pve',
          name: 'Rack',
          address: Uri.parse('http://127.0.0.1:${first.port}'),
          method: SystemAuthMethod.password,
          username: 'root@pam',
          allowInsecureHttp: true,
        ),
      );
      await vault.saveSystemCredentials('s', const SystemCredentials(username: 'root@pam', password: 'hunter2'));
      final container = ProviderContainer(retry: (_, _) => null, overrides: [vaultProvider.overrideWithValue(vault)]);
      container.read(systemsProvider);
      await wait();
      final router = GoRouter(
        initialLocation: '/edit',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(),
            routes: [
              GoRoute(
                path: 'edit',
                builder: (_, _) => const SystemEditorScreen(systemId: 's'),
              ),
            ],
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(theme: buildTheme(Palette.dark), routerConfig: router),
        ),
      );
      await wait();

      final to = 'http://127.0.0.1:${second.port}';
      await tester.showKeyboard(find.byType(TextField).first);
      await wait();
      tester.testTextInput.enterText(to);
      await wait();
      Future<void> press(String text) async {
        await tester.tap(find.widgetWithText(FilledButton, text));
        await wait();
      }

      // The address is asked how it lets people sign in, with nothing saved.
      await press('Continue');
      expect(secondSeen, isNotEmpty);
      await press('Save');
      expect(find.textContaining('still Rack?'), findsOneWidget);
      expect(secondSeen.join(), isNot(contains('hunter2')));

      await tester.tap(find.text('Cancel'));
      await wait();
      expect(secondSeen.join(), isNot(contains('hunter2')));
      expect((await vault.systems()).single.address.port, first.port);

      // The half-done sign-in of the new address stays with it.
      await press('Save');
      await press('Send it there');
      expect(secondSeen.join(), contains('hunter2'));
      expect(firstSeen.join(), isNot(contains('half')));
      expect((await vault.systems()).single.address.port, first.port);

      await tester.showKeyboard(find.byType(TextField).last);
      await wait();
      tester.testTextInput.enterText('123456');
      await wait();
      await tester.tap(find.byType(FilledButton).last);
      await wait();
      expect(secondSeen.join(), contains('123456'));
      expect(firstSeen.join(), isNot(contains('123456')));
      expect((await vault.systems()).single.address.port, second.port);

      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await first.close(force: true);
      await second.close(force: true);
    });
  });
}
