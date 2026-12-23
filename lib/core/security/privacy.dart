import 'package:flutter/services.dart';

/// Hides the app in the recent apps view and blocks screenshots and screen
/// recording (Android's FLAG_SECURE).
abstract final class ScreenPrivacy {
  static const _channel = MethodChannel('komodo_hub/privacy');

  static Future<void> set(bool secure) async {
    try {
      await _channel.invokeMethod<void>('setSecure', {'secure': secure});
    } on MissingPluginException {
      // Tests and platforms without the channel.
    } on PlatformException {
      // Keep the current window flags.
    }
  }
}
