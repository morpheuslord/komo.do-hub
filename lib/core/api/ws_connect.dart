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
/// TLS goes through Android's system trust store, and a certificate it
/// doesn't trust is accepted only when its SHA-256 equals [pinnedSha256],
/// the same rule as every other request. Redirects are never followed.
Future<WebSocket> connectWebSocket(
  Uri base,
  String path, {
  String rawQuery = '',
  String? pinnedSha256,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final secure = base.scheme == 'https' || base.scheme == 'wss';
  final port = base.hasPort ? base.port : (secure ? 443 : 80);
  final basePath = base.path.endsWith('/') ? base.path.substring(0, base.path.length - 1) : base.path;
  final target = '$basePath$path${rawQuery.isEmpty ? '' : '?$rawQuery'}';
  if (!_isSafeRequestTarget(target)) {
    throw const ClientException('The websocket address has characters that are not allowed');
  }

  Socket? socket;
  try {
    socket = await Socket.connect(base.host, port, timeout: timeout);
    if (secure) {
      socket = await SecureSocket.secure(
        socket,
        host: base.host,
        context: SecurityContext(withTrustedRoots: true),
        onBadCertificate: (cert) => pinnedSha256 != null && certFingerprint(cert) == pinnedSha256.toLowerCase(),
      ).timeout(timeout);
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
        'User-Agent: KomodoHub-Android\r\n'
        '\r\n',
      ),
    );
    // Owned by the returned WebSocket, which closes it.
    // ignore: close_sinks
    final upgraded = await _HandshakeSocket.read(socket, key).timeout(timeout);
    return WebSocket.fromUpgradedSocket(upgraded, serverSide: false);
  } catch (e) {
    socket?.destroy();
    throw mapIoError(e, base);
  }
}

/// Only printable ASCII without spaces, so nothing can end the request line
/// or add a header.
bool _isSafeRequestTarget(String target) =>
    target.startsWith('/') && target.codeUnits.every((c) => c > 0x20 && c < 0x7f);

String _hostForHeader(String host) => host.contains(':') ? '[$host]' : host;

const _wsGuid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const _maxHeaderBytes = 16 * 1024;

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

    s._data = StreamController<Uint8List>(
      sync: true,
      onPause: () => s._sub.pause(),
      onResume: () => s._sub.resume(),
      onCancel: () => s._sub.cancel(),
    );
    s._sub = inner.listen(
      (chunk) {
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
            headerDone.completeError(const ProtocolException('Komodo sent an oversized websocket response'));
          }
          return;
        }
        inHeader = false;
        final head = latin1.decode(bytes.sublist(0, end));
        final rest = bytes.sublist(end + 4);
        final error = _checkResponse(head, rest, key);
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
        if (!headerDone.isCompleted) {
          headerDone.completeError(const NetworkException('Komodo closed the connection before the websocket opened'));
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

  static KomodoException? _checkResponse(String head, List<int> rest, String key) {
    final lines = head.split('\r\n');
    final status = RegExp(r'^HTTP/1\.[01] (\d{3})').firstMatch(lines.first);
    final code = status == null ? 0 : int.parse(status.group(1)!);
    if (code != 101) {
      final body = utf8.decode(rest, allowMalformed: true).trim();
      final detail = body.isEmpty ? 'HTTP $code' : (body.length > 200 ? '${body.substring(0, 200)}…' : body);
      if (code == 401 || code == 403) return AuthException('Komodo refused the websocket: $detail', status: code);
      if (code >= 300 && code < 400) return const ProtocolException('Komodo answered the websocket with a redirect');
      return ServerException('Komodo refused the websocket: $detail', status: code == 0 ? 502 : code);
    }
    final headers = <String, String>{};
    for (final line in lines.skip(1)) {
      final i = line.indexOf(':');
      if (i > 0) headers[line.substring(0, i).trim().toLowerCase()] = line.substring(i + 1).trim();
    }
    final expected = base64.encode(sha1.convert(ascii.encode('$key$_wsGuid')).bytes);
    if ((headers['upgrade'] ?? '').toLowerCase() != 'websocket' || headers['sec-websocket-accept'] != expected) {
      return const ProtocolException('Komodo sent an invalid websocket handshake');
    }
    return null;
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
