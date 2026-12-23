import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/profile.dart';
import 'api_exception.dart';
import 'credentials.dart';
import 'signing.dart';
import 'transport.dart';

/// Talks to the HTTP API of one Komodo Core (v2).
///
/// Requests go to `POST {address}/{read|write|execute}/{Type}` with the
/// parameters as the JSON body. Credentials are attached per request, and
/// a signing key signs each request right before it is sent.
class KomodoClient {
  KomodoClient({
    required this.profile,
    required this.credentials,
    HttpClient? httpClient,
    RequestSigner? signer,
    this.timeout = const Duration(seconds: 20),
  }) : _http = httpClient ?? buildHttpClient(pinnedSha256: profile.pinnedCertSha256),
       _signer = signer;

  final ServerProfile profile;
  final Credentials credentials;
  final Duration timeout;
  final HttpClient _http;
  final RequestSigner? _signer;

  static const _maxBody = 32 * 1024 * 1024;

  Uri get address => profile.address;

  /// Creates a client, preparing the signer for a signing key.
  static Future<KomodoClient> create(ServerProfile profile, Credentials credentials, {HttpClient? httpClient}) async {
    final signer = credentials is SigningKeyCredentials ? await RequestSigner.fromSeed(credentials.seed) : null;
    return KomodoClient(profile: profile, credentials: credentials, httpClient: httpClient, signer: signer);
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
  Future<Map<String, String>> authHeaders(String method, String path, List<int> body) async {
    final c = credentials;
    return switch (c) {
      ApiKeyCredentials() => {'X-API-KEY': c.key, 'X-API-SECRET': c.secret},
      JwtCredentials() => {'Authorization': 'Bearer ${c.jwt}'},
      SigningKeyCredentials() => await _signer!.headers(base: address, method: method, path: path, body: body),
    };
  }

  Future<dynamic> _send(String method, String path, Map<String, dynamic>? params) async {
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
      final auth = await authHeaders(method, path, body);
      auth.forEach(req.headers.set);
      if (body.isNotEmpty) req.add(body);
      final res = await req.close().timeout(timeout);
      final text = await _readBody(res).timeout(timeout);
      return _decode(res.statusCode, text, uri);
    } catch (e) {
      throw mapIoError(e, uri);
    }
  }

  Future<String> _readBody(HttpClientResponse res) async {
    final chunks = <int>[];
    await for (final chunk in res) {
      chunks.addAll(chunk);
      if (chunks.length > _maxBody) {
        throw const ProtocolException('The answer from Komodo Core was too large');
      }
    }
    return utf8.decode(chunks, allowMalformed: true);
  }

  dynamic _decode(int status, String text, Uri uri) => decodeCoreAnswer(status, text);

  /// Runs a command in a terminal over HTTP and streams its output lines.
  ///
  /// The stream ends after the line with Komodo's exit code marker, which
  /// is passed to [onExit] instead of the stream.
  Stream<String> executeTerminal(Map<String, dynamic> body, {void Function(String code)? onExit}) async* {
    _guardScheme();
    const path = '/terminal/execute';
    final uri = _resolve(path);
    final bytes = utf8.encode(jsonEncode(body));
    HttpClientResponse res;
    try {
      final req = await _http.postUrl(uri).timeout(timeout);
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      req.contentLength = bytes.length;
      (await authHeaders('POST', path, bytes)).forEach(req.headers.set);
      req.add(bytes);
      res = await req.close().timeout(timeout);
    } catch (e) {
      throw mapIoError(e, uri);
    }
    if (res.statusCode >= 300) {
      final text = await _readBody(res);
      _decode(res.statusCode, text, uri);
      return;
    }
    var exited = false;
    await for (final line in res.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.startsWith('__KOMODO_EXIT_CODE')) {
        exited = true;
        onExit?.call(line.split(':').skip(1).join(':'));
        break;
      }
      yield line;
    }
    if (!exited) onExit?.call('');
  }

  void close() => _http.close(force: true);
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
