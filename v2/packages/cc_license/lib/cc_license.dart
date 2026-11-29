/// Activation codes for Control Academy.
///
/// The key generator holds an Ed25519 private key and signs short binary codes
/// bound to one device; the app holds only the public key and checks the
/// signature offline. Nobody can make a valid code without the private key, even
/// after taking the app apart.
///
/// Code (base64url, prefix `CC1-`):
///   [0] version 1 · [1] kind (1 trial · 2 licence) · [2] plan (see [Plan])
///   [3..8] device: 6 bytes of SHA-256 of the device id
///   [9..12] issued · [13..16] expiry: minutes since 2025-01-01 UTC (expiry 0 = never)
///   [17..80] Ed25519 signature of bytes 0..16
///
/// The payment settings ([LicenseConfig]) travel the same way: a JSON payload and
/// its signature, so nobody can change the phone number the app shows.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as h;
import 'package:cryptography/cryptography.dart';

final _ed = Ed25519();
final DateTime kEpoch = DateTime.utc(2025, 1, 1);

int toMinutes(DateTime t) => t.toUtc().difference(kEpoch).inMinutes;
DateTime fromMinutes(int m) => kEpoch.add(Duration(minutes: m));

// ------------------------------------------------------------------ plans
enum Plan {
  trial(0, 'تجربة مجانية', 0),
  m3(1, '3 شهور', 3),
  m6(2, '6 شهور', 6),
  y1(3, 'سنة', 12),
  life(4, 'مدى الحياة', 0);

  final int id, months;
  final String nameAr;
  const Plan(this.id, this.nameAr, this.months);

  static Plan? byId(int id) => Plan.values.where((p) => p.id == id).firstOrNull;
  static Plan? byName(String n) => Plan.values.where((p) => p.name == n).firstOrNull;

  /// the paid plans, in the order the app shows them
  static const paid = [m3, m6, y1, life];
}

/// [from] plus [months] calendar months (clamped to the month's last day)
DateTime addMonths(DateTime from, int months) {
  final y = from.year + (from.month - 1 + months) ~/ 12;
  final m = (from.month - 1 + months) % 12 + 1;
  final last = DateTime.utc(y, m + 1, 0).day;
  return DateTime.utc(y, m, math.min(from.day, last), from.hour, from.minute);
}

// ------------------------------------------------------------------ device code
const _b32 = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'; // no 0 O 1 I

/// 6 bytes that stand for one device
Uint8List deviceBytes(String rawId) => Uint8List.fromList(h.sha256.convert(utf8.encode('cc-device-v1|$rawId')).bytes.sublist(0, 6));

/// the device as the student sends it: XXXXX-XXXXX
String formatDevice(List<int> b) {
  var v = BigInt.zero;
  for (final x in b) {
    v = (v << 8) | BigInt.from(x);
  }
  v = v << 2; // 48 bits → 50 bits = 10 characters
  final out = StringBuffer();
  for (var i = 9; i >= 0; i--) {
    out.write(_b32[((v >> (i * 5)) & BigInt.from(31)).toInt()]);
  }
  final s = out.toString();
  return '${s.substring(0, 5)}-${s.substring(5)}';
}

/// back to the 6 bytes; null if it is not a device code (case, spaces and dashes ignored)
Uint8List? parseDevice(String s) {
  final t = s.toUpperCase().replaceAll(RegExp(r'[\s\-_]'), '');
  if (t.length != 10) return null;
  var v = BigInt.zero;
  for (final c in t.split('')) {
    final i = _b32.indexOf(c);
    if (i < 0) return null;
    v = (v << 5) | BigInt.from(i);
  }
  v = v >> 2;
  final out = Uint8List(6);
  for (var i = 5; i >= 0; i--) {
    out[i] = (v & BigInt.from(255)).toInt();
    v = v >> 8;
  }
  return out;
}

/// finds a device code inside a pasted WhatsApp message
String? findDevice(String text) {
  for (final m in RegExp(r'[2-9A-HJ-NP-Za-hj-np-z]{5}-[2-9A-HJ-NP-Za-hj-np-z]{5}').allMatches(text)) {
    final b = parseDevice(m.group(0)!);
    if (b != null) return formatDevice(b);
  }
  return null;
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// ------------------------------------------------------------------ licence code
class LicenseCode {
  final bool trial;
  final Plan plan;
  final Uint8List device;
  final DateTime issued;

  /// null = never ends (lifetime)
  final DateTime? expiry;
  const LicenseCode({required this.trial, required this.plan, required this.device, required this.issued, this.expiry});

  bool forDevice(List<int> d) => _same(device, d);
  String get deviceText => formatDevice(device);

  /// whole days left at [now] (0 on the last day, negative after it); null = lifetime
  int? daysLeft(DateTime now) => expiry == null ? null : (expiry!.difference(now).inMinutes / 1440).ceil();

  Uint8List payload() {
    final b = ByteData(17);
    b.setUint8(0, 1);
    b.setUint8(1, trial ? 1 : 2);
    b.setUint8(2, plan.id);
    for (var i = 0; i < 6; i++) {
      b.setUint8(3 + i, device[i]);
    }
    b.setUint32(9, toMinutes(issued));
    b.setUint32(13, expiry == null ? 0 : toMinutes(expiry!));
    return b.buffer.asUint8List();
  }

  static LicenseCode? _fromPayload(Uint8List p) {
    if (p.length != 17 || p[0] != 1 || (p[1] != 1 && p[1] != 2)) return null;
    final plan = Plan.byId(p[2]);
    if (plan == null) return null;
    final b = ByteData.sublistView(p);
    final exp = b.getUint32(13);
    return LicenseCode(
        trial: p[1] == 1,
        plan: plan,
        device: Uint8List.fromList(p.sublist(3, 9)),
        issued: fromMinutes(b.getUint32(9)),
        expiry: exp == 0 ? null : fromMinutes(exp));
  }

  /// the code text to send (only the generator can sign)
  Future<String> sign(LicenseSigner s) async {
    final p = payload();
    final sig = await s.sign(p);
    return 'CC1-${base64Url.encode([...p, ...sig]).replaceAll('=', '')}';
  }

  /// reads and checks a pasted code: the signature against [publicKey]; null if not valid
  static Future<LicenseCode?> verify(String text, List<int> publicKey) async {
    final m = RegExp(r'CC1-([A-Za-z0-9_\-]{100,120})').firstMatch(text.replaceAll(RegExp(r'\s'), ''));
    if (m == null) return null;
    final Uint8List raw;
    try {
      var s = m.group(1)!;
      s = s.padRight((s.length + 3) ~/ 4 * 4, '=');
      raw = base64Url.decode(s);
    } catch (_) {
      return null;
    }
    if (raw.length != 81) return null;
    final p = raw.sublist(0, 17), sig = raw.sublist(17);
    final ok = await _ed.verify(p, signature: Signature(sig, publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519)));
    return ok ? _fromPayload(Uint8List.fromList(p)) : null;
  }
}

// ------------------------------------------------------------------ keys
/// the generator's key: an Ed25519 seed (32 bytes)
class LicenseSigner {
  final SimpleKeyPair _kp;
  final List<int> seed, publicKey;
  LicenseSigner._(this._kp, this.seed, this.publicKey);

  static Future<LicenseSigner> fromSeed(List<int> seed) async {
    final kp = await _ed.newKeyPairFromSeed(seed);
    final pub = await kp.extractPublicKey();
    return LicenseSigner._(kp, List.unmodifiable(seed), List.unmodifiable(pub.bytes));
  }

  static Future<LicenseSigner> create() async {
    final r = math.Random.secure();
    return fromSeed(List.generate(32, (_) => r.nextInt(256)));
  }

  String get publicKeyText => base64.encode(publicKey);

  Future<List<int>> sign(List<int> data) async => (await _ed.sign(data, keyPair: _kp)).bytes;

  /// the seed sealed with a password (PBKDF2-SHA256 + AES-256-GCM), for a backup file
  Future<String> seal(String password) async {
    final r = math.Random.secure();
    final salt = List.generate(16, (_) => r.nextInt(256));
    final key = await _kdf.deriveKeyFromPassword(password: password, nonce: salt);
    final box = await AesGcm.with256bits().encrypt(seed, secretKey: key);
    return jsonEncode({'v': 1, 'salt': base64.encode(salt), 'nonce': base64.encode(box.nonce), 'ct': base64.encode(box.cipherText), 'mac': base64.encode(box.mac.bytes)});
  }

  /// null if the password is wrong or the text is not a sealed key
  static Future<LicenseSigner?> unseal(String sealed, String password) async {
    try {
      final j = jsonDecode(sealed) as Map<String, dynamic>;
      final key = await _kdf.deriveKeyFromPassword(password: password, nonce: base64.decode(j['salt'] as String));
      final seed = await AesGcm.with256bits().decrypt(
          SecretBox(base64.decode(j['ct'] as String), nonce: base64.decode(j['nonce'] as String), mac: Mac(base64.decode(j['mac'] as String))),
          secretKey: key);
      return fromSeed(seed);
    } catch (_) {
      return null;
    }
  }

  static final _kdf = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 60000, bits: 256);
}

List<int>? parsePublicKey(String text) {
  try {
    final b = base64.decode(text.trim());
    return b.length == 32 ? b : null;
  } catch (_) {
    return null;
  }
}

// ------------------------------------------------------------------ payment settings
class Wallet {
  final String name, number;
  const Wallet(this.name, this.number);
  Map<String, Object?> toJson() => {'name': name, 'number': number};
}

class LicenseConfig {
  final String whatsapp; // international digits, e.g. 2010xxxxxxxx
  final String instapay; // InstaPay address or phone, empty = none
  final List<Wallet> wallets;
  final int trialDays;
  final Map<Plan, num> prices;
  final String currency, note;
  final DateTime issued;
  const LicenseConfig(
      {required this.whatsapp,
      this.instapay = '',
      this.wallets = const [],
      this.trialDays = 3,
      this.prices = const {},
      this.currency = 'جنيه',
      this.note = '',
      required this.issued});

  Map<String, Object?> toJson() => {
        'v': 1,
        'whatsapp': whatsapp,
        'instapay': instapay,
        'wallets': [for (final w in wallets) w.toJson()],
        'trialDays': trialDays,
        'prices': {for (final e in prices.entries) e.key.name: e.value},
        'currency': currency,
        'note': note,
        'issued': issued.toUtc().toIso8601String(),
      };

  factory LicenseConfig.fromJson(Map<String, dynamic> j) => LicenseConfig(
        whatsapp: (j['whatsapp'] as String?) ?? '',
        instapay: (j['instapay'] as String?) ?? '',
        wallets: [for (final w in (j['wallets'] as List? ?? const [])) Wallet((w as Map)['name'] as String? ?? '', w['number'] as String? ?? '')],
        trialDays: (j['trialDays'] as num?)?.toInt() ?? 3,
        prices: {
          for (final e in ((j['prices'] as Map?) ?? const {}).entries)
            if (Plan.byName(e.key as String) != null) Plan.byName(e.key as String)!: e.value as num
        },
        currency: (j['currency'] as String?) ?? 'جنيه',
        note: (j['note'] as String?) ?? '',
        issued: DateTime.tryParse((j['issued'] as String?) ?? '') ?? kEpoch,
      );

  /// the file published for the apps: {payload, sig}
  Future<String> sign(LicenseSigner s) async {
    final p = utf8.encode(jsonEncode(toJson()));
    return const JsonEncoder.withIndent(' ').convert({'payload': base64.encode(p), 'sig': base64.encode(await s.sign(p))});
  }

  /// null unless [text] is a config file signed with the generator's key
  static Future<LicenseConfig?> verify(String text, List<int> publicKey) async {
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      final p = base64.decode(j['payload'] as String), sig = base64.decode(j['sig'] as String);
      final ok = await _ed.verify(p, signature: Signature(sig, publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519)));
      if (!ok) return null;
      return LicenseConfig.fromJson(jsonDecode(utf8.decode(p)) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}

// ------------------------------------------------------------------ the app's decision
enum LicenseState {
  /// no code yet: ask for the free trial
  none,
  trial,
  active,
  trialEnded,
  expired,

  /// the clock was set back (to stretch a timed code)
  clock,
}

/// what the app allows at [now]. [code] the stored code (already verified),
/// [maxSeen] the latest time this app has seen running (it only goes forward).
LicenseState decide(LicenseCode? code, List<int> device, DateTime now, DateTime? maxSeen) {
  if (code == null || !code.forDevice(device)) return LicenseState.none;
  // a clock set back more than a day before the last run, or before the code was made
  if (maxSeen != null && now.isBefore(maxSeen.subtract(const Duration(hours: 24)))) return LicenseState.clock;
  if (now.isBefore(code.issued.subtract(const Duration(hours: 24)))) return LicenseState.clock;
  if (code.expiry != null && !now.isBefore(code.expiry!)) return code.trial ? LicenseState.trialEnded : LicenseState.expired;
  return code.trial ? LicenseState.trial : LicenseState.active;
}

/// of two codes for the same device, the one that lasts longer (lifetime wins)
LicenseCode better(LicenseCode a, LicenseCode b) {
  if (a.expiry == null) return a;
  if (b.expiry == null) return b;
  return b.expiry!.isAfter(a.expiry!) ? b : a;
}
