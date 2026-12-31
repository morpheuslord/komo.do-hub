import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/util/json.dart';
import 'package:komodo_hub/core/util/redact.dart';
import 'package:komodo_hub/systems/areas/area_screens.dart';
import 'package:komodo_hub/systems/forms/api_schema.dart';
import 'package:komodo_hub/ui/theme/theme.dart';

/// Which settings and answers of a system hold a secret, and that none of
/// them is on the screen before it is asked for.
void main() {
  test('settings that are secrets, and those that only sound like one', () {
    const secret = [
      ...['password', 'cipassword', 'secret', 'secret-key', 'client-key', 'confirmation-password', 'token', 'key'],
      ...['keyring', 'encryption-key', 'eab-hmac-key', 'bindpw', 'JoinToken', 'UnlockKey', 'AzureAuthenticationKey'],
      ...['ClientSecret', 'ticket', 'vncticket', 'keys', 'env', 'RepositoryPassword'],
    ];
    const plain = [
      ...['keyboard', 'keyctl', 'sshkeys', 'ssh-public-keys', 'master-pubkey', 'tokenid', 'token-id', 'privsep'],
      ...['DetachKeys', 'secretNames', 'access-key', 'config-key', 'environment-id', 'generate-password', 'name'],
      ...['rotateManagerToken', 'ConfigFilePath', 'token-policy', 'comment', 'monkey-count'],
    ];
    expect([
      for (final n in secret)
        if (!isSecretSetting(n)) n,
    ], isEmpty);
    expect([
      for (final n in plain)
        if (isSecretSetting(n)) n,
    ], isEmpty);
  });

  test('a form hides them though the server doesn’t mark them', () {
    final m = ApiSchema.parse(
      'x = [{"path":"/storage","info":{"POST":{"parameters":{"properties":{'
      '"keyring":{"type":"string"},"encryption-key":{"type":"string"},"token":{"type":"string"},'
      '"key":{"type":"string","enum":["a","b"]},"keyboard":{"type":"string"},"keep":{"type":"integer"}}}}}}];',
    ).method('POST', '/storage')!;
    expect(
      {for (final f in m.fields) f.name: f.secret},
      {'keyring': true, 'encryption-key': true, 'token': true, 'key': false, 'keyboard': false, 'keep': false},
    );
  });

  test('an answer hides secrets in lists, commands and addresses', () {
    final shown = jsonEncode(
      redactInspect({
        'Cmd': ['serve', '--password', 'hush1', '--api-key=hush2', '--port', '80'],
        'Args': ['sh', '-c', 'DB_PASSWORD="hush3 hush3" run --token hush4 && ok'],
        'SecretKeys': ['hush5'],
        'origin': 'https://me:hush6@git.home.arpa/app.git',
        'options': [
          {'name': 'smtp-password', 'value': 'hush7'},
          {'key': 'colour', 'value': 'blue'},
        ],
        'Image': 'registry.home.arpa:5000/web:2',
      }),
    );
    expect(shown, isNot(contains('hush')));
    for (final kept in ['serve', '--port', '80', 'run', 'ok', 'git.home.arpa/app.git', 'blue', 'colour', 'web:2']) {
      expect(shown, contains(kept));
    }
  });

  testWidgets('the page of a thing shows a secret only after a press', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.light),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: ValuesPanel(
              J({
                'server': 'pbs.home.arpa',
                'encryption-key': 'hush1',
                'remote': {'token': 'hush2', 'port': 8007},
              }),
            ),
          ),
        ),
      ),
    );
    expect(find.textContaining('hush'), findsNothing);
    expect(find.textContaining('8007'), findsOneWidget);
    await tester.tap(find.byTooltip(RegExp('^Show ')));
    await tester.pump();
    expect(find.text('hush1'), findsOneWidget);
    expect(find.textContaining('hush2'), findsNothing);
  });
}
