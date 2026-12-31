import 'package:flutter/services.dart';

/// Copies secrets, so that they don't stay on the clipboard for long.
abstract final class SecretClipboard {
  static const channel = MethodChannel('rack_hub/clipboard');

  /// Copies [text] marked as sensitive, which keeps Android 13 and later
  /// from showing it in the preview. With [clearAfter] it is taken off the
  /// clipboard again, unless something else was copied since. Android lets
  /// an app look only while it is on screen, so when the time comes in the
  /// background it is cleared on return.
  static Future<void> copy(String text, {Duration? clearAfter}) async {
    try {
      await channel.invokeMethod<void>('copySecret', {'text': text, 'clearAfterMs': clearAfter?.inMilliseconds});
    } on MissingPluginException {
      await Clipboard.setData(ClipboardData(text: text));
    }
  }
}
