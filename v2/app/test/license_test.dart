import 'package:cc_license/cc_license.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('device codes: 10 characters, round trip, found inside a message', () {
    final b = deviceBytes('a:1234abcd');
    final t = formatDevice(b);
    expect(RegExp(r'^[2-9A-HJ-NP-Z]{5}-[2-9A-HJ-NP-Z]{5}$').hasMatch(t), isTrue, reason: t);
    expect(parseDevice(t), b);
    expect(parseDevice(t.toLowerCase().replaceAll('-', ' ')), b);
    expect(parseDevice('ABC'), isNull);
    expect(findDevice('رقم الجهاز: $t\nالاسم: س'), t);
    expect(formatDevice(deviceBytes('a:other')), isNot(t));
  });

  test('a signed code verifies, is bound to its device, and any change breaks it', () async {
    final s = await LicenseSigner.create();
    final dev = deviceBytes('w:guid');
    final now = DateTime.utc(2026, 11, 29, 10);
    final text = await LicenseCode(trial: false, plan: Plan.y1, device: dev, issued: now, expiry: addMonths(now, 12)).sign(s);
    expect(text.length, lessThan(115));
    final c = await LicenseCode.verify('خذ الكود:\n$text\nشكرًا', s.publicKey);
    expect(c, isNotNull);
    expect(c!.plan, Plan.y1);
    expect(c.forDevice(dev), isTrue);
    expect(c.forDevice(deviceBytes('w:another')), isFalse);
    expect(c.expiry, DateTime.utc(2027, 11, 29, 10));
    // one character changed, or another key: rejected
    final i = text.length - 10;
    final bad = text.replaceRange(i, i + 1, text[i] == 'A' ? 'B' : 'A');
    expect(await LicenseCode.verify(bad, s.publicKey), isNull);
    final other = await LicenseSigner.create();
    expect(await LicenseCode.verify(text, other.publicKey), isNull);
    expect(await LicenseCode.verify('CC1-not-a-code', s.publicKey), isNull);
  });

  test('the decision: trial, ended, lifetime, wrong device, clock set back', () async {
    final s = await LicenseSigner.create();
    final dev = deviceBytes('a:x');
    final t0 = DateTime.utc(2026, 12, 1);
    final trial = (await LicenseCode.verify(await LicenseCode(trial: true, plan: Plan.trial, device: dev, issued: t0, expiry: t0.add(const Duration(days: 3))).sign(s), s.publicKey))!;
    expect(decide(null, dev, t0, null), LicenseState.none);
    expect(decide(trial, dev, t0.add(const Duration(days: 1)), t0), LicenseState.trial);
    expect(trial.daysLeft(t0.add(const Duration(days: 1))), 2);
    expect(decide(trial, dev, t0.add(const Duration(days: 3)), t0), LicenseState.trialEnded);
    expect(decide(trial, deviceBytes('a:y'), t0, null), LicenseState.none);
    // the clock set back two days below the latest time seen
    expect(decide(trial, dev, t0.add(const Duration(days: 1)), t0.add(const Duration(days: 3))), LicenseState.clock);
    // or before the code was even made
    expect(decide(trial, dev, t0.subtract(const Duration(days: 5)), null), LicenseState.clock);
    final life = LicenseCode(trial: false, plan: Plan.life, device: dev, issued: t0);
    expect(decide(life, dev, t0.add(const Duration(days: 9000)), null), LicenseState.active);
    expect(life.daysLeft(t0), isNull);
    final m3 = LicenseCode(trial: false, plan: Plan.m3, device: dev, issued: t0, expiry: addMonths(t0, 3));
    expect(decide(m3, dev, DateTime.utc(2027, 3, 2), null), LicenseState.expired);
    expect(identical(better(m3, life), life), isTrue);
    expect(addMonths(DateTime.utc(2026, 1, 31), 1), DateTime.utc(2026, 2, 28));
  });

  test('payment settings are signed: a changed number is rejected', () async {
    final s = await LicenseSigner.create();
    final cfg = LicenseConfig(
        whatsapp: '201000000000',
        instapay: 'name@instapay',
        wallets: const [Wallet('فودافون كاش', '01000000000')],
        trialDays: 5,
        prices: const {Plan.m3: 150, Plan.life: 900},
        issued: DateTime.utc(2026, 11, 29));
    final file = await cfg.sign(s);
    final back = await LicenseConfig.verify(file, s.publicKey);
    expect(back!.trialDays, 5);
    expect(back.prices[Plan.life], 900);
    expect(back.wallets.single.number, '01000000000');
    final forged = file.replaceAll('"sig"', '"x"');
    expect(await LicenseConfig.verify(forged, s.publicKey), isNull);
    final other = await LicenseSigner.create();
    expect(await LicenseConfig.verify(await LicenseConfig(whatsapp: '201999', issued: DateTime.utc(2026)).sign(other), s.publicKey), isNull);
  });

  test('the key sealed with a password opens only with it', () async {
    final s = await LicenseSigner.create();
    final sealed = await s.seal('4321');
    expect(await LicenseSigner.unseal(sealed, '0000'), isNull);
    expect((await LicenseSigner.unseal(sealed, '4321'))!.publicKeyText, s.publicKeyText);
  });
}
