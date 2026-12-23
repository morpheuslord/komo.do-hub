import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/api/credentials.dart';
import 'package:komodo_hub/core/api/sockets.dart';
import 'package:komodo_hub/core/models/profile.dart';

/// A tiny stand-in for Komodo Core's websocket endpoint that reads the raw
/// request line, so the test sees exactly what went on the wire.
class _FakeCore {
  _FakeCore._(this._server);

  final ServerSocket _server;
  final requestLines = <String>[];

  /// Status line to answer with instead of upgrading, e.g. `400 Bad Request`.
  String? refuseWith;
  String refuseBody = '';

  static Future<_FakeCore> start() async {
    final core = _FakeCore._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0));
    core._server.listen(core._handle);
    return core;
  }

  int get port => _server.port;

  Future<void> close() => _server.close();

  void _handle(Socket socket) {
    final buffer = BytesBuilder();
    late StreamSubscription<Uint8List> sub;
    sub = socket.listen((chunk) async {
      buffer.add(chunk);
      final text = latin1.decode(buffer.toBytes());
      final end = text.indexOf('\r\n\r\n');
      if (end < 0) return;
      await sub.cancel();
      final lines = text.substring(0, end).split('\r\n');
      requestLines.add(lines.first);
      if (refuseWith != null) {
        socket.add(ascii.encode('HTTP/1.1 $refuseWith\r\nContent-Length: ${refuseBody.length}\r\n\r\n$refuseBody'));
        await socket.close();
        return;
      }
      await socket.close();
    });
  }
}

void main() {
  late _FakeCore core;

  setUp(() async => core = await _FakeCore.start());
  tearDown(() => core.close());

  ServerProfile profile() => ServerProfile(
    id: 'p',
    name: 'Local',
    address: Uri.parse('http://127.0.0.1:${core.port}'),
    method: AuthMethod.apiKey,
    allowInsecureHttp: true,
  );

  test('the terminal query keeps literal brackets, as Komodo needs', () async {
    // This fake only records the request line and hangs up.
    unawaited(
      TerminalSocket.open(
        profile: profile(),
        credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
        target: const ServerTerminal('srv 1'),
        command: 'bash -l',
      ).then((s) => s.close(), onError: (_) {}),
    );
    for (var i = 0; i < 50 && core.requestLines.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(
      core.requestLines.single,
      'GET /ws/terminal?target[type]=Server&target[params][server]=srv%201&init[command]=bash%20-l HTTP/1.1',
    );
  });

  test('a terminal logs in, then sends input and reads output', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final got = <Object>[];
    server.listen((req) async {
      // Closed when the client hangs up.
      // ignore: close_sinks
      final ws = await WebSocketTransformer.upgrade(req);
      ws.listen((msg) {
        got.add(msg as Object);
        if (got.length == 1) {
          ws.add('LOGGED_IN');
        } else {
          ws.add(Uint8List.fromList(utf8.encode('hello')));
        }
      });
    });
    final socket = await TerminalSocket.open(
      profile: ServerProfile(
        id: 'p',
        name: 'Local',
        address: Uri.parse('http://127.0.0.1:${server.port}'),
        method: AuthMethod.apiKey,
        allowInsecureHttp: true,
      ),
      credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
      target: const ServerTerminal('srv'),
    );
    final out = socket.output.first;
    socket.input('ls');
    expect(utf8.decode(await out), 'hello');
    expect(jsonDecode(got.first as String), {
      'type': 'ApiKeys',
      'params': {'key': 'k', 'secret': 's'},
    });
    expect(got[1], [...utf8.encode('ls'), 0x01]);
    await socket.close();
  });

  test('a refused upgrade reports Core status and message', () async {
    core
      ..refuseWith = '400 Bad Request'
      ..refuseBody = 'Failed to parse request query: missing field target';
    await expectLater(
      TerminalSocket.open(
        profile: profile(),
        credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
        target: const ServerTerminal('srv'),
      ),
      throwsA(
        isA<ServerException>()
            .having((e) => e.status, 'status', 400)
            .having((e) => e.message, 'message', contains('missing field target')),
      ),
    );
  });

  test('a 401 on upgrade is an auth error', () async {
    core.refuseWith = '401 Unauthorized';
    await expectLater(
      TerminalSocket.open(
        profile: profile(),
        credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
        target: const ServerTerminal('srv'),
      ),
      throwsA(isA<AuthException>()),
    );
  });

  test('plain http is refused unless allowed for the server', () async {
    final p = ServerProfile(
      id: 'p',
      name: 'Local',
      address: Uri.parse('http://127.0.0.1:${core.port}'),
      method: AuthMethod.apiKey,
    );
    await expectLater(
      TerminalSocket.open(
        profile: p,
        credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
        target: const ServerTerminal('srv'),
      ),
      throwsA(isA<ClientException>()),
    );
    expect(core.requestLines, isEmpty);
  });
}
