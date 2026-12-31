import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/features/auth/lock_gate.dart';

class _Watch extends Fake implements Stopwatch {
  @override
  Duration elapsed = Duration.zero;
  @override
  void reset() {}
  @override
  void start() {}
  @override
  void stop() {}
}

void main() {
  test('the longer of two clocks says how long the app was away', () {
    var now = DateTime(2026, 1, 1, 12);
    final watch = _Watch();
    final away = AwayTimer(now: () => now, watch: watch);
    expect(away.stop(), Duration.zero);

    away.start();
    now = now.add(const Duration(minutes: 3));
    away.start();
    expect(away.running, isTrue);
    expect(away.stop(), const Duration(minutes: 3));

    // The clock was set back to hide ten minutes.
    away.start();
    watch.elapsed = const Duration(minutes: 10);
    expect(away.stop(), const Duration(minutes: 10));

    away.start();
    now = now.subtract(const Duration(minutes: 1));
    expect(away.stop(), greaterThan(const Duration(hours: 1)));
    expect(away.running, isFalse);
  });
}
