import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/links.dart';
import 'package:komodo_hub/features/settings/settings_screen.dart';
import 'package:komodo_hub/features/shell/welcome_screen.dart';

import '../support/harness.dart';

void main() {
  setUpAll(loadFonts);

  // Google Play asks for the policy inside the app, also before signing in.
  final screens = <String, Widget>{'welcome screen': const WelcomeScreen(), 'settings': const SettingsScreen()};
  for (final entry in screens.entries) {
    testWidgets('the ${entry.key} opens the privacy policy', (tester) async {
      final opened = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(Links.channel, (call) async {
        opened.add((call.arguments as Map)['url']);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(Links.channel, null));

      await pumpScreen(tester, entry.value);
      final link = find.text('Privacy policy');
      await tester.scrollUntilVisible(link, 300, scrollable: find.byType(Scrollable).first);
      await settle(tester);
      await tester.tap(link);
      await settle(tester);

      expect(opened, [Links.privacyPolicy]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }
}
