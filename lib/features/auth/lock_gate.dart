import 'package:flutter/material.dart';

import '../../core/security/app_lock.dart';
import 'lock_screen.dart';

/// Puts the lock screen over [child] while [locked].
///
/// Covering it isn't enough: a text field or terminal underneath would keep
/// the keyboard focus, and a screen reader would still read the screen. So
/// both are shut out of [child] until it is unlocked.
class LockGate extends StatelessWidget {
  const LockGate({super.key, required this.locked, required this.onUnlocked, required this.child, this.auth});

  final bool locked;
  final VoidCallback onUnlocked;
  final Widget child;
  final AppLockAuth? auth;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        ExcludeSemantics(
          excluding: locked,
          child: ExcludeFocus(
            excluding: locked,
            child: IgnorePointer(ignoring: locked, child: child),
          ),
        ),
        if (locked)
          Positioned.fill(
            child: LockScreen(onUnlocked: onUnlocked, auth: auth),
          ),
      ],
    );
  }
}

/// Measures how long the app was away, for the app lock.
///
/// The phone's clock can be set back meanwhile, and the other clock Dart has
/// stands still while the phone sleeps. The longer of the two counts, and a
/// clock that went backwards counts as a long time.
class AwayTimer {
  AwayTimer({DateTime Function()? now, Stopwatch? watch}) : _now = now ?? DateTime.now, _watch = watch ?? Stopwatch();

  final DateTime Function() _now;
  final Stopwatch _watch;
  DateTime? _since;

  bool get running => _since != null;

  /// The app left the screen. Only the first call counts until [stop].
  void start() {
    if (_since != null) return;
    _since = _now();
    _watch
      ..reset()
      ..start();
  }

  /// The app is back. Returns how long it was away.
  Duration stop() {
    final since = _since;
    if (since == null) return Duration.zero;
    _since = null;
    _watch.stop();
    final wall = _now().difference(since);
    if (wall.isNegative) return const Duration(days: 1);
    return wall > _watch.elapsed ? wall : _watch.elapsed;
  }
}
