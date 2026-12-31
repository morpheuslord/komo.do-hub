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

/// What the person decided about a certificate: the fingerprint to pin, or
/// null for one Android trusts by itself.
typedef CertificateDecision = ({String? pin});

/// Shows the certificate a server sent and asks whether to trust it. With
/// [pinned], another one was trusted for this server before.
///
/// Returns null when the person doesn't.
Future<CertificateDecision?> showCertificateSheet(
  BuildContext context,
  CertificateInfo cert, {
  required String host,
  String? pinned,
}) {
  final changed = pinned != null && pinned.toLowerCase() != cert.sha256;
  return showModalBottomSheet<CertificateDecision>(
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
                Icon(Ic.shieldAlert, color: changed ? p.tones.danger : p.tones.warning, size: 22),
                const SizedBox(width: Space.x2),
                Expanded(
                  child: Text(
                    changed ? 'The certificate changed' : 'Trust this certificate?',
                    style: context.text.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.x3),
            Text(
              changed
                  ? '$host sent another certificate than the one you trusted. If you didn’t change it on your '
                        'server, someone may be intercepting the connection: don’t trust it. If you did, compare '
                        'the fingerprint with the new one on your server first.'
                  : "Android doesn't trust the certificate $host sent. This is normal for a self-signed "
                        'certificate. Compare the fingerprint with the one on your server before you trust it.',
              style: context.text.bodyMedium!.copyWith(color: p.textSecondary),
            ),
            const SizedBox(height: Space.x2),
            Text(
              cert.trusted
                  ? 'Android trusts this certificate, so the app will check this server like any website from now on.'
                  : 'The app will then accept only this certificate for this server.',
              style: context.text.bodyMedium!.copyWith(color: p.textSecondary),
            ),
            const SizedBox(height: Space.x4),
            Container(
              padding: const EdgeInsets.all(Space.x3),
              decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: Radii.controlAll),
              child: SelectableText(cert.displayFingerprint, style: mono(context, size: 12.5)),
            ),
            const SizedBox(height: Space.x3),
            if (changed)
              _line(context, 'Trusted so far', '${pinned.substring(0, pinned.length.clamp(0, 16)).toUpperCase()}…'),
            _line(context, 'Subject', cert.subject),
            _line(context, 'Issuer', cert.issuer),
            _line(context, 'Valid until', Fmt.dateTime(cert.validUntil.millisecondsSinceEpoch)),
            if (cert.isExpired) ...[
              const SizedBox(height: Space.x2),
              InlineNotice('This certificate has expired', tone: NoticeTone.danger),
            ],
            const SizedBox(height: Space.x5),
            FilledButton(
              onPressed: () => Navigator.of(context).pop((pin: cert.trusted ? null : cert.sha256)),
              child: Text(changed ? 'Trust the new certificate' : 'Trust this certificate'),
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
    final decision = await showCertificateSheet(context, cert, host: uri.host, pinned: profile.pinnedCertSha256);
    if (decision == null) return;
    await ref
        .read(sessionProvider.notifier)
        .updateProfile(profile.copyWith(pinnedCertSha256: decision.pin, clearPin: decision.pin == null));
  } catch (e) {
    showError(e);
  }
}
