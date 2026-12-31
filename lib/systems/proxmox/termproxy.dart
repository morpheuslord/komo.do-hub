import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../ui/terminal/live_terminal.dart';
import '../console/rfb.dart';
import '../core/system_client.dart';
import 'proxmox_client.dart';

/// A text console of any Proxmox product.
///
/// The server starts it and gives a ticket that works for seconds. After the
/// ticket is accepted, what is typed goes out as `0:<bytes>:<text>`, a new
/// size as `1:<cols>:<rows>:`, and a `2` now and then keeps it open.
class TermproxyPipe implements TerminalPipe {
  TermproxyPipe._(this._socket, this._output);

  final WebSocket _socket;
  final Stream<List<int>> _output;
  Timer? _alive;

  /// Opens the console at [path], like `/nodes/pve/lxc/100`. With [remote]
  /// it belongs to another server that Datacenter Manager reaches, which
  /// signs in there itself.
  static Future<TermproxyPipe> open(
    ProxmoxClient client,
    String path, {
    Map<String, Object?> body = const {},
    bool remote = false,
  }) async {
    final made = J.of(await client.post('$path/termproxy', body: body));
    final socket = await client.webSocket(
      '$path/vncwebsocket',
      query: {'port': made.str('port', '0'), 'vncticket': made.str('ticket')},
    );
    final out = StreamController<List<int>>();
    final accepted = Completer<void>();
    final early = BytesBuilder();
    late final StreamSubscription<dynamic> sub;
    sub = socket.listen(
      (data) {
        final bytes = data is String ? utf8.encode(data) : data as List<int>;
        if (accepted.isCompleted) return out.add(bytes);
        early.add(bytes);
        final got = early.toBytes();
        if (got.length < 2) return;
        if (got[0] == 0x4f && got[1] == 0x4b) {
          accepted.complete();
          if (got.length > 2) out.add(Uint8List.sublistView(got, 2));
        } else {
          final why = utf8.decode(got.length > 300 ? Uint8List.sublistView(got, 0, 300) : got, allowMalformed: true);
          accepted.completeError(AuthException(why.trim(), status: 401));
          unawaited(sub.cancel());
        }
      },
      onDone: () {
        if (!accepted.isCompleted) {
          accepted.completeError(const AuthException('The server refused the terminal', status: 401));
        }
        unawaited(out.close());
      },
      onError: (Object e) {
        if (!accepted.isCompleted) return accepted.completeError(e);
        out.addError(e);
      },
    );
    out
      ..onPause = sub.pause
      ..onResume = sub.resume
      ..onCancel = sub.cancel;
    final c = client.credentials;
    // The whole name of who signed in, not the one in the answer: some
    // products only say `root` there.
    if (!remote) socket.add(utf8.encode('${c.hasToken ? c.tokenId : c.username}:${made.str('ticket')}\n'));
    try {
      await accepted.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () => throw const NetworkException('The terminal didn’t answer', timedOut: true),
      );
    } catch (_) {
      await socket.close();
      rethrow;
    }
    return TermproxyPipe._(socket, out.stream).._keep();
  }

  void _keep() => _alive = Timer.periodic(const Duration(seconds: 30), (_) => _socket.add(utf8.encode('2')));

  @override
  Stream<List<int>> get output => _output;

  /// Counts bytes, not characters: one wrong length breaks everything after.
  @override
  void input(String text) {
    final bytes = utf8.encode(text);
    const most = 100 * 1024;
    for (var at = 0; at < bytes.length; at += most) {
      final part = bytes.sublist(at, at + most > bytes.length ? bytes.length : at + most);
      _socket.add([...ascii.encode('0:${part.length}:'), ...part]);
    }
  }

  @override
  void resize(int cols, int rows) => _socket.add(utf8.encode('1:$cols:$rows:'));

  @override
  Future<void> close() async {
    _alive?.cancel();
    await _socket.close();
  }
}

/// Opens the picture of a VM at [path], like `/nodes/pve/qemu/100`.
Future<(RfbClient, Future<void> Function() close)> openVnc(
  SystemClient client,
  String path,
  void Function(Object? error) onDone,
) async {
  final made = J.of(await client.post('$path/vncproxy', body: const {'websocket': 1}));
  final ticket = made.str('ticket');
  final socket = await client.webSocket(
    '$path/vncwebsocket',
    query: {'port': made.str('port', '0'), 'vncticket': ticket},
  );
  final rfb = RfbClient(
    socket.map((d) => d is String ? latin1.encode(d) : d as List<int>),
    socket.add,
    // Servers from before 9.1.7 use the start of the ticket.
    password: made.str('password', ticket),
    onDone: onDone,
  );
  return (rfb, () async => socket.close());
}
