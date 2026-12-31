import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/transport.dart';
import 'package:komodo_hub/features/auth/certificate_sheet.dart';
import 'package:komodo_hub/ui/theme/theme.dart';

void main() {
  CertificateInfo cert({bool trusted = false}) => CertificateInfo(
    sha256: 'ab' * 32,
    subject: '/CN=core',
    issuer: '/CN=core',
    validFrom: DateTime(2026),
    validUntil: DateTime(2100),
    trusted: trusted,
  );

  Future<List<CertificateDecision?>> open(WidgetTester tester, CertificateInfo cert, {String? pinned}) async {
    final got = <CertificateDecision?>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.dark),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => got.add(await showCertificateSheet(context, cert, host: 'core.lan', pinned: pinned)),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return got;
  }

  testWidgets('a first certificate can be pinned', (tester) async {
    final got = await open(tester, cert());
    expect(find.textContaining('normal for a self-signed'), findsOneWidget);
    await tester.ensureVisible(find.text('Trust this certificate'));
    await tester.tap(find.text('Trust this certificate'));
    await tester.pumpAndSettle();
    expect(got, [(pin: 'ab' * 32)]);
  });

  testWidgets('a changed certificate is a warning, not a routine', (tester) async {
    final got = await open(tester, cert(), pinned: 'cd' * 32);
    expect(find.text('The certificate changed'), findsOneWidget);
    expect(find.textContaining('normal for a self-signed'), findsNothing);
    expect(find.textContaining('intercepting'), findsOneWidget);
    await tester.ensureVisible(find.text("Don't trust"));
    await tester.tap(find.text("Don't trust"));
    await tester.pumpAndSettle();
    expect(got, [null]);
  });

  testWidgets('one Android trusts drops the pin', (tester) async {
    final got = await open(tester, cert(trusted: true), pinned: 'cd' * 32);
    await tester.ensureVisible(find.text('Trust the new certificate'));
    await tester.tap(find.text('Trust the new certificate'));
    await tester.pumpAndSettle();
    expect(got, [(pin: null)]);
  });
}
