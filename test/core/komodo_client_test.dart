import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/api/credentials.dart';
import 'package:komodo_hub/core/api/komodo_client.dart';
import 'package:komodo_hub/core/api/signing.dart';
import 'package:komodo_hub/core/models/profile.dart';

void main() {
  late HttpServer server;
  late List<HttpRequest> seen;
  late List<String> bodies;
  late Future<void> Function(HttpRequest req) handler;

  setUp(() async {
    seen = [];
    bodies = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      seen.add(req);
      bodies.add(await utf8.decoder.bind(req).join());
      await handler(req);
    });
  });

  tearDown(() => server.close(force: true));

  ServerProfile profile({bool allowHttp = true}) => ServerProfile(
    id: 'p',
    name: 'test',
    address: Uri.parse('http://127.0.0.1:${server.port}'),
    method: AuthMethod.apiKey,
    allowInsecureHttp: allowHttp,
  );

  Future<void> reply(HttpRequest req, int status, Object body) async {
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
    await req.response.close();
  }

  test('posts params to /read/<Type> with api key headers', () async {
    handler = (req) => reply(req, 200, {'version': '2.4.0'});
    final client = KomodoClient(
      profile: profile(),
      credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
    );
    expect(await client.version(), '2.4.0');
    expect(seen.single.method, 'POST');
    expect(seen.single.uri.path, '/read/GetVersion');
    expect(seen.single.headers.value('x-api-key'), 'k');
    expect(seen.single.headers.value('x-api-secret'), 's');
    expect(jsonDecode(bodies.single), <String, dynamic>{});
    client.close();
  });

  test('sends a bearer token for a password session', () async {
    handler = (req) => reply(req, 200, []);
    final client = KomodoClient(
      profile: profile(),
      credentials: const JwtCredentials(jwt: 'a.b.c', username: 'u'),
    );
    await client.read('ListStacks', {'query': {}});
    expect(seen.single.headers.value('authorization'), 'Bearer a.b.c');
    expect(jsonDecode(bodies.single), {'query': {}});
    client.close();
  });

  test('signs requests with a signing key, never sending the key', () async {
    handler = (req) => reply(req, 200, {'ok': true});
    final seed = RequestSigner.generateSeed();
    final client = await KomodoClient.create(profile(), SigningKeyCredentials(seed: seed));
    await client.execute('DeployStack', {'stack': 'web'});
    final h = seen.single.headers;
    expect(h.value('x-api-public-key'), isNotEmpty);
    expect(h.value('x-api-host'), '127.0.0.1:${server.port}');
    expect(h.value('x-api-signature'), isNotEmpty);
    expect(h.value('x-api-secret'), isNull);
    expect(bodies.single.contains(base64Encode(seed)), isFalse);
    client.close();
  });

  test('maps 401 to AuthException with Core message', () async {
    handler = (req) => reply(req, 401, {
      'error': 'Invalid api key',
      'trace': ['a'],
    });
    final client = KomodoClient(
      profile: profile(),
      credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
    );
    await expectLater(
      client.read('ListServers'),
      throwsA(
        isA<AuthException>()
            .having((e) => e.message, 'message', 'Invalid api key')
            .having((e) => e.isPermission, 'isPermission', false),
      ),
    );
    client.close();
  });

  test('maps 500 to a transient ServerException', () async {
    handler = (req) => reply(req, 502, {'error': 'bad gateway'});
    final client = KomodoClient(
      profile: profile(),
      credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
    );
    await expectLater(
      client.read('ListServers'),
      throwsA(isA<ServerException>().having((e) => e.isTransient, 't', true)),
    );
    client.close();
  });

  test('never follows a redirect with credentials', () async {
    handler = (req) async {
      req.response.statusCode = 302;
      req.response.headers.set('location', 'http://example.invalid/steal');
      await req.response.close();
    };
    final client = KomodoClient(
      profile: profile(),
      credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
    );
    await expectLater(client.read('ListServers'), throwsA(isA<ProtocolException>()));
    expect(seen, hasLength(1));
    client.close();
  });

  test('refuses plain http unless the profile allows it', () async {
    handler = (req) => reply(req, 200, {});
    final client = KomodoClient(
      profile: profile(allowHttp: false),
      credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
    );
    await expectLater(client.read('ListServers'), throwsA(isA<ClientException>()));
    expect(seen, isEmpty);
    client.close();
  });

  test('reports a non JSON answer', () async {
    handler = (req) async {
      req.response.write('<html>proxy</html>');
      await req.response.close();
    };
    final client = KomodoClient(
      profile: profile(),
      credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
    );
    await expectLater(client.read('ListServers'), throwsA(isA<ProtocolException>()));
    client.close();
  });

  test('maps a refused connection to NetworkException', () async {
    final port = server.port;
    await server.close(force: true);
    final p = ServerProfile(
      id: 'p',
      name: 't',
      address: Uri.parse('http://127.0.0.1:$port'),
      method: AuthMethod.apiKey,
      allowInsecureHttp: true,
    );
    final client = KomodoClient(
      profile: p,
      credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
    );
    await expectLater(client.read('ListServers'), throwsA(isA<NetworkException>()));
    client.close();
  });

  test('streams terminal output and the exit code', () async {
    handler = (req) async {
      req.response.write('hello\nworld\n__KOMODO_EXIT_CODE:0\n');
      await req.response.close();
    };
    final client = KomodoClient(
      profile: profile(),
      credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
    );
    String? code;
    final lines = await client.executeTerminal({'command': 'ls'}, onExit: (c) => code = c).toList();
    expect(lines, ['hello', 'world']);
    expect(code, '0');
    expect(seen.single.uri.path, '/terminal/execute');
    client.close();
  });
}
