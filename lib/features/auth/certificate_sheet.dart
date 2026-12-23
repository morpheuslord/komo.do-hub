import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/transport.dart';
import '../../core/util/format.dart';
import '../../state/actions.dart';
import '../../state/session.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';

/// Shows a certificate Android doesn't trust and asks whether to pin it.
/// Returns its fingerprint when the person chooses to trust it.
Future<String?> showCertificateSheet(BuildContext context, CertificateInfo cert, {required String host}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) {
      final p = context.palette;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Space.x5, 0, Space.x5, Space.x5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Ic.shieldAlert, color: p.tones.warning, size: 22),
                const SizedBox(width: Space.x2),
                Expanded(child: Text('Trust this certificate?', style: context.text.titleLarge)),
              ],
            ),
            const SizedBox(height: Space.x3),
            Text(
              "Android doesn't trust the certificate $host sent. This is normal for a self-signed "
              'certificate. Compare the fingerprint with the one on your server before you trust it. '
              'The app will then accept only this certificate for this server.',
              style: context.text.bodyMedium!.copyWith(color: p.textSecondary),
            ),
            const SizedBox(height: Space.x4),
            Container(
              padding: const EdgeInsets.all(Space.x3),
              decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: Radii.controlAll),
              child: SelectableText(cert.displayFingerprint, style: mono(context, size: 12.5)),
            ),
            const SizedBox(height: Space.x3),
            _line(context, 'Subject', cert.subject),
            _line(context, 'Issuer', cert.issuer),
            _line(context, 'Valid until', Fmt.dateTime(cert.validUntil.millisecondsSinceEpoch)),
            if (cert.isExpired) ...[
              const SizedBox(height: Space.x2),
              InlineNotice('This certificate has expired', tone: NoticeTone.danger),
            ],
            const SizedBox(height: Space.x5),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(cert.sha256),
              child: const Text('Trust this certificate'),
            ),
            const SizedBox(height: Space.x2),
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text("Don't trust")),
          ],
        ),
      );
    },
  );
}

Widget _line(BuildContext context, String label, String value) {
  return Padding(
    padding: const EdgeInsets.only(top: Space.x2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 88, child: Text(label, style: context.text.bodySmall)),
        Expanded(child: Text(value, style: mono(context, size: 12))),
      ],
    ),
  );
}

/// Reads the certificate of the open session's server and pins it if the
/// person trusts it.
Future<void> reviewCertificateForActiveServer(BuildContext context, WidgetRef ref) async {
  final profile = ref.read(activeProfileProvider);
  if (profile == null) return;
  final uri = profile.address;
  try {
    final cert = await probeCertificate(uri.host, uri.hasPort ? uri.port : 443);
    if (!context.mounted) return;
    final pin = await showCertificateSheet(context, cert, host: uri.host);
    if (pin == null) return;
    await ref.read(sessionProvider.notifier).updateProfile(profile.copyWith(pinnedCertSha256: pin));
  } catch (e) {
    showError(e);
  }
}
