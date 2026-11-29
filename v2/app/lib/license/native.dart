// What the licence needs from the platform: a stable id for this device and a way to
// open a link (WhatsApp). Android answers through the channel added to MainActivity by
// tool/patch_platforms.py; Windows through the registry and the shell. No plugins.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Native {
  Native._();
  static const _ch = MethodChannel('cc/native');

  /// the raw id of this device: Android ID (per device and signing key), Windows
  /// MachineGuid; elsewhere (tests, other desktops) a random id kept in the settings
  static Future<String> deviceId() async {
    try {
      if (Platform.isAndroid) {
        final id = await _ch.invokeMethod<String>('androidId');
        if (id != null && id.isNotEmpty) return 'a:$id';
      }
      if (Platform.isWindows) {
        final r = await Process.run('reg', ['query', r'HKLM\SOFTWARE\Microsoft\Cryptography', '/v', 'MachineGuid', '/reg:64']);
        final m = RegExp(r'MachineGuid\s+REG_SZ\s+([0-9a-fA-F\-]+)').firstMatch('${r.stdout}');
        if (m != null) return 'w:${m.group(1)!.toLowerCase()}';
      }
    } catch (_) {}
    final p = await SharedPreferences.getInstance();
    var id = p.getString('cc.lic.fallbackId');
    if (id == null) {
      final r = math.Random.secure();
      id = 'x:${List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
      await p.setString('cc.lic.fallbackId', id);
    }
    return id;
  }

  static Future<bool> openUrl(String url) async {
    try {
      if (Platform.isAndroid) return await _ch.invokeMethod<bool>('openUrl', {'url': url}) ?? false;
      if (Platform.isWindows) {
        await Process.run('rundll32', ['url.dll,FileProtocolHandler', url]);
        return true;
      }
      if (Platform.isLinux) {
        await Process.run('xdg-open', [url]);
        return true;
      }
      if (Platform.isMacOS) {
        await Process.run('open', [url]);
        return true;
      }
    } catch (_) {}
    return false;
  }
}
