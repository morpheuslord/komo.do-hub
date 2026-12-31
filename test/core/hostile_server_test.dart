import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/api/auth_api.dart';
import 'package:komodo_hub/core/api/credentials.dart';
import 'package:komodo_hub/core/api/komodo_client.dart';
import 'package:komodo_hub/core/api/transport.dart';
import 'package:komodo_hub/core/models/profile.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/core/util/redact.dart';
import 'package:komodo_hub/features/terminal/bounded_terminal.dart';

/// What a server, or a program running on one, could send to harm the app.
void main() {
  group('answers', () {
    late HttpServer server;
    late Future<void> Function(HttpRequest req) handler;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        try {
          await handler(req);
        } on Object {
          // The app hung up.
        }
      });
    });
    tearDown(() => server.close(force: true));

    ServerProfile profile() => ServerProfile(
      id: 'p',
      name: 'test',
      address: Uri.parse('http://127.0.0.1:${server.port}'),
      method: AuthMethod.password,
      allowInsecureHttp: true,
    );

    test('a login answer without an end is dropped', () async {
      var sent = 0;
      handler = (req) async {
        final chunk = List.filled(64 * 1024, 0x20);
        while (sent < 64 * 1024 * 1024) {
          req.response.add(chunk);
          await req.response.flush();
          sent += chunk.length;
        }
        await req.response.close();
      };
      await expectLater(LocalLogin(profile()).login('u', 'p'), throwsA(isA<ProtocolException>()));
      expect(sent, lessThan(32 * 1024 * 1024));
    });

    test('a secret that can’t be sent is not repeated in the error', () async {
      handler = (req) => req.response.close();
      final client = KomodoClient(
        profile: profile(),
        credentials: const ApiKeyCredentials(key: 'k', secret: 'hunter2\nmore'),
      );
      try {
        await client.version();
        fail('sent');
      } on KomodoException catch (e) {
        expect('${e.title} ${e.message} $e', isNot(contains('hunter2')));
      }
    });

    test('a large answer reads the same as a small one', () async {
      final big = [for (var i = 0; i < 40000; i++) 'line $i'];
      handler = (req) async {
        req.response.write(jsonEncode(big));
        await req.response.close();
      };
      final client = KomodoClient(
        profile: profile(),
        credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
      );
      expect(await client.read('Big'), big);
      handler = (req) async {
        req.response.statusCode = 500;
        req.response.write(jsonEncode({'error': 'x' * 300000}));
        await req.response.close();
      };
      await expectLater(client.read('Big'), throwsA(isA<ServerException>()));
    });
  });

  group('boundedLines', () {
    Future<List<String>> lines(List<String> chunks, {int max = 8}) =>
        boundedLines(Stream.fromIterable(chunks), max: max).toList();

    test('splits like LineSplitter', () async {
      expect(await lines(['a\nb', 'c\r\n', '\nd']), ['a', 'bc', '', 'd']);
      expect(await lines(['a\r', '\nb']), ['a', 'b']);
      expect(await lines(['x\n']), ['x']);
    });

    test('passes a long line on in pieces', () async {
      expect(await lines(['0123456789abcdef', 'gh\nz']), ['01234567', '89abcdef', 'gh', 'z']);
    });
  });

  group('terminal output', () {
    BoundedTerminal terminal() => BoundedTerminal(maxLines: 100)..resize(80, 24);

    void quick(void Function() run) {
      final watch = Stopwatch()..start();
      run();
      expect(watch.elapsedMilliseconds, lessThan(2000));
    }

    test('can’t ask for endless work', () {
      final t = terminal();
      for (final end in ['b', 'L', 'M', 'P', 'S', 'T', 'X', '@', 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'd']) {
        for (final n in ['99999999999', '9223372036854775807', '99999999999999999999999999']) {
          quick(() => t.write('x\x1b[$n$end'));
        }
      }
      t.write('\x1b[2J\x1b[Hstill here');
      expect(t.buffer.getText(), contains('still here'));
    });

    test('can’t resize the screen', () {
      final t = terminal();
      quick(() => t.write('\x1b[8;1000000;1000000t'));
      expect((t.viewWidth, t.viewHeight), (80, 24));
    });

    test('can’t hold everything back with a string that never ends', () {
      final t = terminal();
      quick(() {
        t.write('\x1b]0;');
        for (var i = 0; i < 2000; i++) {
          t.write('a' * 1000);
        }
      });
      t.write('\r\nshown');
      expect(t.buffer.getText(), contains('shown'));
    });

    test('ordinary control strings still work', () {
      final titles = <String>[];
      final t = terminal()..onTitleChange = titles.add;
      t.write('\x1b]0;one\x07a\x1b]2;t');
      t.write('wo\x1b\\b');
      expect(titles, ['one', 'two']);
      expect(t.buffer.getText(), startsWith('ab'));
    });
  });

  test('inspect output hides what usually is secret', () {
    final shown = redactInspect({
      'Name': '/db',
      'Config': {
        'Env': ['DB_PASSWORD=hunter2', 'PATH=/usr/bin', 'ODD'],
        'Labels': {'app.token': 'abc', 'tier': 'db'},
        'Tty': true,
      },
    });
    final text = jsonEncode(shown);
    expect(text, isNot(contains('hunter2')));
    expect(text, isNot(contains('abc')));
    expect(text, contains('DB_PASSWORD=hidden'));
    expect(text, contains('"tier":"db"'));
  });

  test('one saved server that can’t be read leaves the others', () async {
    final store = MemoryKeyValueStore();
    final good = ServerProfile(
      id: 'a',
      name: 'A',
      address: Uri.parse('https://a.example.com'),
      method: AuthMethod.apiKey,
    );
    await store.write(
      'profiles.v1',
      jsonEncode([
        good.toJson(),
        {'id': 7},
        'x',
      ]),
    );
    expect((await Vault(store).profiles()).map((p) => p.name), ['A']);
  });
}
