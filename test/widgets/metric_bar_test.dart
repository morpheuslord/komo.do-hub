import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/ui/theme/theme.dart';
import 'package:komodo_hub/ui/theme/tokens.dart';
import 'package:komodo_hub/ui/widgets/surfaces.dart';

/// The fill of a usage bar must be as wide as its figure, not the whole track.
void main() {
  Future<void> pumpBar(WidgetTester tester, double percent) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.light),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: MetricBar(label: 'CPU', percent: percent, metric: Metric.cpu),
            ),
          ),
        ),
      ),
    );
    // Let the fill's grow-in animation finish.
    await tester.pumpAndSettle();
  }

  for (final percent in [30.0, 80.0]) {
    testWidgets('fill is $percent% of the track', (tester) async {
      await pumpBar(tester, percent);
      final track = tester.getSize(find.byKey(MetricBar.trackKey));
      final fill = tester.getSize(find.byKey(MetricBar.fillKey));
      expect(fill.width, moreOrLessEquals(track.width * percent / 100, epsilon: 0.5));
      expect(fill.height, moreOrLessEquals(track.height, epsilon: 0.01));
      expect(tester.getTopLeft(find.byKey(MetricBar.fillKey)).dx, tester.getTopLeft(find.byKey(MetricBar.trackKey)).dx);
    });
  }
}
