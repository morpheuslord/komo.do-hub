// Fuzz tests for the code that reads what the app doesn't control: answers
// from Komodo Core and its websockets, and text a person pastes or types.
// Each target gets random and mutated inputs and must either give a sane
// result or fail with the app's own error type, never crash.
//
// Replay a failure with FUZZ_SEED=<seed> flutter test test/fuzz, and run
// longer with FUZZ_RUNS=<n> (see .github/workflows/fuzz.yml).
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/api/credentials.dart';
import 'package:komodo_hub/core/api/komodo_client.dart';
import 'package:komodo_hub/core/api/signing.dart';
import 'package:komodo_hub/core/api/terminals.dart';
import 'package:komodo_hub/core/api/ws_connect.dart';
import 'package:komodo_hub/core/models/edits.dart';
import 'package:komodo_hub/core/models/profile.dart';
import 'package:komodo_hub/core/models/resources.dart';
import 'package:komodo_hub/core/util/json.dart';

import 'fuzz_support.dart';

/// Reads every field a screen reads from a row, as the screens do.
void readResource(ResourceItem item) {
  item
    ..id
    ..name
    ..template
    ..tags
    ..state
    ..status
    ..serverId
    ..serverName
    ..swarmName
    ..repo
    ..branch
    ..lastRunAt
    ..nextScheduledRun;
}

void readStats(SystemStatsView s) {
  for (final v in [s.cpu, s.memUsedGb, s.memTotalGb, s.diskUsedGb, s.diskTotalGb, s.memPercent, s.diskPercent]) {
    expect(v.isFinite, isTrue, reason: 'a figure a chart draws must be finite');
  }
  for (final v in [s.networkIn, s.networkOut, s.swapUsedGb, s.swapTotalGb]) {
    if (v != null) expect(v.isFinite, isTrue);
  }
  expect(s.memPercent, inInclusiveRange(0, 100));
  expect(s.diskPercent, inInclusiveRange(0, 100));
  s
    ..loadAverage
    ..refreshTs
    ..pollingRate
    ..disks;
}

void readContainer(ContainerItem c) {
  c
    ..name
    ..id
    ..image
    ..status
    ..health
    ..serverId
    ..serverName
    ..composeProject
    ..networks
    ..volumes
    ..labels
    ..created
    ..stats;
  expect(c.state, isNotEmpty);
  for (final p in c.ports) {
    p
      ..key
      ..label;
  }
}

void readUpdate(UpdateItem u) {
  u
    ..id
    ..operation
    ..startTs
    ..endTs
    ..success
    ..status
    ..operator
    ..targetType
    ..targetId
    ..inProgress
    ..otherData
    ..logs
    ..version;
  humanizeOperation(u.operation);
}

void readAlert(AlertItem a) {
  a
    ..id
    ..ts
    ..resolved
    ..level
    ..targetType
    ..targetId
    ..type
    ..data;
}

String acceptFor(String key) =>
    base64.encode(sha1.convert(ascii.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11')).bytes);

void main() {
  final f = Fuzz.fromEnvironment();

  test('Komodo resource rows read without crashing', () {
    fuzzRuns(f, (_) {
      final raw = f.chance(0.1) ? f.json() : f.map();
      for (final kind in ResourceKind.values) {
        readResource(ResourceItem.parse(kind, raw));
      }
      final j = J.of(raw);
      readStats(SystemStatsView(j));
      readContainer(ContainerItem(j));
      final s = StackServiceItem(j);
      expect(s.state, isNotEmpty);
      s
        ..service
        ..image;
      readUpdate(UpdateItem(j));
      readAlert(AlertItem(j));
      for (final r in jList(f.json())) {
        readResource(ResourceItem(ResourceKind.stack, r));
      }
    });
  });

  test('every J getter gives a value of its type, and numbers stay finite', () {
    fuzzRuns(f, (_) {
      final j = J.of(f.map());
      for (final k in Fuzz.fields) {
        j
          ..has(k)
          ..str(k)
          ..strOrNull(k)
          ..integer(k)
          ..intOrNull(k)
          ..boolean(k)
          ..obj(k)
          ..objs(k)
          ..strs(k)
          ..strMap(k)
          ..oid(k);
        expect(j.number(k).isFinite, isTrue);
        final n = j.numberOrNull(k);
        if (n != null) expect(n.isFinite, isTrue);
      }
    });
  });

  test('terminal list entries read without crashing', () {
    fuzzRuns(f, (_) {
      final t = RemoteTerminal.fromJson(f.map());
      t
        ..name
        ..command
        ..createdAt;
    });
  });

  test('Core answers decode to JSON or to a KomodoException', () {
    final good = {
      'error': 'No such stack',
      'trace': ['a', 'b'],
    };
    fuzzRuns(f, (_) {
      final status = f.chance(0.7)
          ? f.pick([200, 201, 204, 301, 302, 400, 401, 403, 404, 429, 500, 502])
          : f.r.nextInt(1000);
      final text = switch (f.r.nextInt(4)) {
        0 => f.text(200),
        1 => f.mutateJson(good),
        2 => Fuzz.encode(f.json()),
        _ => '<html>${f.text()}</html>',
      };
      try {
        final out = decodeCoreAnswer(status, text);
        expect(status, inInclusiveRange(200, 299), reason: 'only a 2xx gives a value');
        if (text.isNotEmpty) expect(Fuzz.encode(out), Fuzz.encode(jsonDecode(text)));
      } on KomodoException catch (e) {
        expect(e.message, isNotEmpty);
        if (status == 401 || status == 403) expect(e, isA<AuthException>());
      }
    });
  });

  test('websocket upgrade answers are accepted only when they are valid', () {
    fuzzRuns(f, (_) {
      final key = base64.encode(f.bytes(16));
      final valid = [
        'HTTP/1.1 101 Switching Protocols',
        'Upgrade: websocket',
        'Connection: Upgrade',
        'Sec-WebSocket-Accept: ${acceptFor(key)}',
      ].join('\r\n');
      expect(checkUpgradeAnswer(valid, key, const []), isNull);

      final head = switch (f.r.nextInt(3)) {
        0 => f.text(120),
        1 => f.mutate(valid),
        _ => 'HTTP/1.1 ${f.r.nextInt(1000)} ${f.text(10)}\r\nContent-Length: ${f.number()}\r\n${f.text(40)}',
      };
      final out = checkUpgradeAnswer(head, key, f.bytes(300));
      if (out != null) {
        expect(out.message, isNotEmpty);
        expect(out.message.length, lessThan(400), reason: 'a refusal body is cut short');
      }
      // A mutated answer that is still accepted must still carry the right key.
      if (out == null) expect(head.contains(acceptFor(key)), isTrue);
    });
  });

  test('pasted private keys give a 32 byte seed or a FormatException', () {
    fuzzRuns(f, (_) {
      final seed = Uint8List.fromList(f.bytes(32).followedBy(List.filled(32, 7)).take(32).toList());
      final forms = [
        privateKeyPem(seed),
        base64Encode(seed),
        base64Encode([...seed, ...seed]),
        f.text(120),
      ];
      final input = f.chance(0.5) ? f.mutate(f.pick(forms)) : f.pick(forms);
      try {
        expect(parsePrivateKey(input), hasLength(32));
      } on FormatException {
        // The message the key screen shows.
      }
    });
  });

  test('typed addresses become a clean http(s) Uri or a FormatException', () {
    const seeds = ['https://komodo.example.com', 'komodo.local:9120/', 'http://10.0.0.2:9120/api/', 'https://[::1]'];
    fuzzRuns(f, (_) {
      final input = f.chance(0.7) ? f.mutate(f.pick(seeds)) : f.text(60);
      try {
        final uri = normaliseAddress(input);
        expect(uri.scheme, anyOf('http', 'https'));
        expect(uri.host, isNotEmpty);
        expect(uri.userInfo, isEmpty);
        expect(uri.hasQuery || uri.hasFragment, isFalse);
        expect(uri.path.endsWith('/'), isFalse);
      } on FormatException {
        // Shown under the address field.
      }
    });
  });

  test('compose, environment and list checks never crash', () {
    const compose = 'services:\n  web:\n    image: nginx\n    ports:\n      - "80:80"\n';
    const env = 'KEY=value\n# comment\n- OTHER: x\n';
    fuzzRuns(f, (_) {
      final text = f.chance(0.6) ? f.mutate(f.pick([compose, env])) : f.text(300);
      composeProblems(text);
      keyValueProblems(text);
      for (final item in splitList(text)) {
        expect(item, isNotEmpty);
        expect(item.trim(), item);
      }
    });
  });

  test('login tokens with any payload read an expiry or none', () {
    String part(Object? v) => base64Url.encode(utf8.encode(Fuzz.encode(v))).replaceAll('=', '');
    fuzzRuns(f, (_) {
      final payload = f.chance(0.5) ? {'exp': f.number()} : f.json();
      final jwt = f.chance(0.7) ? 'h.${part(payload)}.s' : f.mutate('h.${part(payload)}.s');
      JwtCredentials(jwt: jwt, username: 'u')
        ..expiresAt
        ..isExpired;
    });
  });
}
