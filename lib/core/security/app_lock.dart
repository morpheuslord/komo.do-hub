import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

/// Unlocks the app with the fingerprint, face or the device's screen lock.
class AppLockAuth {
  AppLockAuth([LocalAuthentication? auth]) : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  /// Whether the device has a screen lock or biometrics to ask for.
  Future<bool> available() async {
    try {
      return await _auth.isDeviceSupported();
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> unlock({String reason = 'Unlock Komodo Hub'}) async {
    try {
      return await _auth.authenticate(localizedReason: reason, biometricOnly: false, persistAcrossBackgrounding: true);
    } on LocalAuthException {
      return false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
