import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A Komodo Core on localhost that checks credentials like the real one: it
/// answers 401 to anything it doesn't accept right now.
class FakeCore {
  FakeCore._(this._server, this.port) {
    _listen();
  }

  static Future<FakeCore> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return FakeCore._(server, server.port);
  }

  HttpServer _server;
  final int port;

  /// The username and password a login accepts.
  (String, String) account = ('cj', 'correct horse');

  /// Tokens accepted right now. A login adds one.
  final tokens = <String>{};
  final apiKeys = <String, String>{'K-1': 'S-1'};

  /// Whether a signed request is accepted.
  bool acceptSignatures = true;

  /// Refuses this many requests before going back to normal.
  int refuseNext = 0;
  String refusal = 'Invalid user credentials';

  /// When the tokens it hands out expire.
  DateTime tokenExpiry = DateTime.now().add(const Duration(days: 1));

  /// Answers a right password with this instead of a token.
  String? secondFactor;

  /// Answers logins with this status when set.
  int? loginStatus;

  /// Holds logins until completed.
  Completer<void>? holdLogins;

  int logins = 0;
  int refused = 0;
  final paths = <String>[];

  Future<void> goDown() => _server.close(force: true);

  Future<void> comeBack() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _listen();
  }

  void _listen() => _server.listen(_handle);

  static String token(DateTime expiry, int serial) {
    String part(Map<String, Object> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
    return '${part({'alg': 'HS256'})}.${part({'exp': expiry.millisecondsSinceEpoch ~/ 1000, 'n': serial})}.sig';
  }

  String _issue() {
    final t = token(tokenExpiry, logins);
    tokens.add(t);
    return t;
  }

  bool _accepts(HttpRequest req) {
    if (refuseNext > 0) {
      refuseNext--;
      return false;
    }
    final h = req.headers;
    final bearer = h.value('authorization');
    if (bearer != null) return tokens.contains(bearer.replaceFirst('Bearer ', ''));
    final key = h.value('x-api-key');
    if (key != null) return apiKeys[key] == h.value('x-api-secret');
    return h.value('x-api-signature') != null && acceptSignatures;
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    paths.add(path);
    if (path.startsWith('/ws/')) {
      final ws = await WebSocketTransformer.upgrade(req);
      ws.listen((msg) {
        final login = jsonDecode(msg as String) as Map;
        final jwt = (login['params'] as Map)['jwt'];
        if (tokens.contains(jwt)) {
          ws.add('LOGGED_IN');
        } else {
          ws.add('[401: Unauthorized] Invalid user credentials');
          ws.close();
        }
      });
      return;
    }
    final body = await utf8.decoder.bind(req).join();
    if (path == '/auth/login/LoginLocalUser') {
      logins++;
      await holdLogins?.future;
      final status = loginStatus;
      if (status != null) return _answer(req, status, {'error': 'Too many attempts'});
      final params = jsonDecode(body) as Map;
      if ((params['username'], params['password']) != account) {
        return _answer(req, 401, {'error': 'Invalid login credentials'});
      }
      if (secondFactor != null) return _answer(req, 200, {'type': secondFactor, 'data': <String, Object>{}});
      return _answer(req, 200, {
        'type': 'Jwt',
        'data': {'jwt': _issue()},
      });
    }
    if (path == '/auth/login/CompleteTotpLogin') {
      if ((jsonDecode(body) as Map)['code'] != '123456') {
        return _answer(req, 401, {'error': 'Invalid TOTP code'});
      }
      return _answer(req, 200, {'jwt': _issue()});
    }
    if (!_accepts(req)) {
      refused++;
      return _answer(req, 401, {'error': refusal});
    }
    return _answer(req, 200, path == '/read/GetVersion' ? {'version': '2.4.0'} : <String, Object>{});
  }

  Future<void> _answer(HttpRequest req, int status, Object body) async {
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
    await req.response.close();
  }
}
