// Everything the key generator keeps, in one JSON file in the app's own folder:
// the signing key (sealed with the PIN, so the file alone cannot make codes), the
// payment settings, and every code ever issued.
import 'dart:convert';
import 'dart:io';

import 'package:cc_license/cc_license.dart';
import 'package:path_provider/path_provider.dart';

/// one issued code
class Issue {
  final String id, name, phone, device, code, note;
  final Plan plan;
  final DateTime issued;
  final DateTime? expiry;
  final num amount;
  const Issue(
      {required this.id,
      required this.name,
      required this.phone,
      required this.device,
      required this.plan,
      required this.issued,
      this.expiry,
      this.amount = 0,
      required this.code,
      this.note = ''});

  bool get trial => plan == Plan.trial;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'device': device,
        'plan': plan.name,
        'issued': issued.toUtc().toIso8601String(),
        'expiry': expiry?.toUtc().toIso8601String(),
        'amount': amount,
        'code': code,
        'note': note,
      };

  factory Issue.fromJson(Map<String, dynamic> j) => Issue(
        id: j['id'] as String,
        name: (j['name'] as String?) ?? '',
        phone: (j['phone'] as String?) ?? '',
        device: j['device'] as String,
        plan: Plan.byName(j['plan'] as String) ?? Plan.trial,
        issued: DateTime.parse(j['issued'] as String),
        expiry: j['expiry'] == null ? null : DateTime.parse(j['expiry'] as String),
        amount: (j['amount'] as num?) ?? 0,
        code: j['code'] as String,
        note: (j['note'] as String?) ?? '',
      );

  Issue copyWith({String? name, String? phone, String? note}) =>
      Issue(id: id, name: name ?? this.name, phone: phone ?? this.phone, device: device, plan: plan, issued: issued, expiry: expiry, amount: amount, code: code, note: note ?? this.note);
}

enum SubStatus { active, expiring, trial, expired }

/// a device and everything issued for it
class Subscriber {
  final String device;
  final List<Issue> issues; // oldest first
  Subscriber(this.device, this.issues);

  /// the code that counts now: among those still running, lifetime before paid before
  /// trial and the longest last; if all ended, the one that ended last
  Issue get current {
    final now = DateTime.now();
    int rank(Issue i) => i.trial ? 0 : (i.expiry == null ? 2 : 1);
    Issue pick(Issue a, Issue b) {
      final ra = rank(a), rb = rank(b);
      if (ra != rb) return rb > ra ? b : a;
      if (a.expiry == null) return a;
      if (b.expiry == null) return b;
      return b.expiry!.isAfter(a.expiry!) ? b : a;
    }

    final live = issues.where((i) => i.expiry == null || i.expiry!.isAfter(now)).toList();
    if (live.isNotEmpty) return live.reduce(pick);
    return issues.reduce((a, b) => b.expiry!.isAfter(a.expiry!) ? b : a);
  }

  String get name => issues.reversed.map((i) => i.name).firstWhere((n) => n.isNotEmpty, orElse: () => '');
  String get phone => issues.reversed.map((i) => i.phone).firstWhere((n) => n.isNotEmpty, orElse: () => '');
  num get paid => issues.fold<num>(0, (a, i) => a + i.amount);

  int? daysLeft(DateTime now) {
    final e = current.expiry;
    return e == null ? null : (e.difference(now).inMinutes / 1440).ceil();
  }

  SubStatus status(DateTime now) {
    final c = current;
    if (c.expiry != null && !now.isBefore(c.expiry!)) return SubStatus.expired;
    if (c.trial) return SubStatus.trial;
    final d = daysLeft(now);
    if (d != null && d <= 7) return SubStatus.expiring;
    return SubStatus.active;
  }
}

class Settings {
  String whatsapp, instapay, currency, note, githubToken, repo;
  List<Wallet> wallets;
  int trialDays;
  Map<Plan, num> prices;
  Settings(
      {this.whatsapp = '',
      this.instapay = '',
      this.currency = 'جنيه',
      this.note = '',
      this.githubToken = '',
      this.repo = 'starrnightt2030-oss/Classic-control-',
      List<Wallet>? wallets,
      this.trialDays = 3,
      Map<Plan, num>? prices})
      : wallets = wallets ?? [],
        prices = prices ?? {Plan.m3: 150, Plan.m6: 250, Plan.y1: 400, Plan.life: 800};

  Map<String, Object?> toJson() => {
        'whatsapp': whatsapp,
        'instapay': instapay,
        'currency': currency,
        'note': note,
        'githubToken': githubToken,
        'repo': repo,
        'wallets': [for (final w in wallets) w.toJson()],
        'trialDays': trialDays,
        'prices': {for (final e in prices.entries) e.key.name: e.value},
      };

  factory Settings.fromJson(Map<String, dynamic> j) => Settings(
        whatsapp: (j['whatsapp'] as String?) ?? '',
        instapay: (j['instapay'] as String?) ?? '',
        currency: (j['currency'] as String?) ?? 'جنيه',
        note: (j['note'] as String?) ?? '',
        githubToken: (j['githubToken'] as String?) ?? '',
        repo: (j['repo'] as String?) ?? 'starrnightt2030-oss/Classic-control-',
        wallets: [for (final w in (j['wallets'] as List? ?? const [])) Wallet((w as Map)['name'] as String? ?? '', w['number'] as String? ?? '')],
        trialDays: (j['trialDays'] as num?)?.toInt() ?? 3,
        prices: {
          for (final e in ((j['prices'] as Map?) ?? const {}).entries)
            if (Plan.byName(e.key as String) != null) Plan.byName(e.key as String)!: e.value as num
        },
      );

  LicenseConfig config() => LicenseConfig(
      whatsapp: whatsapp,
      instapay: instapay,
      wallets: wallets,
      trialDays: trialDays,
      prices: prices,
      currency: currency,
      note: note,
      issued: DateTime.now().toUtc());
}

class Store {
  Store._();
  static final instance = Store._();

  /// the key, sealed with the PIN
  String? sealed;
  String publicKey = '';
  Settings settings = Settings();
  final List<Issue> issues = [];

  /// unlocked for this session
  LicenseSigner? signer;

  /// for tests: where the file lives
  static Directory? dirOverride;

  Future<File> _file() async {
    final d = dirOverride ?? await getApplicationSupportDirectory();
    if (!d.existsSync()) d.createSync(recursive: true);
    return File('${d.path}${Platform.pathSeparator}cc_keygen.json');
  }

  bool get hasKey => sealed != null;

  Future<void> load() async {
    final f = await _file();
    if (!f.existsSync()) return;
    fromJson(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>);
  }

  void fromJson(Map<String, dynamic> j) {
    sealed = j['sealed'] as String?;
    publicKey = (j['publicKey'] as String?) ?? '';
    settings = Settings.fromJson((j['settings'] as Map<String, dynamic>?) ?? const {});
    issues
      ..clear()
      ..addAll([for (final i in (j['issues'] as List? ?? const [])) Issue.fromJson(i as Map<String, dynamic>)]);
  }

  Map<String, Object?> toJson() => {
        'v': 1,
        'app': 'cc_keygen',
        'sealed': sealed,
        'publicKey': publicKey,
        'settings': settings.toJson(),
        'issues': [for (final i in issues) i.toJson()],
      };

  String backupText() => const JsonEncoder.withIndent(' ').convert(toJson());

  Future<void> save() async {
    final f = await _file();
    final tmp = File('${f.path}.tmp');
    tmp.writeAsStringSync(backupText());
    tmp.renameSync(f.path);
  }

  /// a new signing key, sealed with [pin]
  Future<void> createKey(String pin) async {
    final s = await LicenseSigner.create();
    sealed = await s.seal(pin);
    publicKey = s.publicKeyText;
    signer = s;
    await save();
  }

  /// opens the key with [pin]; false if the PIN is wrong
  Future<bool> unlock(String pin) async {
    if (sealed == null) return false;
    final s = await LicenseSigner.unseal(sealed!, pin);
    if (s == null || s.publicKeyText != publicKey) return false;
    signer = s;
    return true;
  }

  Future<bool> changePin(String oldPin, String newPin) async {
    final s = await LicenseSigner.unseal(sealed!, oldPin);
    if (s == null) return false;
    sealed = await s.seal(newPin);
    signer = s;
    await save();
    return true;
  }

  /// a backup file from another device (its key opens with that device's PIN)
  Future<String?> restore(String text, String pin) async {
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      if (j['app'] != 'cc_keygen' || j['sealed'] == null) return 'هذا ليس ملف نسخة احتياطية من مولّد الأكواد.';
      final s = await LicenseSigner.unseal(j['sealed'] as String, pin);
      if (s == null) return 'الرقم السري لا يفتح هذه النسخة. أدخل الرقم السري الذي كان عليها.';
      fromJson(j);
      signer = s;
      await save();
      return null;
    } catch (_) {
      return 'تعذّرت قراءة الملف.';
    }
  }

  List<Subscriber> subscribers() {
    final by = <String, List<Issue>>{};
    for (final i in issues) {
      (by[i.device] ??= []).add(i);
    }
    final out = [for (final e in by.entries) Subscriber(e.key, e.value..sort((a, b) => a.issued.compareTo(b.issued)))];
    out.sort((a, b) => b.issues.last.issued.compareTo(a.issues.last.issued));
    return out;
  }

  Subscriber? subscriber(String device) => subscribers().where((s) => s.device == device).firstOrNull;

  /// where a new code for [device] should start: at the end of a paid code still running
  /// (renewal adds to it), otherwise now
  DateTime startFor(String device, Plan plan, DateTime now) {
    if (plan == Plan.trial) return now;
    final s = subscriber(device);
    if (s == null) return now;
    final c = s.current;
    if (!c.trial && c.expiry != null && c.expiry!.isAfter(now)) return c.expiry!;
    return now;
  }

  /// signs and records a code
  Future<Issue> issue({required String device, required Plan plan, int trialDays = 3, required String name, required String phone, num amount = 0, String note = '', DateTime? now}) async {
    final t = (now ?? DateTime.now()).toUtc();
    final dev = parseDevice(device)!;
    final start = startFor(formatDevice(dev), plan, t);
    final DateTime? expiry = switch (plan) {
      Plan.trial => t.add(Duration(days: trialDays)),
      Plan.life => null,
      _ => addMonths(start, plan.months),
    };
    final code = await LicenseCode(trial: plan == Plan.trial, plan: plan, device: dev, issued: t, expiry: expiry).sign(signer!);
    final i = Issue(
        id: '${t.microsecondsSinceEpoch}',
        name: name.trim(),
        phone: phone.trim(),
        device: formatDevice(dev),
        plan: plan,
        issued: t,
        expiry: expiry,
        amount: amount,
        code: code,
        note: note.trim());
    issues.add(i);
    await save();
    return i;
  }

  Future<void> update(Issue i) async {
    final k = issues.indexWhere((x) => x.id == i.id);
    if (k >= 0) issues[k] = i;
    await save();
  }

  Future<void> removeDevice(String device) async {
    issues.removeWhere((i) => i.device == device);
    await save();
  }

  String csv() {
    String q(Object? v) => '"${'$v'.replaceAll('"', '""')}"';
    final b = StringBuffer('﻿الاسم,الهاتف,رقم الجهاز,الاشتراك,تاريخ الإصدار,تاريخ الانتهاء,المبلغ,ملاحظة,الكود\n');
    for (final i in issues) {
      b.writeln([i.name, i.phone, i.device, i.plan.nameAr, ymd(i.issued), i.expiry == null ? 'مدى الحياة' : ymd(i.expiry!), i.amount, i.note, i.code].map(q).join(','));
    }
    return b.toString();
  }
}

String ymd(DateTime t) {
  final l = t.toLocal();
  return '${l.year}/${l.month.toString().padLeft(2, '0')}/${l.day.toString().padLeft(2, '0')}';
}

/// finds the customer's name and phone in a pasted WhatsApp message
(String?, String?) findNamePhone(String text) {
  final n = RegExp(r'الاسم\s*[:：]\s*(.+)').firstMatch(text)?.group(1)?.trim();
  final p = RegExp(r'(\+?20\s?1[0125]\d{8}|01[0125]\d{8})').firstMatch(text.replaceAll(RegExp(r'[\s\-]'), ''))?.group(1);
  return (n, p);
}

/// 01xxxxxxxxx → 201xxxxxxxxx (for wa.me)
String waNumber(String phone) {
  var d = phone.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('00')) d = d.substring(2);
  if (d.startsWith('0')) d = '2$d';
  return d;
}
