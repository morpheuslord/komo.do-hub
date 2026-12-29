import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/profile.dart';
import 'api_exception.dart';
import 'credentials.dart';
import 'komodo_client.dart';
import 'ws_connect.dart';

/// The login message Komodo's websockets expect first, or null for a signing
/// key, which can't log a websocket in from here.
Map<String, dynamic>? wsLogin(Credentials c) => switch (c) {
  ApiKeyCredentials() => {
    'type': 'ApiKeys',
    'params': {'key': c.key, 'secret': c.secret},
  },
  JwtCredentials() => {
    'type': 'Jwt',
    'params': {'jwt': c.jwt},
  },
  SigningKeyCredentials() => null,
};

/// Opens a websocket to [path] on Core, with [rawQuery] sent as written
/// (Komodo needs literal brackets in it, see [connectWebSocket]).
Future<WebSocket> _connect(ServerProfile p, String path, [String rawQuery = '']) async {
  if (p.isHttp && !p.allowInsecureHttp) {
    throw const ClientException('Allow unencrypted HTTP for this server to connect over ws://');
  }
  final ws = await connectWebSocket(p.address, path, rawQuery: rawQuery, pinnedSha256: p.pinnedCertSha256);
  ws.pingInterval = const Duration(seconds: 25);
  return ws;
}

/// Live stream of Komodo Updates (`/ws/update`). Reconnects with backoff
/// until [close], signs in again when the session ran out, and stops for
/// good when Core refuses the login.
class UpdateSocket {
  UpdateSocket(this.client);

  final KomodoClient client;

  final _events = StreamController<Map<String, dynamic>>.broadcast();
  final _status = StreamController<SocketStatus>.broadcast();
  WebSocket? _ws;
  bool _closed = false;
  int _failures = 0;
  Timer? _retry;

  Stream<Map<String, dynamic>> get updates => _events.stream;
  Stream<SocketStatus> get status => _status.stream;

  bool get supported => wsLogin(client.credentials) != null;

  void start() {
    if (!supported || _closed) return;
    _open();
  }

  void _emit(SocketStatus s) {
    if (!_status.isClosed) _status.add(s);
  }

  Future<void> _open() async {
    _emit(SocketStatus.connecting);
    try {
      await client.withCredentials(_logIn);
      _failures = 0;
      _emit(SocketStatus.live);
    } on AuthException {
      // Core refused the credentials: retrying can't help.
      _emit(SocketStatus.refused);
      _closed = true;
    } catch (_) {
      _scheduleReconnect();
    }
  }

  /// Connects and logs in with [c]. Completes once the stream is live.
  Future<void> _logIn(Credentials c) async {
    final ws = await _connect(client.profile, '/ws/update');
    if (_closed) {
      await ws.close();
      return;
    }
    _ws = ws;
    final ready = Completer<void>();
    var live = false;
    void ended() {
      if (live) {
        _scheduleReconnect();
      } else if (!ready.isCompleted) {
        ready.completeError(const NetworkException('The connection closed before it started'));
      }
    }

    ws.add(jsonEncode(wsLogin(c)));
    ws.listen(
      (msg) {
        if (msg is! String) return;
        if (!ready.isCompleted) {
          if (msg == 'LOGGED_IN') {
            live = true;
            ready.complete();
            return;
          }
          if (msg.contains('INVALID_USER') || msg.startsWith('[401') || msg.startsWith('[403')) {
            ready.completeError(const AuthException('Komodo refused the live updates', status: 401));
            return;
          }
        }
        try {
          final data = jsonDecode(msg);
          // Sent before Core hangs up on a session that ended meanwhile.
          if (data is! Map<String, dynamic> || data['type'] == 'INVALID_USER') return;
          if (!_events.isClosed) _events.add(data);
        } on FormatException {
          // Not an update: ignore.
        }
      },
      onDone: ended,
      onError: (_) => ended(),
      cancelOnError: true,
    );
    try {
      await ready.future.timeout(const Duration(seconds: 20));
    } catch (_) {
      _ws = null;
      unawaited(ws.close());
      rethrow;
    }
  }

  void _scheduleReconnect() {
    _ws = null;
    if (_closed) return;
    _emit(SocketStatus.offline);
    _failures++;
    final seconds = [2, 4, 8, 15, 30, 60][(_failures - 1).clamp(0, 5)];
    _retry?.cancel();
    _retry = Timer(Duration(seconds: seconds), _open);
  }

  Future<void> close() async {
    _closed = true;
    _retry?.cancel();
    await _ws?.close();
    await _events.close();
    await _status.close();
  }
}

enum SocketStatus { connecting, live, offline, refused }

/// What an interactive terminal session connects to.
sealed class TerminalTarget {
  const TerminalTarget();

  Map<String, dynamic> toJson();
  String get query;
  String get label;
}

final class ServerTerminal extends TerminalTarget {
  const ServerTerminal(this.server, {this.name = ''});
  final String server;
  final String name;

  @override
  Map<String, dynamic> toJson() => {
    'type': 'Server',
    'params': {'server': server},
  };

  @override
  String get query => 'target[type]=Server&target[params][server]=${Uri.encodeComponent(server)}';

  @override
  String get label => name.isEmpty ? 'Server' : name;
}

final class ContainerTerminal extends TerminalTarget {
  const ContainerTerminal(this.server, this.container);
  final String server;
  final String container;

  @override
  Map<String, dynamic> toJson() => {
    'type': 'Container',
    'params': {'server': server, 'container': container},
  };

  @override
  String get query =>
      'target[type]=Container&target[params][server]=${Uri.encodeComponent(server)}'
      '&target[params][container]=${Uri.encodeComponent(container)}';

  @override
  String get label => container;
}

final class StackTerminal extends TerminalTarget {
  const StackTerminal(this.stack, this.service);
  final String stack;
  final String service;

  @override
  Map<String, dynamic> toJson() => {
    'type': 'Stack',
    'params': {'stack': stack, 'service': service},
  };

  @override
  String get query =>
      'target[type]=Stack&target[params][stack]=${Uri.encodeComponent(stack)}'
      '&target[params][service]=${Uri.encodeComponent(service)}';

  @override
  String get label => service;
}

final class DeploymentTerminal extends TerminalTarget {
  const DeploymentTerminal(this.deployment, {this.name = ''});
  final String deployment;
  final String name;

  @override
  Map<String, dynamic> toJson() => {
    'type': 'Deployment',
    'params': {'deployment': deployment},
  };

  @override
  String get query => 'target[type]=Deployment&target[params][deployment]=${Uri.encodeComponent(deployment)}';

  @override
  String get label => name.isEmpty ? 'Deployment' : name;
}

/// An interactive terminal over `/ws/terminal`. Bytes from the shell arrive
/// on [output]. Input ends with `0x01`, a resize message with `0xff`.
class TerminalSocket {
  TerminalSocket._(this._ws, this._output);

  final WebSocket _ws;
  final StreamController<Uint8List> _output;

  Stream<Uint8List> get output => _output.stream;

  static Future<TerminalSocket> open({
    required ServerProfile profile,
    required Credentials credentials,
    required TerminalTarget target,
    String? terminal,
    String? command,
  }) async {
    final login = wsLogin(credentials);
    if (login == null) {
      throw const ClientException('Interactive terminals need an api key or a password sign-in');
    }
    var query = target.query;
    if (terminal != null && terminal.isNotEmpty) query += '&terminal=${Uri.encodeComponent(terminal)}';
    if (command != null && command.isNotEmpty) query += '&init[command]=${Uri.encodeComponent(command)}';
    // Both are closed by TerminalSocket.close and when the server hangs up.
    // ignore: close_sinks
    final ws = await _connect(profile, '/ws/terminal', query);
    // ignore: close_sinks
    final out = StreamController<Uint8List>();
    final ready = Completer<void>();
    var first = true;
    ws.add(jsonEncode(login));
    ws.listen(
      (msg) {
        if (!ready.isCompleted) {
          if (msg == 'LOGGED_IN') {
            ready.complete();
          } else {
            ready.completeError(AuthException(msg is String ? msg : 'Terminal login refused', status: 401));
          }
          return;
        }
        // Core answers a failed setup with one "ERROR: ..." text frame, then
        // closes. Only the first frame after the login can be that.
        if (first) {
          first = false;
          if (msg is String && msg.startsWith('ERROR: ')) {
            final reason = msg.substring(7);
            out.addError(
              reason.contains('No terminal for')
                  ? TerminalMissingException(reason)
                  : ServerException(reason, status: 502),
            );
            return;
          }
        }
        if (msg is String) {
          out.add(Uint8List.fromList(utf8.encode(msg)));
        } else if (msg is List<int>) {
          out.add(msg is Uint8List ? msg : Uint8List.fromList(msg));
        }
      },
      onDone: () {
        if (!ready.isCompleted) ready.completeError(const NetworkException('The terminal closed before it started'));
        out.close();
      },
      onError: (Object e) {
        if (!ready.isCompleted) ready.completeError(e);
        out.close();
      },
    );
    try {
      await ready.future.timeout(const Duration(seconds: 15));
    } catch (e) {
      await ws.close();
      if (e is TimeoutException) throw const NetworkException('The terminal didn’t start in time', timedOut: true);
      rethrow;
    }
    return TerminalSocket._(ws, out);
  }

  void input(String data) {
    final bytes = utf8.encode(data);
    _ws.add(Uint8List.fromList([...bytes, 0x01]));
  }

  void resize(int rows, int cols) {
    final bytes = utf8.encode(jsonEncode({'rows': rows, 'cols': cols}));
    _ws.add(Uint8List.fromList([...bytes, 0xff]));
  }

  Future<void> close() => _ws.close();
}
