import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/features/overview/overview_screen.dart';
import 'package:komodo_hub/features/stacks/stack_detail_screen.dart';
import 'package:komodo_hub/features/stacks/stacks_screen.dart';
import 'package:komodo_hub/ui/drawings/containers.dart';
import 'package:komodo_hub/ui/drawings/drawing.dart';
import 'package:komodo_hub/ui/widgets/status.dart';
import 'package:komodo_hub/ui/widgets/surfaces.dart';

import '../support/fake_client.dart';
import '../support/harness.dart';

Map<String, Object> _stack(String id, String name, String state, {String server = 's1', String on = 'atlas'}) => {
  'id': id,
  'name': name,
  'tags': <String>[],
  'info': {'state': state, 'server_id': server, 'server_name': on, 'project_missing': state == 'down'},
};

Map<String, Object> _update(String id, String operation, {bool success = true}) => {
  'id': 'u-$id',
  'operation': operation,
  'start_ts': 1000,
  'success': success,
  'username': 'cj',
  'status': 'Complete',
  'target': {'type': 'Stack', 'id': id},
};

/// Down, stopped and unreachable stacks, on the screens that count and list
/// them: the ones someone took down in grey, the outages in red.
void main() {
  setUpAll(loadFonts);

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  }

  FakeKomodoClient client(List<Map<String, Object>> stacks, [List<Map<String, Object>> updates = const []]) =>
      FakeKomodoClient(
        fixtures: {
          ...demoFixtures(),
          'ListStacks': stacks,
          'GetStacksSummary': {'total': stacks.length, 'running': 1, 'down': stacks.length - 1},
          'ListUpdates': {'updates': updates},
        },
      );

  /// How the row of [name] draws it.
  Look lookOfRow(WidgetTester tester, String name) {
    final row = find.ancestor(of: find.text(name), matching: find.byType(Panel)).first;
    final view = tester.widget<DrawingView>(find.descendant(of: row, matching: find.byType(DrawingView)));
    return (view.drawing as ContainerGlyph).look;
  }

  testWidgets('a stack taken down on purpose is a grey count and needs no attention', (tester) async {
    await pumpScreen(
      tester,
      const OverviewScreen(),
      client: client(
        [_stack('a', 'immich', 'running'), _stack('b', 'reverse-dns', 'down')],
        [_update('b', 'DestroyStack')],
      ),
    );
    expect(find.text('1 down'), findsOneWidget);
    expect(find.textContaining('unhealthy'), findsNothing);
    expect(find.text('reverse-dns'), findsNothing);
    await finish(tester);
  });

  testWidgets('a stack whose deploy failed is red and says why', (tester) async {
    await pumpScreen(
      tester,
      const OverviewScreen(),
      client: client(
        [_stack('a', 'immich', 'running'), _stack('b', 'reverse-dns', 'down'), _stack('c', 'web', 'down')],
        [_update('b', 'DeployStack', success: false), _update('c', 'DestroyStack')],
      ),
    );
    expect(find.text('1 unhealthy · 1 down'), findsOneWidget);
    expect(find.text('Stack · Down on atlas · The last deploy failed'), findsOneWidget);
    expect(lookOfRow(tester, 'reverse-dns'), Look.lost);
    expect(find.text('web'), findsNothing);
    await finish(tester);
  });

  testWidgets('the drawings tell a stack taken down from one that failed', (tester) async {
    Map<String, Object> withService(String id, String name) => {
      ..._stack(id, name, 'down'),
      'info': {
        'state': 'down',
        'server_id': 's1',
        'server_name': 'atlas',
        'services': [
          {'service': 'web', 'image': 'caddy:2'},
        ],
      },
    };
    final c = FakeKomodoClient(
      fixtures: {
        ...client(
          [withService('b', 'failed'), withService('c', 'retired')],
          [_update('b', 'DeployStack', success: false), _update('c', 'DestroyStack')],
        ).fixtures,
        'ListStackServices': [
          {'service': 'web', 'image': 'caddy:2'},
        ],
      },
    );
    await pumpScreen(tester, const StacksScreen(), client: c);
    expect(lookOfRow(tester, 'failed'), Look.lost);
    expect(lookOfRow(tester, 'retired'), Look.down);
    for (final (id, look) in [('b', Look.lost), ('c', Look.down)]) {
      await pumpScreen(
        tester,
        StackDetailScreen(key: ValueKey(id), id: id),
        client: c,
      );
      final view = tester.widget<DrawingView>(
        find.byWidgetPredicate((w) => w is DrawingView && w.drawing is StackDrawing),
      );
      expect((view.drawing as StackDrawing).units, [Unit('web', look)]);
    }
    await finish(tester);
  });

  testWidgets('stacks on an unreachable server count as unhealthy, in the server’s row', (tester) async {
    await pumpScreen(
      tester,
      const OverviewScreen(),
      client: client([
        _stack('a', 'immich', 'running'),
        _stack('b', 'backup', 'unknown', server: 's3', on: 'vault-backup'),
        _stack('c', 'offsite', 'unknown', server: 's3', on: 'vault-backup'),
      ]),
    );
    expect(find.text('2 unhealthy'), findsOneWidget);
    expect(find.text('Server · Unreachable · 2 stacks and deployments on it'), findsOneWidget);
    expect(find.text('backup'), findsNothing);
    await finish(tester);
  });

  testWidgets('the list gives the reason, and only outages are red', (tester) async {
    await pumpScreen(
      tester,
      const StacksScreen(),
      client: client(
        [
          _stack('a', 'dns', 'down'),
          _stack('b', 'web', 'down'),
          _stack('c', 'backup', 'unknown', server: 's3', on: 'vault-backup'),
        ],
        [_update('a', 'DestroyStack'), _update('b', 'DeployStack', success: false)],
      ),
    );
    expect(find.text('atlas · Taken down by cj'), findsOneWidget);
    expect(find.text('atlas · The last deploy failed'), findsOneWidget);
    expect(find.text('vault-backup · Its server can’t be reached'), findsOneWidget);
    final tones = tester.widgetList<StatusDot>(find.byType(StatusDot)).map((d) => d.tone).toList();
    // By name: backup, dns, web.
    expect(tones, [Tone.danger, Tone.idle, Tone.danger]);
    await finish(tester);
  });

  testWidgets('a stack that is down has no warning about its missing project', (tester) async {
    await pumpScreen(
      tester,
      const StackDetailScreen(id: 'b'),
      client: client([_stack('b', 'reverse-dns', 'down')], [_update('b', 'DestroyStack')]),
    );
    expect(find.textContaining('Taken down by cj'), findsOneWidget);
    expect(find.textContaining('compose project isn’t'), findsNothing);
    await finish(tester);
  });
}
