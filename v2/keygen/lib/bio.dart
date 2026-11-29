// Opening the generator with the fingerprint / face / Windows Hello instead of typing
// the PIN. The signing key stays sealed with the PIN; turning this on keeps the PIN in
// the system's protected store (Android Keystore, Windows Credential Locker), and a
// successful check of the owner reads it back to open the key.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

class Bio {
  Bio._();
  static final _auth = LocalAuthentication();
  static const _store = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  static const _key = 'cc_keygen_pin';

  /// the device can check its owner (fingerprint, face, or Windows Hello)
  static Future<bool> available() async {
    if (!(Platform.isAndroid || Platform.isWindows || Platform.isIOS)) return false;
    try {
      return await _auth.isDeviceSupported() && (Platform.isWindows || await _auth.canCheckBiometrics);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> enabled() async {
    try {
      return (await _store.read(key: _key)) != null;
    } catch (_) {
      return false;
    }
  }

  static Future<void> enable(String pin) => _store.write(key: _key, value: pin);

  static Future<void> disable() async {
    try {
      await _store.delete(key: _key);
    } catch (_) {}
  }

  /// asks for the fingerprint; the PIN if it was the owner, null otherwise
  static Future<String?> unlock() async {
    try {
      final ok = await _auth.authenticate(
        localizedReason: 'افتح مولّد الأكواد',
        options: const AuthenticationOptions(stickyAuth: true, biometricOnly: false),
      );
      if (!ok) return null;
      return await _store.read(key: _key);
    } on PlatformException {
      return null;
    }
  }
}
