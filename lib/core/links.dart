import 'package:flutter/services.dart';

/// Web pages the app points to. They open in the phone's browser, never
/// inside the app.
abstract final class Links {
  static const privacyPolicy = 'https://morpheuslord.github.io/rack-hub/privacy/';

  static const channel = MethodChannel('rack_hub/links');

  /// Opens [url] in the browser. False when the phone has none.
  static Future<bool> open(String url) async {
    try {
      return await channel.invokeMethod<bool>('open', {'url': url}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
