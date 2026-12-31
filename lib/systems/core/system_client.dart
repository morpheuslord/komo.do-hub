import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/api/api_exception.dart';
import '../../core/api/transport.dart';
import '../../core/api/ws_connect.dart';
import 'system_profile.dart';

/// Signs a [SystemClient] in again when its credentials stop working.
abstract interface class SystemKeeper {
  /// Returns credentials that work in place of [used]. [refusal] is the
  /// answer to [used], or null when a session is only getting old. Throws
  /// when the person is needed or the system can't be reached.
  Future<SystemCredentials> renew(SystemClient client, SystemCredentials used, AuthException? refusal);
}

/// Talks to the HTTP API of one system.
///
/// Each system extends this with how it authenticates a request and how it
/// answers. What they share lives here: one certificate rule, no redirects,
/// one timeout, and signing in again. A request answered with 401 is sent
/// once more after a renewal; requests that need it at the same time share
/// one. A session past half its life is renewed before the next request, so
/// an account with a second factor isn't asked for a new code while the app
/// is in use.
abstract class SystemClient {
  SystemClient({
    required this.profile,
    required SystemCredentials credentials,
    HttpClient? httpClient,
    SystemKeeper? keeper,
    this.timeout = const Duration(seconds: 20),
  }) : _credentials = credentials,
       _http = httpClient ?? buildHttpClient(pinnedSha256: profile.pinnedCertSha256),
       _keeper = keeper;

  final SystemProfile profile;
  final Duration timeout;
  final HttpClient _http;
  final SystemKeeper? _keeper;
  SystemCredentials _credentials;
  Future<SystemCredentials>? _renewal;
  DateTime? _nextEarlyRenewal;
  bool _closed = false;

  SystemCredentials get credentials => _credentials;

  static const _maxBody = 32 * 1024 * 1024;

  // What each system defines ------------------------------------------------

  /// The product's name for messages, like "Proxmox VE".
  String get product;

  /// What every API path starts with, like `/api2/json`.
  String get prefix;

  /// The headers that authenticate a request with [c].
  Map<String, String> authHeaders(SystemCredentials c, {required bool write});

  /// The address and more headers a request really goes out with.
  (Uri, Map<String, String>) route(Uri uri) => (uri, const {});

  /// The decoded answer for a 2xx, and a [SystemException] for the rest.
  dynamic decode(int status, String reason, String text);

  /// The body of a write as its content type and bytes. JSON by default.
  (ContentType, List<int>) encodeBody(Object body) => (ContentType.json, utf8.encode(jsonEncode(body)));

  /// Asks the system whether it accepts [c], without renewing anything.
  Future<void> check(SystemCredentials c);

  /// The version of the system.
  Future<String> version();

  // Requests ----------------------------------------------------------------

  Future<dynamic> get(String path, {Map<String, Object?> query = const {}}) => send('GET', path, query: query);

  Future<dynamic> post(String path, {Object? body, Map<String, Object?> query = const {}}) =>
      send('POST', path, body: body ?? const <String, dynamic>{}, query: query);

  Future<dynamic> put(String path, {Object? body, Map<String, Object?> query = const {}}) =>
      send('PUT', path, body: body ?? const <String, dynamic>{}, query: query);

  Future<dynamic> delete(String path, {Object? body, Map<String, Object?> query = const {}}) =>
      send('DELETE', path, body: body, query: query);

  /// Sends a request with the current credentials, renewed when needed.
  Future<dynamic> send(
    String method,
    String path, {
    Map<String, Object?> query = const {},
    Object? body,
    Map<String, String> headers = const {},
    Duration? timeout,
  }) => _authorized((c) => request(method, path, c, query: query, body: body, headers: headers, timeout: timeout));

  /// Sends one request with exactly [c], or none when it is null.
  Future<dynamic> request(
    String method,
    String path,
    SystemCredentials? c, {
    Map<String, Object?> query = const {},
    Object? body,
    Map<String, String> headers = const {},
    Duration? timeout,
  }) async {
    final answer = await requestRaw(method, path, c, query: query, body: body, headers: headers, timeout: timeout);
    return decode(answer.status, answer.reason, answer.text);
  }

  /// Like [request], for answers whose headers matter, like a cookie.
  Future<SystemAnswer> requestRaw(
    String method,
    String path,
    SystemCredentials? c, {
    Map<String, Object?> query = const {},
    Object? body,
    Map<String, String> headers = const {},
    Duration? timeout,
  }) async {
    final limit = timeout ?? this.timeout;
    final uri = resolve(path, query);
    try {
      final res = await _open(method, uri, c, body: body, headers: headers, limit: limit);
      final bytes = await _readBody(res).timeout(limit);
      return SystemAnswer(
        status: res.statusCode,
        reason: res.reasonPhrase,
        bytes: bytes,
        cookies: {
          for (final h in res.headers[HttpHeaders.setCookieHeader] ?? const <String>[])
            if (h.contains('=')) h.substring(0, h.indexOf('=')): h.substring(h.indexOf('=') + 1).split(';').first,
        },
      );
    } catch (e) {
      throw mapIoError(e, uri, product: product, pinnedSha256: profile.pinnedCertSha256);
    }
  }

  /// The raw bytes of an answer, like a container's log.
  Future<Uint8List> getBytes(String path, {Map<String, Object?> query = const {}}) => _authorized((c) async {
    final answer = await requestRaw('GET', path, c, query: query);
    if (answer.status >= 300) decode(answer.status, answer.reason, answer.text);
    return answer.bytes;
  });

  /// Something that isn't JSON, like YAML.
  Future<String> getText(String path, {Map<String, Object?> query = const {}, required String accept}) =>
      _authorized((c) async {
        final answer = await requestRaw('GET', path, c, query: query, headers: {'accept': accept});
        if (answer.status >= 300) decode(answer.status, answer.reason, answer.text);
        return answer.text;
      });

  /// A file of the web server itself, outside [prefix] and without signing
  /// in, like the description of an API.
  Future<String> getPlain(String path) async {
    final base = profile.address;
    final uri = Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '${base.path}$path',
    );
    const limit = Duration(seconds: 90);
    try {
      final res = await _open('GET', uri, null, body: null, headers: const {}, limit: limit);
      final bytes = await _readBody(res).timeout(limit);
      if (res.statusCode != 200) {
        throw ServerException('$path answered with ${res.statusCode}', status: res.statusCode, product: product);
      }
      return utf8.decode(bytes, allowMalformed: true);
    } catch (e) {
      throw mapIoError(e, uri, product: product, pinnedSha256: profile.pinnedCertSha256);
    }
  }

  /// An answer that keeps coming, like the progress of an image pull. The
  /// caller reads or cancels it.
  Future<Stream<List<int>>> stream(
    String method,
    String path, {
    Map<String, Object?> query = const {},
    Object? body,
    Map<String, String> headers = const {},
  }) => _authorized((c) async {
    final uri = resolve(path, query);
    try {
      final res = await _open(method, uri, c, body: body, headers: headers, limit: timeout);
      if (res.statusCode >= 300) {
        final text = utf8.decode(await _readBody(res).timeout(timeout), allowMalformed: true);
        decode(res.statusCode, res.reasonPhrase, text);
      }
      return res;
    } catch (e) {
      throw mapIoError(e, uri, product: product, pinnedSha256: profile.pinnedCertSha256);
    }
  });

  /// Sends a file as a form, piece by piece, after the text [fields].
  /// [sent] hears how many bytes went out.
  Future<dynamic> upload(
    String path, {
    required Map<String, String> fields,
    required String fileField,
    required String name,
    required int? length,
    required Stream<List<int>> Function() read,
    void Function(int bytes)? sent,
    String method = 'POST',
    Map<String, Object?> query = const {},
  }) => _authorized((c) async {
    final uri = resolve(path, query);
    final mark = 'app-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    String quoted(String v) => v.replaceAll(RegExp('["\r\n]'), '_');
    final head = StringBuffer();
    fields.forEach((k, v) => head.write('--$mark\r\nContent-Disposition: form-data; name="$k"\r\n\r\n$v\r\n'));
    head.write(
      '--$mark\r\nContent-Disposition: form-data; name="$fileField"; filename="${quoted(name)}"\r\n'
      'Content-Type: application/octet-stream\r\n\r\n',
    );
    final before = utf8.encode('$head'), after = utf8.encode('\r\n--$mark--\r\n');
    try {
      guardScheme();
      final (to, more) = route(uri);
      final req = await _http.openUrl(method, to).timeout(timeout);
      req.followRedirects = false;
      authHeaders(c, write: true).forEach(req.headers.set);
      more.forEach(req.headers.set);
      req.headers.contentType = ContentType('multipart', 'form-data', parameters: {'boundary': mark});
      // Without its size it goes out in pieces.
      req.contentLength = length == null ? -1 : before.length + length + after.length;
      req.add(before);
      var done = 0;
      await req.addStream(
        read().map((piece) {
          done += piece.length;
          sent?.call(done);
          return piece;
        }),
      );
      req.add(after);
      // The server can take a while to move a large file into place.
      final res = await req.close().timeout(const Duration(minutes: 10));
      final bytes = await _readBody(res).timeout(timeout);
      return decode(res.statusCode, res.reasonPhrase, utf8.decode(bytes, allowMalformed: true));
    } catch (e) {
      throw mapIoError(e, uri, product: product, pinnedSha256: profile.pinnedCertSha256);
    }
  });

  /// Sends [fields] and small [files] as a form.
  Future<dynamic> sendForm(
    String path,
    Map<String, String> fields, {
    Map<String, (String name, List<int> bytes)> files = const {},
    String method = 'POST',
    Map<String, Object?> query = const {},
    Duration? timeout,
  }) => _authorized((c) async {
    final mark = 'app-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final body = BytesBuilder(copy: false);
    void text(String s) => body.add(utf8.encode(s));
    fields.forEach((k, v) => text('--$mark\r\nContent-Disposition: form-data; name="$k"\r\n\r\n$v\r\n'));
    for (final e in files.entries) {
      final name = e.value.$1.replaceAll(RegExp('["\r\n]'), '_');
      text(
        '--$mark\r\nContent-Disposition: form-data; name="${e.key}"; filename="$name"\r\n'
        'Content-Type: application/octet-stream\r\n\r\n',
      );
      body.add(e.value.$2);
      text('\r\n');
    }
    text('--$mark--\r\n');
    final uri = resolve(path, query), limit = timeout ?? this.timeout;
    try {
      final res = await _open(
        method,
        uri,
        c,
        body: RawBody(ContentType('multipart', 'form-data', parameters: {'boundary': mark}), body.takeBytes()),
        headers: const {},
        limit: limit,
      );
      final bytes = await _readBody(res).timeout(limit);
      return decode(res.statusCode, res.reasonPhrase, utf8.decode(bytes, allowMalformed: true));
    } catch (e) {
      throw mapIoError(e, uri, product: product, pinnedSha256: profile.pinnedCertSha256);
    }
  });

  /// Sends a file as the whole body, and gives back the answer as it comes.
  Future<Stream<List<int>>> sendFile(
    String path, {
    Map<String, Object?> query = const {},
    required int? length,
    required Stream<List<int>> Function() read,
    String type = 'application/x-tar',
    void Function(int bytes)? sent,
  }) => _authorized((c) async {
    final uri = resolve(path, query);
    try {
      guardScheme();
      final (to, more) = route(uri);
      final req = await _http.openUrl('POST', to).timeout(timeout);
      req.followRedirects = false;
      authHeaders(c, write: true).forEach(req.headers.set);
      more.forEach(req.headers.set);
      req.headers.contentType = ContentType.parse(type);
      req.contentLength = length ?? -1;
      var done = 0;
      await req.addStream(
        read().map((piece) {
          done += piece.length;
          sent?.call(done);
          return piece;
        }),
      );
      final res = await req.close().timeout(const Duration(minutes: 30));
      if (res.statusCode >= 300) {
        final text = utf8.decode(await _readBody(res).timeout(timeout), allowMalformed: true);
        decode(res.statusCode, res.reasonPhrase, text);
      }
      return res;
    } catch (e) {
      throw mapIoError(e, uri, product: product, pinnedSha256: profile.pinnedCertSha256);
    }
  });

  /// Opens a websocket below [prefix] with the current credentials.
  Future<WebSocket> webSocket(String path, {Map<String, Object?> query = const {}, List<String> protocols = const []}) {
    guardScheme();
    return _authorized((c) {
      final uri = resolve(path, query);
      return connectWebSocket(
        profile.address.replace(path: ''),
        uri.path,
        rawQuery: uri.query,
        pinnedSha256: profile.pinnedCertSha256,
        headers: authHeaders(c, write: false),
        protocols: protocols,
        product: product,
      );
    });
  }

  /// The whole address of [path]. Names a system sent are part of many paths,
  /// so one that would lead to another place is refused: a step on `..` would
  /// be a step on what holds it.
  Uri resolve(String path, [Map<String, Object?> query = const {}]) {
    if (leavesItsPlace(path)) throw const ClientException('That name can’t be part of an address');
    final q = <String, List<String>>{
      for (final e in query.entries)
        if (e.value != null) e.key: e.value is List ? [for (final v in e.value! as List) '$v'] : ['${e.value}'],
    };
    final base = profile.address;
    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '${base.path}$prefix$path',
      queryParameters: q.isEmpty ? null : q,
    );
  }

  void guardScheme() {
    if (profile.isHttp && !profile.allowInsecureHttp) {
      throw const ClientException(
        'This connection uses plain HTTP. Edit it and turn on "Allow unencrypted HTTP" to connect',
      );
    }
  }

  Future<HttpClientResponse> _open(
    String method,
    Uri uri,
    SystemCredentials? c, {
    required Object? body,
    required Map<String, String> headers,
    required Duration limit,
  }) async {
    guardScheme();
    if (_closed) throw const ClientException('This connection was closed');
    final (to, more) = route(uri);
    final req = await _http.openUrl(method, to).timeout(limit);
    more.forEach(req.headers.set);
    req.followRedirects = false;
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (c != null) authHeaders(c, write: method != 'GET').forEach(req.headers.set);
    headers.forEach(req.headers.set);
    if (body != null) {
      final (type, bytes) = body is RawBody ? (body.type, body.bytes) : encodeBody(body);
      req.headers.contentType = type;
      req.contentLength = bytes.length;
      req.add(bytes);
    } else if (method != 'GET') {
      req.contentLength = 0;
    }
    return req.close().timeout(limit);
  }

  Future<Uint8List> _readBody(HttpClientResponse res) async {
    final out = BytesBuilder(copy: false);
    await for (final chunk in res) {
      out.add(chunk);
      if (out.length > _maxBody) throw ProtocolException('The answer from $product was too large');
    }
    return out.takeBytes();
  }

  Future<T> _authorized<T>(Future<T> Function(SystemCredentials c) run) async {
    final used = await _usable();
    try {
      return await run(used);
    } on AuthException catch (e) {
      if (e.isPermission || _keeper == null || _closed) rethrow;
      return run(await _renew(used, e));
    }
  }

  Future<SystemCredentials> _usable() async {
    final c = _credentials;
    if (_keeper == null || _closed) return c;
    if (_renewal != null) return _renew(c, null);
    if (c.hasToken) return c;
    final session = c.session;
    if (session == null || session.isOver) return _renew(c, null);
    final next = _nextEarlyRenewal;
    if (!session.isAging || (next != null && DateTime.now().isBefore(next))) return c;
    try {
      return await _renew(c, null);
    } on AuthException {
      rethrow;
    } catch (_) {
      // It still works for a while, so a failed early renewal can wait.
      _nextEarlyRenewal = DateTime.now().add(const Duration(minutes: 1));
      return c;
    }
  }

  Future<SystemCredentials> _renew(SystemCredentials used, AuthException? refusal) {
    final running = _renewal;
    if (running != null) return running;
    if (!identical(_credentials, used)) return Future.value(_credentials);
    return _renewal = () async {
      try {
        return _credentials = await _keeper!.renew(this, used, refusal);
      } finally {
        _renewal = null;
      }
    }();
  }

  void close() {
    _closed = true;
    _http.close(force: true);
  }
}

/// Whether a part of [path] is `.` or `..`, written plainly or encoded.
bool leavesItsPlace(String path) {
  if (!path.contains(RegExp(r'\.|%2e', caseSensitive: false))) return false;
  final plain = path
      .replaceAll(RegExp('%2e', caseSensitive: false), '.')
      .replaceAll(RegExp('%2f|%5c', caseSensitive: false), '/')
      .replaceAll(r'\', '/');
  return plain.split('/').any((s) => s == '.' || s == '..');
}

/// One whole HTTP answer.
class SystemAnswer {
  const SystemAnswer({required this.status, required this.reason, required this.bytes, this.cookies = const {}});

  final int status;
  final String reason;
  final Uint8List bytes;

  /// The cookies it set, by name.
  final Map<String, String> cookies;

  String get text => utf8.decode(bytes, allowMalformed: true);
}

/// Decodes a JSON body, or throws the [ProtocolException] for an answer that
/// came from something else, like a proxy's HTML page.
dynamic decodeSystemJson(String text, String product) {
  if (text.trim().isEmpty) return null;
  try {
    return jsonDecode(text);
  } on FormatException {
    throw ProtocolException("The answer wasn't JSON. Is this the address of $product?");
  }
}

/// Throws for a redirect, which every system's API only sends when the
/// address is wrong.
void refuseRedirect(int status, String product) {
  if (status >= 300 && status < 400) {
    throw ProtocolException(
      '$product answered with a redirect ($status). Check the address, for example http:// versus https://',
    );
  }
}

/// A body that is ready to go.
class RawBody {
  const RawBody(this.type, this.bytes);
  final ContentType type;
  final List<int> bytes;
}
