import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/api/transport.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/core/util/json.dart';
import 'package:komodo_hub/systems/core/loopback.dart';
import 'package:komodo_hub/systems/core/system_profile.dart';
import 'package:komodo_hub/systems/core/system_type.dart';
import 'package:komodo_hub/systems/registry.dart';

/// Connections to other systems against real servers on this machine: what
/// is sent where, and what a bad answer can do.
void main() {
  late HttpServer server;
  late FutureOr<void> Function(HttpRequest req, String body) handler;
  final seen = <(String line, HttpHeaders headers, String body)>[];

  void listen() {
    server.listen((req) async {
      try {
        final body = await utf8.decoder.bind(req).join();
        seen.add(('${req.method} ${req.uri}', req.headers, body));
        await handler(req, body);
        await req.response.close();
      } on Object {
        // The app hung up.
      }
    }, onError: (_) {});
  }

  setUp(() async {
    seen.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    listen();
  });
  tearDown(() => server.close(force: true));

  SystemProfile profile(String type, {bool http = true, String? pin}) => SystemProfile(
    id: 's',
    type: type,
    name: 'lab',
    address: Uri.parse('${pin == null ? 'http' : 'https'}://127.0.0.1:${server.port}'),
    method: SystemAuthMethod.password,
    allowInsecureHttp: http,
    pinnedCertSha256: pin,
  );
  SystemSession session(String ticket) =>
      SystemSession(ticket: ticket, csrf: 'csrf', issuedAt: DateTime.now(), lifetime: const Duration(hours: 2));
  void json(HttpRequest req, Object? body, [int status = 200]) {
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
  }

  for (final type in systemTypes) {
    group(type.name, () {
      test('an unencrypted address is refused before anything is sent', () async {
        handler = (req, _) => json(req, const <String, Object?>{});
        final c = type.client(profile(type.id, http: false), SystemCredentials(username: 'u', session: session('T')));
        await expectLater(c.get('/version'), throwsA(isA<SystemException>()));
        await expectLater(() => c.webSocket('/x'), throwsA(isA<SystemException>()));
        expect(seen, isEmpty);
      });

      test('a redirect is not followed', () async {
        handler = (req, _) => req.response
          ..statusCode = 302
          ..headers.set('Location', 'http://127.0.0.1:${server.port}/elsewhere');
        final c = type.client(profile(type.id), SystemCredentials(username: 'u', session: session('T')));
        await expectLater(c.get('/version'), throwsA(isA<SystemException>()));
        expect(seen, hasLength(1));
      });

      test('an answer without an end is dropped', () async {
        var sent = 0;
        handler = (req, _) async {
          final chunk = List.filled(256 * 1024, 0x20);
          while (sent < 512 * 1024 * 1024) {
            req.response.add(chunk);
            await req.response.flush();
            sent += chunk.length;
          }
        };
        final c = type.client(profile(type.id), SystemCredentials(username: 'u', session: session('T')));
        await expectLater(c.get('/version'), throwsA(isA<SystemException>()));
        expect(sent, lessThan(128 * 1024 * 1024));
      });

      test('an answer that is no JSON is an error of the app’s own kind', () async {
        for (final text in ['<html>login</html>', '{"data":', 'null', '[1]', '"x"', '']) {
          handler = (req, _) => req.response.write(text);
          final c = type.client(profile(type.id), SystemCredentials(username: 'u', session: session('T')));
          try {
            await type.health(c);
          } on SystemException {
            // Any other kind fails the test.
          }
        }
      });

      test('secrets stay out of words', () {
        final c = SystemCredentials(
          username: 'u',
          password: 'pass-word',
          session: session('tick-et'),
          tokenId: 'id',
          tokenSecret: 'to-ken',
        );
        for (final hidden in ['pass-word', 'tick-et', 'to-ken', 'csrf']) {
          expect('$c ${c.session}', isNot(contains(hidden)));
          expect(jsonEncode(profile(type.id).toJson()), isNot(contains(hidden)));
        }
      });
    });
  }

  group('certificates', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('systems'));
    tearDown(() => dir.delete(recursive: true));

    Future<void> serve(String name) async {
      final r = await Process.run('openssl', [
        'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-nodes', '-days', '2', //
        '-keyout', '$name.key', '-out', '$name.pem', '-subj', '/CN=$name', '-addext', 'subjectAltName=IP:127.0.0.1',
      ], workingDirectory: dir.path);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      await server.close(force: true);
      server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext()
          ..useCertificateChain('${dir.path}/$name.pem')
          ..usePrivateKey('${dir.path}/$name.key'),
      );
      listen();
    }

    test('one nobody vouches for is asked about, a pinned one works, a changed one is refused', () async {
      handler = (req, _) => json(req, {
        'data': {'version': '9.1'},
        'Version': '2.45',
      });
      await serve('a');
      final pin = (await probeCertificate('127.0.0.1', server.port)).sha256;
      for (final type in systemTypes) {
        final c = SystemCredentials(username: 'u', session: session('T'));
        final open = SystemProfile(
          id: 's',
          type: type.id,
          name: 'lab',
          address: Uri.parse('https://127.0.0.1:${server.port}'),
          method: SystemAuthMethod.password,
        );
        seen.clear();
        await expectLater(type.client(open, c).get('/version'), throwsA(isA<UntrustedCertificateException>()));
        expect(seen, isEmpty);
        await type.client(profile(type.id, pin: pin), c).get('/version');
        expect(seen, hasLength(1));
      }
      await serve('b');
      seen.clear();
      for (final type in systemTypes) {
        final c = type.client(profile(type.id, pin: pin), SystemCredentials(username: 'u', session: session('T')));
        await expectLater(c.get('/version'), throwsA(isA<PinMismatchException>()));
        await expectLater(c.webSocket('/x'), throwsA(isA<PinMismatchException>()));
      }
      expect(seen, isEmpty);
    });
  });

  group('signing in', () {
    test('Proxmox VE: a password, then the code of the app, and a token signs without a ticket', () async {
      final type = systemType('pve')!;
      final challenge =
          'PVE:!tfa!${Uri.encodeComponent(jsonEncode({
            'totp': true,
            'recovery': [1, 2],
          }))}:65A1:SIG';
      handler = (req, body) {
        final form = req.headers.contentType?.mimeType == 'application/json'
            ? (jsonDecode(body) as Map).cast<String, Object?>()
            : Uri.splitQueryString(body);
        if (form['password'] == 'secret') {
          return json(req, {
            'data': {'username': 'root@pam', 'ticket': challenge, 'NeedTFA': 1},
          });
        }
        if (form['tfa-challenge'] == challenge && form['password'] == 'totp:123456') {
          return json(req, {
            'data': {'username': 'root@pam', 'ticket': 'PVE:root@pam:1::X', 'CSRFPreventionToken': 'c'},
          });
        }
        return json(req, {'data': null, 'message': 'authentication failure'}, 401);
      };
      final client = type.client(profile('pve'), const SystemCredentials());
      final step = await type.signIn(client, username: 'root@pam', password: 'secret');
      final code = step as SignInNeedsCode;
      expect(code.factors, contains(SecondFactor.totp));
      final done = await code.answer(SecondFactor.totp, '123 456');
      expect(done.session!.ticket, 'PVE:root@pam:1::X');
      await expectLater(type.signIn(client, username: 'root@pam', password: 'wrong'), throwsA(isA<AuthException>()));

      seen.clear();
      handler = (req, _) => json(req, {'data': const <String, Object?>{}});
      await type.client(profile('pve'), done).get('/nodes');
      expect(seen.last.$2.value('cookie'), contains('PVEAuthCookie='));
      final token = type.token(id: 'root@pam!phone', secret: '11111111-2222-3333-4444-555555555555');
      await type.client(profile('pve'), token).get('/nodes');
      expect(seen.last.$2.value('authorization'), startsWith('PVEAPIToken=root@pam!phone='));
      expect(seen.last.$2.value('cookie'), isNull);
    });

    test('Portainer: a password gives a session, a token goes in its own header', () async {
      final type = systemType('portainer')!;
      String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
      final jwt = '${part({'alg': 'HS256'})}.${part({'id': 1, 'username': 'ann', 'iat': 1000, 'exp': 1000 + 3600})}.x';
      handler = (req, body) => req.uri.path == '/api/auth'
          ? (jsonDecode(body) as Map)['password'] == 'right'
                ? json(req, {'jwt': jwt})
                : json(req, {'message': 'Invalid credentials', 'details': 'Unauthorized'}, 422)
          : json(req, {'Id': 1, 'Username': 'ann'});
      final client = type.client(profile('portainer'), const SystemCredentials());
      final done = await type.signIn(client, username: 'ann', password: 'right') as SignInDone;
      expect(done.credentials.session!.lifetime, const Duration(hours: 1));
      await expectLater(type.signIn(client, username: 'ann', password: 'no'), throwsA(isA<AuthException>()));
      await type.client(profile('portainer'), done.credentials).get('/users/me');
      expect(seen.last.$2.value('authorization'), 'Bearer $jwt');
      await type.client(profile('portainer'), type.token(id: '', secret: 'ptr_abc')).get('/users/me');
      expect(seen.last.$2.value('x-api-key'), 'ptr_abc');
      expect(seen.last.$2.value('authorization'), isNull);
    });

    test('an outside login names this phone as the way back, and needs an encrypted page', () async {
      final type = systemType('pve')!;
      final state = 's' * 32;
      var page = Uri.https('id.example.com', '/authorize', {
        'state': state,
        'redirect_uri': '${LoopbackAnswer.address}',
      });
      handler = (req, body) => json(req, {'data': '$page'});
      final client = type.client(profile('pve'), const SystemCredentials());
      const realm = SignInRealm(id: 'sso', label: 'SSO', outside: true);
      final login = await type.browserLogin(client, realm, returnsTo: LoopbackAnswer.address);
      expect(login.state, state);
      expect(seen.last.$3, contains('127.0.0.1'));
      for (final bad in [
        page.replace(scheme: 'http'),
        page.replace(queryParameters: {'state': state, 'redirect_uri': 'https://evil.example'}),
        page.replace(queryParameters: {'redirect_uri': '${LoopbackAnswer.address}'}),
      ]) {
        page = bad;
        await expectLater(
          type.browserLogin(client, realm, returnsTo: LoopbackAnswer.address),
          throwsA(isA<SystemException>()),
          reason: '$bad',
        );
      }
    });
  });

  group('the way back from the browser', () {
    Future<int> get(String path, {String? host}) async {
      final c = HttpClient();
      try {
        final req = await c.get('127.0.0.1', LoopbackAnswer.port, path);
        if (host != null) req.headers.set('host', host);
        final res = await req.close();
        await res.drain<void>();
        return res.statusCode;
      } finally {
        c.close(force: true);
      }
    }

    test('only the login that was started here is taken, and only once', () async {
      final back = await LoopbackAnswer.listen('right-state');
      try {
        var got = false;
        unawaited(back.answer.then((_) => got = true));
        expect(await get('/'), 404);
        expect(await get('/?code=x&state=other'), 404);
        expect(await get('/?state=right-state'), 404);
        expect(await get('/%zz?code=x&state=right-state'), 404);
        expect(await get('/?code=x&state=right-state', host: 'evil.example'), 404);
        expect(got, isFalse);
        expect(await get('/?code=x%2By&state=right-state'), 200);
        expect((await back.answer).queryParameters['code'], 'x+y');
        expect(await get('/?code=z&state=right-state'), 404);
      } finally {
        await back.close();
      }
    });
  });

  group('saved', () {
    test('a server of an unknown kind and one from an older version are kept', () async {
      final store = MemoryKeyValueStore();
      await store.write(
        'systems.v1',
        jsonEncode([
          {'id': 'a', 'type': 'pve', 'address': 'https://pve:8006'},
          {'id': 'b', 'type': 'podman', 'name': 'later', 'address': 'https://x', 'method': 'hologram'},
          'broken',
        ]),
      );
      final vault = Vault(store);
      await vault.upsertSystem((await vault.systems()).first.copyWith(name: 'renamed'));
      final now = await vault.systems();
      expect([for (final s in now) (s.id, s.type, s.name)], [('a', 'pve', 'renamed'), ('b', 'podman', 'later')]);
    });

    test('the secrets of a server are in no other key', () async {
      final store = MemoryKeyValueStore();
      final vault = Vault(store);
      final p = profile('pbs');
      await vault.upsertSystem(p);
      await vault.saveSystemCredentials(p.id, const SystemCredentials(username: 'u', password: 'hush-hush'));
      expect(await store.read('systems.v1'), isNot(contains('hush-hush')));
      expect((await vault.systemCredentials(p.id))!.password, 'hush-hush');
      await vault.removeSystem(p.id);
      expect(await vault.systemCredentials(p.id), isNull);
    });
  });

  test('tolerant reading', () {
    const j = J({
      'n': '5',
      's': 5,
      'l': 'x',
      'o': <int>[1],
    });
    expect([j.integer('n'), j.str('s'), j.objs('l'), j.obj('o').raw], [5, '5', isEmpty, isEmpty]);
  });
}
