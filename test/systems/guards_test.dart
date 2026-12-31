import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/util/json.dart';
import 'package:komodo_hub/state/settings.dart';
import 'package:komodo_hub/systems/areas/area.dart';
import 'package:komodo_hub/systems/areas/area_screens.dart';
import 'package:komodo_hub/systems/core/system_profile.dart';
import 'package:komodo_hub/systems/forms/api_schema.dart';
import 'package:komodo_hub/systems/forms/field_spec.dart';
import 'package:komodo_hub/systems/forms/form_model.dart';
import 'package:komodo_hub/systems/proxmox/proxmox_client.dart';
import 'package:komodo_hub/systems/ui/connection_tile.dart';
import 'package:komodo_hub/systems/ui/token_sheet.dart';

import '../support/fake_system.dart';
import '../support/harness.dart';

/// Questions before something is lost, and the tokens the app makes.
void main() {
  setUpAll(loadFonts);

  /// Leaves the page and lets its timers run out.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  /// A page with one button that does [press].
  Widget page(Future<void> Function(BuildContext context, WidgetRef ref) press) => Scaffold(
    body: Consumer(
      builder: (context, ref, _) => TextButton(onPressed: () => press(context, ref), child: const Text('go')),
    ),
  );

  testWidgets('what depends on the form is asked about once it is filled in', (tester) async {
    final client = FakeProxmox(ProxmoxProduct.pbs, const {});
    final step = AreaStep(
      'Prune all of it',
      Icons.cut,
      'POST',
      '/prune',
      plan: const FormPlan(),
      preset: (_) => const {'dry-run': true},
      confirmFor: (v) => v['dry-run'] == true ? null : 'All of it is lost',
      destructive: true,
      typed: true,
      submit: 'Prune',
    );
    await pumpSystem(
      tester,
      page((context, _) => runStep(context, system: 'sys', step: step, place: const {}, item: const J({}), name: '')),
      {'sys': client},
      schemas: {
        'sys': ApiSchema(const [
          ApiMethod(
            verb: 'POST',
            path: '/prune',
            help: '',
            fields: [FieldSpec('dry-run', kind: FieldKind.boolean, label: 'Dry run')],
          ),
        ]),
      },
    );
    await tester.tap(find.text('go'));
    await settle(tester);
    await tester.tap(find.text('Prune').last);
    await settle(tester, frames: 30);
    expect(client.sent, hasLength(1));

    await tester.tap(find.text('go'));
    await settle(tester);
    await tester.tap(find.text('Dry run'));
    await settle(tester);
    await tester.tap(find.text('Prune').last);
    await settle(tester);
    expect(find.text('All of it is lost'), findsOneWidget);
    // Even a thing without a name takes a word.
    await tester.tap(find.text('Prune').last);
    await settle(tester);
    expect(client.sent, hasLength(1));
    await tester.enterText(find.byType(TextField).last, 'yes');
    await settle(tester);
    await tester.tap(find.text('Prune').last);
    await settle(tester, frames: 30);
    expect(client.sent, hasLength(2));
    await leave(tester);
  });

  testWidgets('a saved sign-in isn’t taken to another path without a question', (tester) async {
    final answers = <bool>[];
    await pumpSystem(
      tester,
      page((context, _) async {
        final from = Uri.parse('https://home.arpa/portainer');
        answers
          ..add(await confirmNewAddress(context, 'Docker', from, from))
          ..add(await confirmNewAddress(context, 'Docker', from, Uri.parse('https://home.arpa/other')));
      }),
      {'sys': FakeProxmox(ProxmoxProduct.pve, const {})},
    );
    await tester.tap(find.text('go'));
    await settle(tester);
    expect(answers, [true]);
    expect(find.textContaining('still Docker?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(answers, [true, false]);
    await leave(tester);
  });

  testWidgets('a token ends by itself unless the person says otherwise', (tester) async {
    final client = FakeProxmox(ProxmoxProduct.pve, const {});
    await pumpSystem(
      tester,
      page((context, ref) async {
        await ref
            .read(vaultProvider)
            .saveSystemCredentials('sys', const SystemCredentials(username: 'root@pam', password: 'x'));
        if (context.mounted) await offerToken(context, client.profile);
      }),
      {'sys': client},
    );
    await tester.tap(find.text('go'));
    await settle(tester);
    expect(find.text('In a year'), findsOneWidget);
    expect(find.text('Never'), findsNothing);
    expect(find.textContaining('Your password stays saved too'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a token that is replaced goes from its server, or the person hears of it', (tester) async {
    HttpOverrides.global = null;
    await tester.runAsync(() async {
      final seen = <String>[];
      var refuse = false;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        seen.add('${req.method} ${req.uri.path} ${req.headers.value('cookie')}');
        req.response.statusCode = refuse ? 403 : 200;
        req.response.write(jsonEncode({'data': null}));
        await req.response.close();
      });
      final profile = SystemProfile(
        id: 'sys',
        type: 'pve',
        name: 'Rack',
        address: Uri.parse('http://127.0.0.1:${server.port}'),
        method: SystemAuthMethod.password,
        allowInsecureHttp: true,
      );
      await pumpSystem(tester, const Scaffold(), {'sys': FakeProxmox(ProxmoxProduct.pve, const {})});
      final now = SystemCredentials(
        username: 'root@pam',
        password: 'new',
        session: SystemSession(ticket: 'T', csrf: 'C', issuedAt: DateTime.now(), lifetime: const Duration(hours: 2)),
      );
      const made = SystemCredentials(
        username: 'root@pam',
        tokenId: 'root@pam!rack-hub-1a2b',
        tokenSecret: 's',
        tokenMadeHere: true,
      );
      await retireAppToken(profile, made, now);
      expect(seen.single, startsWith('DELETE /api2/json/access/users/root%40pam/token/rack-hub-1a2b'));
      expect(seen.single, contains('PVEAuthCookie=T'));
      // One the person brought themselves is theirs.
      await retireAppToken(profile, made.copyWith(tokenMadeHere: false), now);
      expect(seen, hasLength(1));
      refuse = true;
      await retireAppToken(profile, made, now);
      await server.close(force: true);
    });
    await settle(tester);
    expect(find.textContaining('still works on Rack'), findsOneWidget);
    await leave(tester);
  });
}
