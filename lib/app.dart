import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/security/privacy.dart';
import 'features/auth/lock_gate.dart';
import 'router.dart';
import 'state/actions.dart';
import 'state/data.dart';
import 'state/settings.dart';
import 'ui/theme/theme.dart';

class KomodoHubApp extends ConsumerStatefulWidget {
  const KomodoHubApp({super.key});

  @override
  ConsumerState<KomodoHubApp> createState() => _KomodoHubAppState();
}

class _KomodoHubAppState extends ConsumerState<KomodoHubApp> with WidgetsBindingObserver {
  final _away = AwayTimer();
  late bool _locked = ref.read(settingsProvider).appLock;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = ref.read(foregroundProvider.notifier);
    switch (state) {
      case AppLifecycleState.resumed:
        foreground.set(true);
        final settings = ref.read(settingsProvider);
        final left = _away.running;
        final away = _away.stop();
        if (settings.appLock && left && away.inSeconds >= settings.lockAfterSeconds) {
          setState(() => _locked = true);
        }
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        // The unlock prompt itself can cover the app. That isn't leaving it.
        if (!_locked) _away.start();
        foreground.set(false);
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// While locked, back leaves the app instead of the screen underneath.
  /// This observer registers before the router's, so it is asked first.
  @override
  Future<bool> didPopRoute() async {
    if (!_locked) return false;
    unawaited(SystemNavigator.pop());
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    final mode = ref.watch(settingsProvider.select((s) => s.themeMode));
    ref.listen(settingsProvider.select((s) => s.screenPrivacy), (_, secure) => unawaited(ScreenPrivacy.set(secure)));

    return MaterialApp.router(
      title: 'Rack Hub',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Palette.light),
      darkTheme: buildTheme(Palette.dark),
      themeMode: mode,
      routerConfig: router,
      scaffoldMessengerKey: messengerKey,
      builder: (context, child) {
        return LockGate(
          locked: _locked,
          onUnlocked: () => setState(() => _locked = false),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
