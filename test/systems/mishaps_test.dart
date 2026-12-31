import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/systems/core/system_client.dart';
import 'package:komodo_hub/systems/proxmox/proxmox_client.dart';
import 'package:komodo_hub/systems/state/system_actions.dart';
import 'package:komodo_hub/systems/ui/transfer.dart';
import 'package:komodo_hub/ui/theme/theme.dart';
import 'package:komodo_hub/ui/widgets/feedback.dart';

import '../support/fake_system.dart';
import '../support/harness.dart';

/// Names and errors nobody planned for.
void main() {
  test('a name that would lead to another place is never sent', () {
    for (final bad in ['/a/../b', '/a/%2e%2E', '/a/.', '/a/x%2F..%2Fy', r'/a/..\b', '/..']) {
      expect(leavesItsPlace(bad), isTrue, reason: bad);
    }
    for (final fine in ['/nodes/pve.lan/qemu', '/a/..b/c...', '/apis/apps/v1', '/a/local%3Aiso%2Fx.iso']) {
      expect(leavesItsPlace(fine), isFalse, reason: fine);
    }
    final client = FakeProxmox(ProxmoxProduct.pve, const {});
    expect(() => client.resolve('/nodes/pve/storage/..'), throwsA(isA<ClientException>()));
    expect(client.resolve('/nodes/a.b').path, endsWith('/nodes/a.b'));
  });

  test('an error of the app’s own never shows what it stumbled over', () {
    for (final e in [ArgumentError('hush'), StateError('hush'), const SocketException('hush'), Exception('hush')]) {
      final (title, message) = describeError(e);
      expect('$title $message', isNot(contains('hush')));
      expect(message, isNotEmpty);
    }
    expect(describeError(const NetworkException('No route')).$2, 'No route');
  });

  testWidgets('a transfer that breaks in an unknown way can be closed', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.light),
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final done = showTransfer(context, title: 'Sending', run: (_) async => throw StateError('hush'));
    await settle(tester);
    expect(find.textContaining('hush'), findsNothing);
    await tester.tap(find.text('Close'));
    await settle(tester);
    expect(await done, isFalse);
  });

  testWidgets('a step that breaks in an unknown way says so', (tester) async {
    late BuildContext context;
    await pumpSystem(
      tester,
      Scaffold(
        body: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
      {'sys': FakeProxmox(ProxmoxProduct.pve, const {})},
    );
    final step = SystemAction(system: 'sys', id: 'x', label: 'Start web', run: (_) async => throw StateError('hush'));
    final done = runSystemAction(context, step);
    await settle(tester);
    expect(await done, isFalse);
    expect(find.textContaining('Start web'), findsOneWidget);
    expect(find.textContaining('hush'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });
}
