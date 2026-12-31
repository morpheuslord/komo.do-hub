import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../models/profile.dart';
import 'api_exception.dart';
import 'credentials.dart';
import 'signing.dart';
import 'transport.dart';

/// Signs a [KomodoClient] in again when its credentials stop working.
abstract interface class CredentialKeeper {
  /// Returns credentials that work for [client] in place of [used]: new ones,
  /// or the same when the refusal didn't hold up.
  ///
  /// [refusal] is Core's answer to [used], or null when they ran out before
  /// anything was sent. Throws when the person is needed, and also when Core
  /// can't be reached, which says nothing about the credentials.
  Future<Credentials> renew(KomodoClient client, Credentials used, AuthException? refusal);
}

/// Talks to the HTTP API of one Komodo Core (v2).
///
/// Requests go to `POST {address}/{read|write|execute}/{Type}` with the
/// parameters as the JSON body. Credentials are attached per request, and
/// a signing key signs each request right before it is sent.
///
/// With a [CredentialKeeper], a request Core answers with 401 is sent once
/// more after signing in again. Core checks the credentials before anything
/// else, so the refused request had no effect. Requests that need it at the
/// same time share one sign-in.
class KomodoClient {
  KomodoClient({
    required this.profile,
    required Credentials credentials,
    HttpClient? httpClient,
    RequestSigner? signer,
    CredentialKeeper? keeper,
    this.timeout = const Duration(seconds: 20),
  }) : _credentials = credentials,
       _http = httpClient ?? buildHttpClient(pinnedSha256: profile.pinnedCertSha256),
       _signer = signer,
       _keeper = keeper;

  final ServerProfile profile;
  final Duration timeout;
  final CredentialKeeper? _keeper;
  Credentials _credentials;
  Future<Credentials>? _renewal;
  bool _ignoreClock = false;
  bool _closed = false;

  /// What requests are sent with. Changes when a password session is renewed.
  Credentials get credentials => _credentials;
  final HttpClient _http;
  final RequestSigner? _signer;

  Uri get address => profile.address;

  /// Creates a client, preparing the signer for a signing key.
  static Future<KomodoClient> create(
    ServerProfile profile,
    Credentials credentials, {
    HttpClient? httpClient,
    CredentialKeeper? keeper,
  }) async {
    final signer = credentials is SigningKeyCredentials ? await RequestSigner.fromSeed(credentials.seed) : null;
    return KomodoClient(
      profile: profile,
      credentials: credentials,
      httpClient: httpClient,
      signer: signer,
      keeper: keeper,
    );
  }

  /// Runs [run] with credentials, signing in again and repeating it once when
  /// Core refuses them.
  Future<T> _authorized<T>(Future<T> Function(Credentials c) run) async {
    final used = await _usable();
    try {
      return await run(used);
    } on AuthException catch (e) {
      if (e.isPermission || _keeper == null || _closed) rethrow;
      return run(await _renew(used, e));
    }
  }

  /// The current credentials, renewed first when they are known to have run
  /// out. Core limits failed sign-ins per address, so a screen full of
  /// requests shouldn't find out one by one.
  Future<Credentials> _usable() async {
    final c = _credentials;
    if (_keeper == null || _closed) return c;
    if (_renewal != null) return _renew(c, null);
    if (c is! JwtCredentials) return c;
    final ended = c.canSignIn && !_ignoreClock && c.expiresWithin(const Duration(seconds: 30));
    return c.jwt.isEmpty || ended ? _renew(c, null) : c;
  }

  Future<Credentials> _renew(Credentials used, AuthException? refusal) {
    final running = _renewal;
    if (running != null) return running;
    // Another request renewed them while this one was on its way.
    if (!identical(_credentials, used)) return Future.value(_credentials);
    return _renewal = () async {
      try {
        final fresh = await _keeper!.renew(this, used, refusal);
        // A new token that already looks expired means the phone's clock is
        // off: from then on only Core's answers count.
        if (fresh is JwtCredentials && !identical(fresh, used)) {
          _ignoreClock = fresh.expiresWithin(const Duration(seconds: 30));
        }
        return _credentials = fresh;
      } finally {
        _renewal = null;
      }
    }();
  }

  /// Asks Core whether it accepts [c], without renewing anything.
  Future<void> check(Credentials c) => _request('GET', '/user', null, c);

  /// Runs [run], such as opening a websocket, with the current credentials.
  ///
  /// A refused websocket alone doesn't end a session, since a proxy can
  /// refuse one too. The HTTP API is asked, which signs in again if needed,
  /// and [run] is repeated only when that changed the credentials.
  Future<T> withCredentials<T>(Future<T> Function(Credentials c) run) async {
    final used = await _usable();
    try {
      return await run(used);
    } on AuthException {
      if (_keeper == null || _closed) rethrow;
      await user();
      if (identical(_credentials, used)) rethrow;
      return run(_credentials);
    }
  }

  Future<dynamic> read(String type, [Map<String, dynamic> params = const {}]) => _call('/read/$type', params);

  Future<dynamic> write(String type, [Map<String, dynamic> params = const {}]) => _call('/write/$type', params);

  Future<dynamic> execute(String type, [Map<String, dynamic> params = const {}]) => _call('/execute/$type', params);

  /// The signed in user.
  Future<dynamic> user() => _send('GET', '/user', null);

  Future<String> version() async {
    final res = await read('GetVersion');
    if (res is Map && res['version'] is String) return res['version'] as String;
    throw const ProtocolException('Komodo Core did not send its version');
  }

  Future<dynamic> _call(String path, Map<String, dynamic> params) => _send('POST', path, params);

  Uri _resolve(String path) {
    final base = address;
    return base.replace(path: '${base.path}$path');
  }

  void _guardScheme() {
    if (profile.isHttp && !profile.allowInsecureHttp) {
      throw const ClientException(
        'This server uses plain HTTP. Turn on "Allow unencrypted HTTP" for it in the server settings to connect',
      );
    }
  }

  /// Headers that authenticate a request to [path] with [body].
  Future<Map<String, String>> _authHeaders(Credentials c, String method, String path, List<int> body) async {
    return switch (c) {
      ApiKeyCredentials() => {'X-API-KEY': c.key, 'X-API-SECRET': c.secret},
      JwtCredentials() => {'Authorization': 'Bearer ${c.jwt}'},
      SigningKeyCredentials() => await _signer!.headers(base: address, method: method, path: path, body: body),
    };
  }

  Future<dynamic> _send(String method, String path, Map<String, dynamic>? params) =>
      _authorized((c) => _request(method, path, params, c));

  Future<dynamic> _request(String method, String path, Map<String, dynamic>? params, Credentials c) async {
    _guardScheme();
    final uri = _resolve(path);
    final body = params == null ? const <int>[] : utf8.encode(jsonEncode(params));
    try {
      final req = await _http.openUrl(method, uri).timeout(timeout);
      req.followRedirects = false;
      req.persistentConnection = true;
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (params != null) {
        req.headers.contentType = ContentType.json;
        req.contentLength = body.length;
      }
      final auth = await _authHeaders(c, method, path, body);
      auth.forEach(req.headers.set);
      if (body.isNotEmpty) req.add(body);
      final res = await req.close().timeout(timeout);
      final text = await readBody(res).timeout(timeout);
      return text.length < _large ? _decode(res.statusCode, text, uri) : await _decodeLarge(res.statusCode, text);
    } catch (e) {
      throw mapIoError(e, uri, pinnedSha256: profile.pinnedCertSha256);
    }
  }

  /// Answers from this size on are read on another thread, so that a long log
  /// or a big list doesn't hold up the screen.
  static const _large = 256 * 1024;

  static Future<dynamic> _decodeLarge(int status, String text) => Isolate.run(() => decodeCoreAnswer(status, text));

  dynamic _decode(int status, String text, Uri uri) => decodeCoreAnswer(status, text);

  /// Runs a command in a terminal over HTTP and streams its output lines.
  ///
  /// The stream ends after the line with Komodo's exit code marker, which
  /// is passed to [onExit] instead of the stream.
  Stream<String> executeTerminal(Map<String, dynamic> body, {void Function(String code)? onExit}) async* {
    final res = await _authorized((c) => _openTerminal(body, c));
    var exited = false;
    await for (final line in boundedLines(res.transform(const Utf8Decoder(allowMalformed: true)))) {
      if (line.startsWith('__KOMODO_EXIT_CODE')) {
        exited = true;
        onExit?.call(line.split(':').skip(1).join(':'));
        break;
      }
      yield line;
    }
    if (!exited) onExit?.call('');
  }

  /// The answer to a terminal command once Core accepted it.
  Future<HttpClientResponse> _openTerminal(Map<String, dynamic> body, Credentials c) async {
    _guardScheme();
    const path = '/terminal/execute';
    final uri = _resolve(path);
    final bytes = utf8.encode(jsonEncode(body));
    try {
      final req = await _http.postUrl(uri).timeout(timeout);
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      req.contentLength = bytes.length;
      (await _authHeaders(c, 'POST', path, bytes)).forEach(req.headers.set);
      req.add(bytes);
      final res = await req.close().timeout(timeout);
      if (res.statusCode >= 300) _decode(res.statusCode, await readBody(res).timeout(timeout), uri);
      return res;
    } catch (e) {
      throw mapIoError(e, uri, pinnedSha256: profile.pinnedCertSha256);
    }
  }

  void close() {
    _closed = true;
    _http.close(force: true);
  }
}

/// Reads one HTTP answer of Komodo Core: the decoded JSON for a 2xx, and a
/// [KomodoException] for anything else. Top level so the fuzz tests can
/// call it with any status and body.
dynamic decodeCoreAnswer(int status, String text) {
  if (status >= 300 && status < 400) {
    throw ProtocolException(
      'Komodo Core answered with a redirect ($status). Check the address, '
      'for example http:// versus https://',
    );
  }
  dynamic json;
  if (text.isNotEmpty) {
    try {
      json = jsonDecode(text);
    } on FormatException {
      if (status >= 200 && status < 300) {
        throw const ProtocolException("The answer wasn't JSON. Is this the address of Komodo Core?");
      }
    }
  }
  if (status >= 200 && status < 300) return json;

  var message = 'Request failed ($status)';
  var trace = const <String>[];
  if (json is Map) {
    final error = json['error'];
    if (error is String && error.trim().isNotEmpty) message = error.trim();
    if (json['trace'] is List) trace = [for (final t in json['trace'] as List) '$t'];
  } else if (text.trim().isNotEmpty && text.length < 300 && !text.trimLeft().startsWith('<')) {
    message = text.trim();
  }
  if (status == 401 || status == 403) {
    throw AuthException(message, trace: trace, status: status);
  }
  throw ServerException(message, trace: trace, status: status);
}
