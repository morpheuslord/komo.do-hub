import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/systems/console/rfb.dart';
import 'package:komodo_hub/systems/core/system_profile.dart';
import 'package:komodo_hub/systems/proxmox/proxmox_client.dart';
import 'package:komodo_hub/systems/proxmox/termproxy.dart';

/// Screens and terminals of a server, or of a guest on it, that sends what
/// no honest one does.
void main() {
  List<int> u16(int n) => [n >> 8 & 255, n & 255];
  List<int> u32(int n) => [...u16(n >> 16 & 0xffff), ...u16(n & 0xffff)];

  /// A screen of [w] by [h] that then sends [more]. Returns how it ended.
  Future<(Object?, RfbClient, List<String>)> screen(int w, int h, List<int> more, {List<int>? name}) async {
    final input = StreamController<List<int>>(), done = Completer<Object?>();
    final copied = <String>[];
    final c = RfbClient(input.stream, (_) {}, password: 'x', onDone: done.complete)..onClipboard = copied.add;
    input
      ..add(ascii.encode('RFB 003.008\n'))
      ..add([1, 1, 0, 0, 0, 0])
      ..add([...u16(w), ...u16(h), ...List.filled(16, 0), ...name ?? u32(0)])
      ..add(more);
    unawaited(input.close());
    return (await done.future.timeout(const Duration(seconds: 20)), c, copied);
  }

  List<int> rect(int w, int h, int kind, List<int> data) => [
    ...[0, 0], ...u16(1), ...u16(0), ...u16(0), ...u16(w), ...u16(h), ...u32(kind), ...data, //
  ];

  /// A message from the clipboard of the guest, packed as QEMU does it.
  List<int> clip(List<int> plain) {
    final packed = zlib.encode(plain);
    return [3, 0, 0, 0, ...u32(-(packed.length + 4)), ...u32(1 << 28 | 1), ...packed];
  }

  test('a picture that unpacks to far more than its size ends the screen', () async {
    final bomb = ZLibCodec(level: 9).encode(Uint8List(64 * 1024 * 1024));
    expect(bomb.length, lessThan(100 * 1024));
    // One square of one colour is all that is there to draw.
    final (small, _, _) = await screen(64, 64, rect(64, 64, 16, [...u32(bomb.length), ...bomb]));
    expect(small, isA<ProtocolException>());
    // The same bytes for a screen they could be meant for.
    final short = ZLibCodec(level: 9).encode(Uint8List(4 * 1024 * 1024));
    final (packed, _, _) = await screen(256, 256, rect(256, 256, 16, [...u32(short.length), ...short]));
    expect(packed, isA<ProtocolException>());
  });

  test('a picture of the usual kind still draws', () async {
    final square = zlib.encode([1, 10, 20, 30]);
    final (error, c, _) = await screen(8, 8, rect(8, 8, 16, [...u32(square.length), ...square]));
    expect(error, isNull);
    expect(c.pixels.sublist(0, 4), [10, 20, 30, 255]);
  });

  test('a clipboard without a limit is left out, and what follows still counts', () async {
    final text = utf8.encode('hello');
    final (error, _, copied) = await screen(1, 1, [
      ...clip([...u32(200 * 1024 * 1024), ...Uint8List(32 * 1024 * 1024)]),
      ...[3, 0, 0, 0], ...u32(3 * 1024 * 1024), ...Uint8List(3 * 1024 * 1024), //
      ...clip([...u32(text.length), ...text]),
    ]);
    expect(error, isNull);
    expect(copied, ['hello']);
  });

  test('a pointer larger than any and a name without an end', () async {
    final (error, _, _) = await screen(1, 1, rect(20000, 20000, -239, const []));
    expect(error, isA<ProtocolException>());
    final long = utf8.encode('v' * 5000);
    final (ok, c, _) = await screen(1, 1, const [], name: [...u32(long.length), ...long]);
    expect(ok, isNull);
    expect(c.name.length, 300);
  });

  test('what the app can’t draw as fast as it comes waits at the server', () async {
    final held = <String>[];
    final input = StreamController<List<int>>(
      sync: true,
      onPause: () => held.add('waits'),
      onResume: () => held.add('goes on'),
    );
    final c = RfbClient(input.stream, (_) {}, password: 'x');
    addTearDown(input.close);
    addTearDown(c.close);
    const flood = 9 * 1024 * 1024;
    input
      ..add([
        ...ascii.encode('RFB 003.008\n'),
        1,
        1,
        0,
        0,
        0,
        0,
        ...u16(1),
        ...u16(1),
        ...List.filled(16, 0),
        ...u32(0),
      ])
      ..add([3, 0, 0, 0, ...u32(flood)])
      ..add(Uint8List(flood));
    expect(held, ['waits']);
    await pumpEventQueue();
    expect(held, ['waits', 'goes on']);
    expect(c.ready, isTrue);
  });

  test('a flood of messages leaves the app time for its own', () async {
    final input = StreamController<List<int>>();
    final c = RfbClient(input.stream, (_) {}, password: 'x');
    input
      ..add([
        ...ascii.encode('RFB 003.008\n'),
        1,
        1,
        0,
        0,
        0,
        0,
        ...u16(1),
        ...u16(1),
        ...List.filled(16, 0),
        ...u32(0),
      ])
      // Updates with nothing in them, far more than were asked for.
      ..add(Uint8List(8 * 1024 * 1024));
    final clock = Stopwatch()..start();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(clock.elapsedMilliseconds, lessThan(2000));
    c.close();
    await input.close();
  });

  test('a terminal that refuses with a flood shows a line of it', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      if (req.method == 'POST') {
        req.response.write(
          jsonEncode({
            'data': {'port': '5900', 'ticket': 'PVEVNC:abc'},
          }),
        );
        return req.response.close();
      }
      (await WebSocketTransformer.upgrade(req)).add('no ${'x' * 200000}');
    });
    final client = ProxmoxClient(
      ProxmoxProduct.pve,
      profile: SystemProfile(
        id: 's',
        type: 'pve',
        name: 'lab',
        address: Uri.parse('http://127.0.0.1:${server.port}'),
        method: SystemAuthMethod.token,
        allowInsecureHttp: true,
      ),
      credentials: const SystemCredentials(username: 'root@pam', tokenId: 'root@pam!a', tokenSecret: 's'),
    );
    addTearDown(client.close);
    await expectLater(
      TermproxyPipe.open(client, '/nodes/pve/lxc/100'),
      throwsA(isA<AuthException>().having((e) => e.message.length, 'length', lessThanOrEqualTo(300))),
    );
  });
}
