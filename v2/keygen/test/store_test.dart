import 'dart:io';

import 'package:cc_keygen/store.dart';
import 'package:cc_license/cc_license.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('kg');
    Store.dirOverride = dir;
    Store.instance
      ..sealed = null
      ..publicKey = ''
      ..issues.clear()
      ..settings = Settings();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a new key opens only with its PIN, and its codes verify in the app', () async {
    final st = Store.instance;
    await st.createKey('1234');
    expect(await st.unlock('9999'), isFalse);
    expect(await st.unlock('1234'), isTrue);
    final dev = formatDevice(deviceBytes('a:test-device'));
    final i = await st.issue(device: dev, plan: Plan.trial, trialDays: 5, name: 'أحمد', phone: '01012345678');
    final c = await LicenseCode.verify(i.code, parsePublicKey(st.publicKey)!);
    expect(c, isNotNull);
    expect(c!.trial, isTrue);
    expect(c.deviceText, dev);
    expect(c.expiry!.difference(c.issued).inDays, 5);
    // saved and read back
    await st.load();
    expect(st.issues.single.name, 'أحمد');
  });

  test('statuses, renewal from the end of the running plan, lifetime', () async {
    final st = Store.instance;
    await st.createKey('1234');
    final dev = formatDevice(deviceBytes('w:pc'));
    final t0 = DateTime.utc(2026, 1, 10, 12);
    await st.issue(device: dev, plan: Plan.trial, trialDays: 3, name: 'م', phone: '', now: t0);
    expect(st.subscriber(dev)!.status(t0.add(const Duration(days: 1))), SubStatus.trial);
    final paid = await st.issue(device: dev, plan: Plan.m3, name: 'م', phone: '', amount: 150, now: t0.add(const Duration(days: 2)));
    expect(paid.expiry, DateTime.utc(2026, 4, 12, 12));
    // renewing while it still runs adds to its end
    final renew = await st.issue(device: dev, plan: Plan.m6, name: 'م', phone: '', amount: 250, now: DateTime.utc(2026, 4, 1));
    expect(renew.expiry, DateTime.utc(2026, 10, 12, 12));
    final s = st.subscriber(dev)!;
    expect(s.paid, 400);
    expect(s.issues.length, 3);
    final life = await st.issue(device: dev, plan: Plan.life, name: 'م', phone: '', amount: 800);
    expect(life.expiry, isNull);
    expect(st.subscriber(dev)!.current.plan, Plan.life);
    expect(st.subscriber(dev)!.daysLeft(DateTime.now()), isNull);
    expect(st.csv().split('\n').where((l) => l.trim().isNotEmpty).length, 5);
  });

  test('backup restores with its PIN only', () async {
    final st = Store.instance;
    await st.createKey('2468');
    await st.issue(device: formatDevice(deviceBytes('x')), plan: Plan.y1, name: 'س', phone: '');
    final backup = st.backupText();
    final pub = st.publicKey;
    st
      ..sealed = null
      ..issues.clear();
    expect(await st.restore(backup, '1111'), isNotNull);
    expect(await st.restore(backup, '2468'), isNull);
    expect(st.publicKey, pub);
    expect(st.issues.length, 1);
    expect(await st.changePin('2468', '13579'), isTrue);
    expect(await st.unlock('13579'), isTrue);
  });

  test('a pasted WhatsApp message gives device, name and phone', () {
    final dev = formatDevice(deviceBytes('a:phone'));
    final msg = 'السلام عليكم، أريد كود التجربة المجانية لتطبيق Control Academy.\nرقم الجهاز: $dev\nالاسم: محمد علي\n01098765432';
    expect(findDevice(msg), dev);
    final (n, p) = findNamePhone(msg);
    expect(n, 'محمد علي');
    expect(p, '01098765432');
    expect(waNumber('010 9876 5432'), '201098765432');
  });
}
