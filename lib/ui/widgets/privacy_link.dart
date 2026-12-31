import 'package:flutter/material.dart';

import '../../core/links.dart';
import 'surfaces.dart';

/// Opens the privacy policy in the browser. On a phone without one, copies
/// its address instead.
Future<void> openPrivacyPolicy(BuildContext context) async {
  final opened = await Links.open(Links.privacyPolicy);
  if (opened || !context.mounted) return;
  await copyToClipboard(context, Links.privacyPolicy, what: 'Privacy policy address');
}
