import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'app.dart';
import 'core/security/privacy.dart';
import 'core/storage/vault.dart';
import 'state/settings.dart';

Future<void> main() async {
  // Without this, the six icon weights the app doesn't draw are bundled whole.
  LucideIcons.forceCompileTimeTreeShaking();
  WidgetsFlutterBinding.ensureInitialized();
  // Draw behind the system bars; screens apply the insets.
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));

  // Shown with the packages' own under Settings, licences.
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Portainer and Docker API descriptions',
    ], await rootBundle.loadString('assets/api/NOTICE.txt'));
  });

  final vault = Vault(SecureKeyValueStore());
  final settings = AppSettings.fromJson(await vault.settings());
  await ScreenPrivacy.set(settings.screenPrivacy);

  runApp(
    ProviderScope(
      // Errors are shown with a retry button; never retry on their own.
      retry: (_, _) => null,
      overrides: [vaultProvider.overrideWithValue(vault), initialSettingsProvider.overrideWithValue(settings)],
      child: const KomodoHubApp(),
    ),
  );
}
