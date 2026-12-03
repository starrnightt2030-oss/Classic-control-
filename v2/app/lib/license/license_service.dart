// The app's lock: a free trial code, then a paid licence code, both signed by the key
// generator (v2/keygen) for this one device and checked here offline with the public
// key the build carries (--dart-define=LICENSE_PUBKEY, from a GitHub secret). A build
// without that key has no lock (development builds and tests).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cc_license/cc_license.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/update_service.dart';
import 'native.dart';

class LicenseService extends ChangeNotifier {
  LicenseService._();
  static final instance = LicenseService._();

  static const _pubText = String.fromEnvironment('LICENSE_PUBKEY');
  static const _waDefault = String.fromEnvironment('LICENSE_WHATSAPP');
  static final configUrl = Uri.parse('https://github.com/${UpdateService.repo}/releases/download/license-config/license_config.json');

  final List<int>? publicKey = _pubText.isEmpty ? null : parsePublicKey(_pubText);

  /// the website's trial key (public half). It is trusted ONLY for trial codes of at most
  /// [trialMaxDays] days, so whoever holds its private half can never make a paid licence.
  static const _trialPubText = String.fromEnvironment('LICENSE_TRIAL_PUBKEY', defaultValue: '+fyNknztPbaGN6ZUgC9JllKsQ1OgtJyeQ0RKw4aBR90=');
  static const trialMaxDays = 5;
  static final siteUrl = Uri.parse('https://control-academy.pages.dev');
  final List<int>? trialKey = parsePublicKey(_trialPubText);

  /// a pasted code, checked against the licence key, or against the trial key for short trials
  Future<LicenseCode?> verifyCode(String text) => verifyWith(text, publicKey, trialKey);

  static Future<LicenseCode?> verifyWith(String text, List<int>? licenceKey, List<int>? trialKey) async {
    if (licenceKey != null) {
      final c = await LicenseCode.verify(text, licenceKey);
      if (c != null) return c;
    }
    if (trialKey == null) return null;
    final t = await LicenseCode.verify(text, trialKey);
    if (t == null || !t.trial || t.plan != Plan.trial || t.expiry == null) return null;
    if (t.expiry!.difference(t.issued) > const Duration(days: trialMaxDays, minutes: 5)) return null;
    return t;
  }

  /// asks the website for this device's free trial code and activates it.
  /// null when it worked, else the reason in Arabic
  Future<String?> requestTrial() async {
    if (!enabled) return null;
    try {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
      final req = await client.postUrl(siteUrl.resolve('/api/trial'));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'device': deviceText}));
      final res = await req.close().timeout(const Duration(seconds: 20));
      final text = await res.transform(utf8.decoder).join();
      client.close();
      final j = jsonDecode(text) as Map<String, dynamic>;
      if (j['ok'] != true) return (j['message'] as String?) ?? 'تعذّر الحصول على كود التجربة.';
      return activate(j['code'] as String);
    } catch (_) {
      return 'تعذّر الاتصال بالموقع. تحقق من الإنترنت، أو اطلب الكود عبر واتساب.';
    }
  }

  /// a build with a public key is locked until a valid code is entered
  bool get enabled => publicKey != null;

  Uint8List device = Uint8List(6);
  String get deviceText => formatDevice(device);
  LicenseCode? code;
  LicenseState state = LicenseState.none;
  LicenseConfig config = LicenseConfig(whatsapp: _waDefault, issued: kEpoch);
  DateTime? _maxSeen;
  bool ready = false;

  /// for tests: the clock
  @visibleForTesting
  DateTime Function() now = () => DateTime.now().toUtc();

  Timer? _timer;
  AppLifecycleListener? _life;

  bool get open => !enabled || state == LicenseState.trial || state == LicenseState.active;

  /// whole days left of the current code (null = lifetime or none)
  int? get daysLeft => code?.daysLeft(now());

  Future<void> init() async {
    if (!enabled) {
      ready = true;
      return;
    }
    device = deviceBytes(await Native.deviceId());
    final p = await SharedPreferences.getInstance();
    final cfgText = p.getString('cc.lic.config');
    if (cfgText != null) config = await LicenseConfig.verify(cfgText, publicKey!) ?? config;
    final saved = p.getString('cc.lic.code');
    if (saved != null) {
      final c = await verifyCode(saved);
      if (c != null && c.forDevice(device)) code = c;
    }
    final m1 = p.getInt('cc.lic.seen');
    final m2 = await _readSeenFile();
    final m = [if (m1 != null) m1, if (m2 != null) m2].fold<int?>(null, (a, b) => a == null || b > a ? b : a);
    _maxSeen = m == null ? null : fromMinutes(m);
    await check();
    ready = true;
    notifyListeners();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => check());
    _life = AppLifecycleListener(onResume: check);
    unawaited(refreshConfig());
  }

  /// decide again (the clock moved, or the app came back to the front)
  Future<void> check() async {
    if (!enabled) return;
    final t = now();
    final s = decide(code, device, t, _maxSeen);
    // the latest time seen only moves forward, and not while the clock is set back
    if (s != LicenseState.clock && (_maxSeen == null || t.isAfter(_maxSeen!))) {
      _maxSeen = t;
      final p = await SharedPreferences.getInstance();
      await p.setInt('cc.lic.seen', toMinutes(t));
      await _writeSeenFile(toMinutes(t));
    }
    if (s != state) {
      state = s;
      notifyListeners();
    }
  }

  /// checks a pasted code: null when it worked, else the reason in Arabic
  Future<String?> activate(String text) async {
    if (!enabled) return null;
    final c = await verifyCode(text);
    if (c == null) return 'الكود غير صحيح. انسخ الكود كما وصلك كاملًا ثم الصقه هنا.';
    if (!c.forDevice(device)) return 'هذا الكود لجهاز آخر (${c.deviceText}). رقم جهازك هو $deviceText.';
    final t = now();
    if (c.expiry != null && !t.isBefore(c.expiry!)) return 'هذا الكود انتهت مدته. اطلب كودًا جديدًا.';
    final old = code;
    code = old == null || !old.forDevice(device) ? c : _newer(old, c);
    final p = await SharedPreferences.getInstance();
    await p.setString('cc.lic.code', code == c ? text.trim() : (p.getString('cc.lic.code') ?? text.trim()));
    await check();
    notifyListeners();
    return code == c ? null : 'لديك بالفعل ترخيص أطول من هذا الكود، فبقي كما هو.';
  }

  /// a code sent later replaces the one stored, unless the stored one lasts longer
  LicenseCode _newer(LicenseCode old, LicenseCode c) {
    final keep = better(old, c);
    // a paid code always replaces a trial
    if (old.trial && !c.trial) return c;
    return identical(keep, old) ? old : c;
  }

  /// the price, payment numbers and WhatsApp number, published by the key generator
  Future<void> refreshConfig() async {
    if (!enabled) return;
    try {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      final req = await client.getUrl(configUrl);
      final res = await req.close();
      if (res.statusCode != 200) {
        client.close();
        return;
      }
      final text = await res.transform(const SystemEncoding().decoder).join();
      client.close();
      final c = await LicenseConfig.verify(text, publicKey!);
      if (c == null || c.issued.isBefore(config.issued)) return;
      config = c;
      final p = await SharedPreferences.getInstance();
      await p.setString('cc.lic.config', text);
      notifyListeners();
    } catch (_) {}
  }

  String whatsappUrl(String message) => 'https://wa.me/${config.whatsapp.replaceAll(RegExp(r'\D'), '')}?text=${Uri.encodeComponent(message)}';

  // a second copy of the latest time seen, outside the settings file
  Future<File?> _seenFile() async {
    try {
      final d = await getApplicationSupportDirectory();
      return File('${d.path}${Platform.pathSeparator}.ccs');
    } catch (_) {
      return null;
    }
  }

  Future<int?> _readSeenFile() async {
    try {
      final f = await _seenFile();
      if (f == null || !f.existsSync()) return null;
      return int.tryParse(f.readAsStringSync().trim());
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeSeenFile(int m) async {
    try {
      final f = await _seenFile();
      f?.writeAsStringSync('$m');
    } catch (_) {}
  }

  @override
  void dispose() {
    _timer?.cancel();
    _life?.dispose();
    super.dispose();
  }
}
