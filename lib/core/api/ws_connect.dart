import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;

import 'api_exception.dart';
import 'transport.dart';

/// Opens a websocket to [base] + [path] with [rawQuery] sent exactly as
/// given.
///
/// Komodo reads the terminal target from a nested query like
/// `target[type]=Server&target[params][server]=id`, and its parser only
/// understands literal brackets. Dart's [Uri] always percent-encodes `[` and
/// `]`, and [WebSocket.connect] goes through [Uri], so Core answered 400 and
/// the socket never opened. This does the HTTP upgrade itself, then hands
/// the socket to [WebSocket.fromUpgradedSocket].
///
/// TLS follows the same rule as every other request: Android's system trust
/// store without a pin, and only the certificate of [pinnedSha256] with one.
/// Redirects are never followed.
Future<WebSocket> connectWebSocket(
  Uri base,
  String path, {
  String rawQuery = '',
  String? pinnedSha256,
  Duration timeout = const Duration(seconds: 15),
  Map<String, String> headers = const {},
  List<String> protocols = const [],
  String product = 'Komodo Core',
}) async {
  final secure = base.scheme == 'https' || base.scheme == 'wss';
  final port = base.hasPort ? base.port : (secure ? 443 : 80);
  final basePath = base.path.endsWith('/') ? base.path.substring(0, base.path.length - 1) : base.path;
  final target = '$basePath$path${rawQuery.isEmpty ? '' : '?$rawQuery'}';
  if (!_isSafeRequestTarget(target)) {
    throw const ClientException('The websocket address has characters that are not allowed');
  }

  for (final h in [...headers.entries, for (final p in protocols) MapEntry('Sec-WebSocket-Protocol', p)]) {
    if (!_isSafeHeader(h.key, h.value)) {
      throw const ClientException('The websocket headers have characters that are not allowed');
    }
  }

  // One deadline for the TCP connect, TLS and the upgrade together.
  final deadline = DateTime.now().add(timeout);
  Duration left() {
    final d = deadline.difference(DateTime.now());
    if (d <= Duration.zero) throw TimeoutException('websocket connect', timeout);
    return d;
  }

  Socket? socket;
  try {
    socket = await Socket.connect(base.host, port, timeout: left());
    if (secure) {
      socket = await SecureSocket.secure(
        socket,
        host: base.host,
        context: trustContext(pinnedSha256),
        onBadCertificate: (cert) => matchesPin(cert, pinnedSha256),
      ).timeout(left());
    }
    final key = base64.encode(List<int>.generate(16, (_) => Random.secure().nextInt(256)));
    final hostHeader = base.hasPort ? '${_hostForHeader(base.host)}:$port' : _hostForHeader(base.host);
    socket.add(
      ascii.encode(
        'GET $target HTTP/1.1\r\n'
        'Host: $hostHeader\r\n'
        'Upgrade: websocket\r\n'
        'Connection: Upgrade\r\n'
        'Sec-WebSocket-Key: $key\r\n'
        'Sec-WebSocket-Version: 13\r\n'
        'User-Agent: RackHub-Android\r\n'
        '${[for (final h in headers.entries) '${h.key}: ${h.value}\r\n'].join()}'
        '${protocols.isEmpty ? '' : 'Sec-WebSocket-Protocol: ${protocols.join(', ')}\r\n'}'
        '\r\n',
      ),
    );
    // Owned by the returned WebSocket, which closes it.
    // ignore: close_sinks
    final upgraded = await _HandshakeSocket.read(socket, key).timeout(left());
    return WebSocket.fromUpgradedSocket(upgraded, serverSide: false);
  } catch (e) {
    socket?.destroy();
    throw mapIoError(e, base, product: product, pinnedSha256: pinnedSha256);
  }
}

/// Only printable ASCII without spaces, so nothing can end the request line
/// or add a header.
bool _isSafeRequestTarget(String target) =>
    target.startsWith('/') && target.codeUnits.every((c) => c > 0x20 && c < 0x7f);

/// Printable ASCII only, so a header can't end early or add another one.
bool _isSafeHeader(String name, String value) =>
    RegExp(r'^[A-Za-z0-9-]+$').hasMatch(name) && value.codeUnits.every((c) => c >= 0x20 && c < 0x7f);

String _hostForHeader(String host) => host.contains(':') ? '[$host]' : host;

const _wsGuid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const _maxHeaderBytes = 16 * 1024;
const _maxRefusalBody = 4 * 1024;

/// The status line and headers of Core's answer to the upgrade request.
class _Response {
  _Response(this.version, this.status, this.headers);

  final String version;
  final int status;
  final Map<String, String> headers;

  static _Response parse(String head) {
    final lines = head.split('\r\n');
    final m = RegExp(r'^(HTTP/\d\.\d) (\d{3})').firstMatch(lines.first);
    final headers = <String, String>{};
    for (final line in lines.skip(1)) {
      final i = line.indexOf(':');
      if (i > 0) headers[line.substring(0, i).trim().toLowerCase()] = line.substring(i + 1).trim();
    }
    return _Response(m?.group(1) ?? '', m == null ? 0 : int.parse(m.group(2)!), headers);
  }

  int? get contentLength => int.tryParse(headers['content-length'] ?? '');

  /// The error for a refused upgrade, with Core's message when it sent one.
  KomodoException refusal(List<int> rest) {
    final body = utf8.decode(rest, allowMalformed: true).trim();
    final detail = body.isEmpty ? 'HTTP $status' : (body.length > 200 ? '${body.substring(0, 200)}…' : body);
    if (status == 401 || status == 403) return AuthException('The websocket was refused: $detail', status: status);
    if (status >= 300 && status < 400) return const ProtocolException('The websocket was answered with a redirect');
    return ServerException('The websocket was refused: $detail', status: status == 0 ? 502 : status);
  }

  /// Checks a 101 answer is a real websocket upgrade for [key] (RFC 6455).
  KomodoException? checkUpgrade(String key) {
    final expected = base64.encode(sha1.convert(ascii.encode('$key$_wsGuid')).bytes);
    final connection = (headers['connection'] ?? '').toLowerCase().split(',').map((t) => t.trim());
    if (version != 'HTTP/1.1' ||
        (headers['upgrade'] ?? '').toLowerCase() != 'websocket' ||
        !connection.contains('upgrade') ||
        headers['sec-websocket-accept'] != expected) {
      return const ProtocolException('The server sent an invalid websocket handshake');
    }
    return null;
  }
}

/// The socket after a successful upgrade. Reads and checks the HTTP response,
/// then passes on any bytes that came after it, so frames the server sent
/// straight away are not lost.
class _HandshakeSocket extends Stream<Uint8List> implements Socket {
  _HandshakeSocket._(this._inner);

  final Socket _inner;
  late final StreamController<Uint8List> _data;
  late final StreamSubscription<Uint8List> _sub;

  static Future<Socket> read(Socket inner, String key) {
    final s = _HandshakeSocket._(inner);
    final headerDone = Completer<Socket>();
    final buffer = BytesBuilder(copy: false);
    var inHeader = true;
    // For a refused upgrade: the status line and headers, and how much body
    // to wait for, so Core's message isn't cut off when it comes in pieces.
    KomodoException Function(List<int> body)? refusal;
    var bodyWanted = 0;
    final body = BytesBuilder(copy: false);

    void refuse() {
      if (headerDone.isCompleted) return;
      s._sub.pause();
      headerDone.completeError(refusal!(body.takeBytes()));
    }

    s._data = StreamController<Uint8List>(
      sync: true,
      onPause: () => s._sub.pause(),
      onResume: () => s._sub.resume(),
      onCancel: () => s._sub.cancel(),
    );
    s._sub = inner.listen(
      (chunk) {
        if (refusal != null) {
          body.add(chunk);
          if (body.length >= bodyWanted) refuse();
          return;
        }
        if (!inHeader) {
          s._data.add(chunk);
          return;
        }
        buffer.add(chunk);
        final bytes = buffer.toBytes();
        final end = _headerEnd(bytes);
        if (end < 0) {
          if (bytes.length > _maxHeaderBytes) {
            inHeader = false;
            s._sub.pause();
            headerDone.completeError(const ProtocolException('The server sent an oversized websocket response'));
          }
          return;
        }
        inHeader = false;
        final head = latin1.decode(bytes.sublist(0, end));
        final rest = bytes.sublist(end + 4);
        final response = _Response.parse(head);
        if (response.status != 101) {
          refusal = response.refusal;
          bodyWanted = min(response.contentLength ?? _maxRefusalBody, _maxRefusalBody);
          body.add(rest);
          if (body.length >= bodyWanted) {
            refuse();
          } else {
            // Without a length, or if the rest never comes, report what we have.
            Timer(const Duration(seconds: 2), refuse);
          }
          return;
        }
        final error = response.checkUpgrade(key);
        if (error != null) {
          s._sub.pause();
          headerDone.completeError(error);
          return;
        }
        // Hold the rest until the websocket starts listening.
        s._sub.pause();
        if (rest.isNotEmpty) s._pending = Uint8List.fromList(rest);
        headerDone.complete(s);
      },
      onError: (Object e, StackTrace st) {
        if (!headerDone.isCompleted) {
          headerDone.completeError(e, st);
        } else {
          s._data.addError(e, st);
        }
      },
      onDone: () {
        if (refusal != null) {
          refuse();
        } else if (!headerDone.isCompleted) {
          headerDone.completeError(
            const NetworkException('The server closed the connection before the websocket opened'),
          );
        } else {
          s._data.close();
        }
      },
    );
    return headerDone.future;
  }

  Uint8List? _pending;

  static int _headerEnd(Uint8List b) {
    for (var i = 0; i + 3 < b.length; i++) {
      if (b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10) return i;
    }
    return -1;
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final sub = _data.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
    final pending = _pending;
    _pending = null;
    if (pending != null) _data.add(pending);
    _sub.resume();
    return sub;
  }

  // Everything else goes straight to the real socket.

  @override
  Encoding get encoding => _inner.encoding;

  @override
  set encoding(Encoding value) => _inner.encoding = value;

  @override
  void add(List<int> data) => _inner.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) => _inner.addError(error, stackTrace);

  @override
  Future<void> addStream(Stream<List<int>> stream) => _inner.addStream(stream);

  @override
  Future<void> close() => _inner.close();

  @override
  Future<void> get done => _inner.done;

  @override
  Future<void> flush() => _inner.flush();

  @override
  void write(Object? object) => _inner.write(object);

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) => _inner.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => _inner.writeCharCode(charCode);

  @override
  void writeln([Object? object = '']) => _inner.writeln(object);

  @override
  InternetAddress get address => _inner.address;

  @override
  InternetAddress get remoteAddress => _inner.remoteAddress;

  @override
  int get port => _inner.port;

  @override
  int get remotePort => _inner.remotePort;

  @override
  void destroy() => _inner.destroy();

  @override
  bool setOption(SocketOption option, bool enabled) => _inner.setOption(option, enabled);

  @override
  Uint8List getRawOption(RawSocketOption option) => _inner.getRawOption(option);

  @override
  void setRawOption(RawSocketOption option) => _inner.setRawOption(option);
}

/// What the app makes of a websocket upgrade answer: null for a valid 101
/// for [key], otherwise the error it reports. [head] is the status line and
/// headers, [body] what followed them. Top level so the fuzz tests can call
/// it with any answer.
KomodoException? checkUpgradeAnswer(String head, String key, List<int> body) {
  final response = _Response.parse(head);
  if (response.status != 101) return response.refusal(body);
  return response.checkUpgrade(key);
}
