import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/app.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/features/auth/lock_screen.dart';
import 'package:komodo_hub/state/settings.dart';

import '../support/harness.dart';

/// The app lock over the whole app, with no way to unlock it here.
void main() {
  setUpAll(loadFonts);

  Future<void> pumpApp(WidgetTester tester, {int lockAfter = 0}) async {
    tester.view.physicalSize = const Size(412, 915) * 2.625;
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final vault = Vault(MemoryKeyValueStore());
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          vaultProvider.overrideWithValue(vault),
          initialSettingsProvider.overrideWithValue(AppSettings(lockAfterSeconds: lockAfter)),
        ],
        child: const KomodoHubApp(),
      ),
    );
    await settle(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(KomodoHubApp)));
    await container.read(settingsProvider.notifier).update((s) => s.copyWith(appLock: true));
    await settle(tester);
  }

  void go(WidgetTester tester, List<AppLifecycleState> states) {
    for (final s in states) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  /// Everything a screen reader finds, from the top of the tree.
  String readable(WidgetTester tester) {
    final out = StringBuffer();
    bool visit(SemanticsNode n) {
      out.writeln(n.label);
      n.visitChildren(visit);
      return true;
    }

    visit(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
    return '$out';
  }

  const away = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
  const back = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

  testWidgets('nothing typed or read reaches the screen under the lock', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpApp(tester);
    for (final step in ['Get started', 'Komodo']) {
      await tester.tap(find.text(step));
      await settle(tester);
    }
    final address = find.byType(EditableText).first;
    await tester.tap(address);
    await settle(tester);
    final field = tester.widget<EditableText>(address);
    expect(field.focusNode.hasFocus, isTrue);
    expect(readable(tester), contains('Komodo Core address'));

    go(tester, [...away, ...back]);
    await settle(tester);
    expect(find.byType(LockScreen), findsOneWidget);
    expect(field.focusNode.hasFocus, isFalse, reason: 'a keyboard would still type into it');
    expect(readable(tester), isNot(contains('Komodo Core address')), reason: 'a screen reader would read it');
    expect(readable(tester), contains('Rack Hub is locked'));
    semantics.dispose();
  });

  testWidgets('back leaves the app while it is locked', (tester) async {
    await pumpApp(tester);
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    go(tester, [...away, ...back]);
    await settle(tester);
    await tester.binding.handlePopRoute();
    expect(calls, contains('SystemNavigator.pop'));
    expect(find.byType(LockScreen), findsOneWidget);
  });

  testWidgets('a prompt that only covers the app does not lock it', (tester) async {
    await pumpApp(tester);
    go(tester, const [AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await settle(tester);
    expect(find.byType(LockScreen), findsNothing);
  });
}
