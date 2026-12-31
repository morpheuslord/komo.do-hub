import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/app_name.dart';

/// Waits on this phone, and only for it, for the browser to come back from a
/// login page (RFC 8252). No other app can take the answer the way it could
/// take a link with a scheme of its own.
class LoopbackAnswer {
  LoopbackAnswer._(this._server, this._state) {
    _server.listen(_handle, onError: (_) {});
  }

  /// Fixed, because many providers only send people back to an address they
  /// know to the letter.
  static const port = 48210;
  static final address = Uri(scheme: 'http', host: '127.0.0.1', port: port);

  final HttpServer _server;
  final String _state;
  final _answer = Completer<Uri>();

  /// Starts to listen for the answer to the login that carries [state].
  static Future<LoopbackAnswer> listen(String state) async {
    try {
      return LoopbackAnswer._(await HttpServer.bind(InternetAddress.loopbackIPv4, port), state);
    } on SocketException {
      throw const FormatException('Another app uses port $port of this phone, where the browser has to come back to');
    }
  }

  /// The address the browser came back with.
  Future<Uri> get answer => _answer.future;

  Future<void> close() => _server.close(force: true);

  void _handle(HttpRequest request) {
    final uri = request.uri;
    Map<String, String> q;
    try {
      q = uri.queryParameters;
    } on FormatException {
      q = const {};
    }
    final fits =
        request.method == 'GET' &&
        (uri.path == '/' || uri.path.isEmpty) &&
        request.headers.host == address.host &&
        request.headers.port == port;
    // Any page the browser shows could call this address. Only the login that
    // was started here knows the state.
    final ours = fits && q['state'] == _state && (q.containsKey('code') || q.containsKey('error'));
    final done = _answer.isCompleted;
    unawaited(_reply(request.response, ours && !done));
    if (ours && !done) _answer.complete(address.replace(path: '/', queryParameters: q));
  }

  static Future<void> _reply(HttpResponse out, bool ours) async {
    try {
      out.statusCode = ours ? HttpStatus.ok : HttpStatus.notFound;
      out.headers
        ..contentType = ContentType.html
        ..set('Cache-Control', 'no-store')
        ..set('Referrer-Policy', 'no-referrer')
        ..set('Content-Security-Policy', "default-src 'none'; style-src 'unsafe-inline'")
        ..set('X-Content-Type-Options', 'nosniff');
      final text = ours ? 'That worked. Go back to $appName, and close this page.' : 'There is nothing here.';
      out.add(
        utf8.encode(
          '<!doctype html><meta name=viewport content="width=device-width"><title>$appName</title>'
          '<body style="font:18px sans-serif;margin:3em 1.5em;color-scheme:light dark">$text',
        ),
      );
      await out.close();
    } on Object {
      // The browser left.
    }
  }
}
