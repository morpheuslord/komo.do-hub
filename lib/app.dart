import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/security/privacy.dart';
import 'features/auth/lock_screen.dart';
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
  DateTime? _backgroundedAt;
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
        final away = _backgroundedAt == null ? Duration.zero : DateTime.now().difference(_backgroundedAt!);
        if (settings.appLock && away.inSeconds >= settings.lockAfterSeconds) {
          setState(() => _locked = true);
        }
        _backgroundedAt = null;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _backgroundedAt ??= DateTime.now();
        foreground.set(false);
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    final mode = ref.watch(settingsProvider.select((s) => s.themeMode));
    ref.listen(settingsProvider.select((s) => s.screenPrivacy), (_, secure) => unawaited(ScreenPrivacy.set(secure)));

    return MaterialApp.router(
      title: 'Komodo Hub',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Palette.light),
      darkTheme: buildTheme(Palette.dark),
      themeMode: mode,
      routerConfig: router,
      scaffoldMessengerKey: messengerKey,
      builder: (context, child) {
        return Stack(
          children: [
            ?child,
            if (_locked) Positioned.fill(child: LockScreen(onUnlocked: () => setState(() => _locked = false))),
          ],
        );
      },
    );
  }
}
