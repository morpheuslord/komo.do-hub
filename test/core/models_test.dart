import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/credentials.dart';
import 'package:komodo_hub/core/models/profile.dart';
import 'package:komodo_hub/core/models/resources.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/core/util/format.dart';
import 'package:komodo_hub/core/util/json.dart';
import 'package:komodo_hub/ui/widgets/status.dart';

void main() {
  group('normaliseAddress', () {
    test('adds https and trims slashes', () {
      expect(normaliseAddress('komodo.example.com/').toString(), 'https://komodo.example.com');
      expect(normaliseAddress(' http://10.0.0.5:9120 ').toString(), 'http://10.0.0.5:9120');
      expect(normaliseAddress('https://x.io/komodo/').path, '/komodo');
    });

    test('refuses credentials, other schemes and empty input', () {
      expect(() => normaliseAddress(''), throwsFormatException);
      expect(() => normaliseAddress('ftp://x'), throwsFormatException);
      expect(() => normaliseAddress('https://u:p@x.io'), throwsFormatException);
    });
  });

  test('J never throws on odd values', () {
    final j = J.of({
      'a': '3',
      'b': 2.5,
      'c': null,
      'd': [
        1,
        {'x': 1},
      ],
      'id': {r'$oid': 'abc'},
    });
    expect(j.integer('a'), 3);
    expect(j.number('b'), 2.5);
    expect(j.str('c', 'none'), 'none');
    expect(j.objs('d'), hasLength(1));
    expect(j.obj('missing').str('x'), '');
    expect(j.oid('id'), 'abc');
    expect(J.of('not a map').raw, isEmpty);
  });

  test('ResourceItem names tags and skips empty run times', () {
    final r = ResourceItem(
      ResourceKind.build,
      J.of({
        'id': '1',
        'name': 'api',
        'tags': ['t1', 't2'],
        'info': {'state': 'Ok', 'last_run_at': 0, 'last_built_at': 1700000000000},
      }),
      tagNames: {'t1': 'prod'},
    );
    expect(r.tags, ['prod', 't2']);
    expect(r.lastRunAt, 1700000000000);
  });

  test('server stats sum disks when no total is given', () {
    final s = SystemStatsView(
      J.of({
        'mem_used_gb': 4,
        'mem_total_gb': 8,
        'disks': [
          {'used_gb': 10, 'total_gb': 100},
          {'used_gb': 30, 'total_gb': 100},
        ],
      }),
    );
    expect(s.memPercent, 50);
    expect(s.diskPercent, 20);
  });

  test('container ports are deduplicated and readable', () {
    final c = ContainerItem(
      J.of({
        'name': 'web',
        'ports': [
          {'IP': '0.0.0.0', 'PrivatePort': 80, 'PublicPort': 8080, 'Type': 'tcp'},
          {'IP': '::', 'PrivatePort': 80, 'PublicPort': 8080, 'Type': 'tcp'},
          {'PrivatePort': 443, 'Type': 'tcp'},
        ],
      }),
    );
    expect(c.ports.map((p) => p.label), ['8080 → 80/tcp', '443/tcp']);
  });

  test('tones follow meaning', () {
    expect(toneOf('running'), Tone.success);
    expect(toneOf('Ok'), Tone.success);
    expect(toneOf('NotOk'), Tone.danger);
    expect(toneOf('deploying'), Tone.busy);
    expect(toneOf('unhealthy'), Tone.danger);
    // Off isn't wrong by itself. test/state/conditions_test.dart has the rest.
    expect(toneOf('down'), Tone.idle);
    expect(toneOf('not_deployed'), Tone.idle);
    expect(toneOf('exited'), Tone.idle);
  });

  test('format helpers', () {
    expect(Fmt.bytes(1536), '1.5 KB');
    expect(Fmt.state('NotOk'), 'Unreachable');
    expect(Fmt.state('not_deployed'), 'Not deployed');
    expect(humanizeOperation('DeployStack'), 'Deploy stack');
    final now = DateTime(2026, 1, 1, 12);
    expect(Fmt.ago(now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch, now: now), '5 min ago');
  });

  test('jwt expiry is read from the token', () {
    String part(Map<String, dynamic> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
    final past = JwtCredentials(jwt: '${part({'alg': 'HS256'})}.${part({'exp': 1000})}.sig', username: 'u');
    expect(past.isExpired, isTrue);
    final none = const JwtCredentials(jwt: 'opaque', username: 'u');
    expect(none.isExpired, isFalse);
  });

  group('Vault', () {
    test('keeps profiles and credentials apart, and removes both', () async {
      final store = MemoryKeyValueStore();
      final vault = Vault(store);
      final p = ServerProfile(id: 'a', name: 'home', address: Uri.parse('https://k.io'), method: AuthMethod.apiKey);
      await vault.upsertProfile(p);
      await vault.saveCredentials('a', const ApiKeyCredentials(key: 'k', secret: 's'));
      await vault.setActiveProfile('a');
      expect((await vault.profiles()).single.name, 'home');
      expect(store.data['profiles.v1']!.contains('"s"'), isFalse, reason: 'secrets are not in the profile list');
      final c = await vault.credentials('a');
      expect(c, isA<ApiKeyCredentials>());
      await vault.removeProfile('a');
      expect(await vault.profiles(), isEmpty);
      expect(await vault.credentials('a'), isNull);
      expect(await vault.activeProfileId(), isNull);
    });
  });
}
