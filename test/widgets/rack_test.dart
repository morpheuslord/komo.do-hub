import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/features/overview/overview_screen.dart';
import 'package:komodo_hub/ui/drawings/drawing.dart';
import 'package:komodo_hub/ui/drawings/servers.dart';
import 'package:komodo_hub/ui/widgets/surfaces.dart';

import '../support/fake_client.dart';
import '../support/harness.dart';

Map<String, Object?> _lab(int servers) => {
  ...demoFixtures(),
  'ListServers': [
    for (var i = 1; i <= servers; i++)
      {
        'id': 's$i',
        'name': 'node-${i.toString().padLeft(2, '0')}',
        'tags': <String>[],
        'info': {
          'state': 'Ok',
          'stats': {'cpu_perc': i, 'mem_used_gb': 8, 'mem_total_gb': 32, 'disk_used_gb': 100, 'disk_total_gb': 400},
        },
      },
  ],
};

final _rack = find.byWidgetPredicate((w) => w is DrawingView && w.drawing is RackDrawing);

RackDrawing _drawing(WidgetTester t) => t.widget<DrawingView>(_rack).drawing as RackDrawing;

Future<void> _pump(WidgetTester tester, int servers) => pumpScreen(
  tester,
  const OverviewScreen(),
  client: FakeKomodoClient(fixtures: _lab(servers)),
  // Tall enough to build every card at once.
  size: const Size(412, 9000),
);

void main() {
  setUpAll(loadFonts);

  testWidgets('the rack adds to the server cards and replaces none', (tester) async {
    await _pump(tester, 11);
    expect(_drawing(tester).servers, hasLength(11));
    // Every server keeps its CPU, memory and disk bars.
    expect(find.byType(MetricBar), findsNWidgets(33));
    for (var i = 1; i <= 11; i++) {
      expect(find.text('node-${i.toString().padLeft(2, '0')}'), findsOneWidget);
    }
  });

  testWidgets('picking a sled brings its card to the top', (tester) async {
    await _pump(tester, 11);
    double y(String name) => tester.getTopLeft(find.text(name)).dy;
    expect(y('node-01'), lessThan(y('node-02')));
    tester.widget<DrawingView>(_rack).onPick!(6);
    await settle(tester);
    expect(y('node-07'), lessThan(y('node-01')));
    expect(find.byType(MetricBar), findsNWidgets(33));
  });

  testWidgets('more servers than a rack holds go into further racks', (tester) async {
    await _pump(tester, 30);
    expect(_drawing(tester).servers, hasLength(RackDrawing.cap));
    expect(find.text('Rack 1 of 3'), findsOneWidget);
    await tester.tap(find.byTooltip('Next rack'));
    await settle(tester);
    expect(find.text('Rack 2 of 3'), findsOneWidget);
    await tester.tap(find.byTooltip('Next rack'));
    await settle(tester);
    expect(_drawing(tester).servers, hasLength(2));
    expect(find.byType(MetricBar), findsNWidgets(90));
  });

  testWidgets('a screen reader can move through the rack', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, 3);
    final node = tester.getSemantics(_rack);
    expect(node.label, contains('Rack of 3 servers'));
    expect(node.value, startsWith('node-01, CPU 1 percent'));
    expect(node.increasedValue, 'node-02');
    handle.dispose();
  });

  for (final size in const [Size(320, 640), Size(900, 1200)]) {
    testWidgets('the overview fits ${size.width.round()} wide', (tester) async {
      await pumpScreen(tester, const OverviewScreen(), size: size);
      expect(tester.takeException(), isNull);
    });
  }
}
