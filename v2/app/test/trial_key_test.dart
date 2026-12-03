import 'package:cc_license/cc_license.dart';
import 'package:classic_control/license/license_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final dev = deviceBytes('test-device');
  final t0 = DateTime.utc(2026, 12, 3, 8);

  Future<String> make(LicenseSigner s, {required bool trial, required Plan plan, Duration? len}) => LicenseCode(
          trial: trial, plan: plan, device: dev, issued: t0, expiry: len == null ? null : t0.add(len))
      .sign(s);

  test('the trial key opens only short trials; the licence key opens everything', () async {
    final lic = await LicenseSigner.create(), tri = await LicenseSigner.create();
    Future<LicenseCode?> v(String c) => LicenseService.verifyWith(c, lic.publicKey, tri.publicKey);

    expect(await v(await make(tri, trial: true, plan: Plan.trial, len: const Duration(days: 5))), isNotNull);
    expect(await v(await make(tri, trial: true, plan: Plan.trial, len: const Duration(days: 6))), isNull);
    expect(await v(await make(tri, trial: false, plan: Plan.y1, len: const Duration(days: 3))), isNull);
    expect(await v(await make(tri, trial: false, plan: Plan.life)), isNull);
    expect(await v(await make(tri, trial: true, plan: Plan.trial)), isNull); // no expiry
    expect(await v(await make(lic, trial: false, plan: Plan.life)), isNotNull);
    expect(await v(await make(lic, trial: true, plan: Plan.trial, len: const Duration(days: 30))), isNotNull);
  });

  test('a code from the website (JS signer) verifies with the built-in trial key', () async {
    // made by the live /api/trial for device 9MUBR-EG2EA on 2026-12-03
    const code = 'CC1-AQEAPPSbscBiAA9ofwAPhJ8qrKrevC5TBgkZBlOFXNHQsmXgsvmrcEPGOOrzf9Dj_s5HoKnnyHtjMudn3vCaCCni3J26Tm76SidMVoYT7IgE';
    final c = await LicenseService.verifyWith(code, null, LicenseService.instance.trialKey);
    expect(c, isNotNull);
    expect(c!.deviceText, '9MUBR-EG2EA');
    expect(c.expiry!.difference(c.issued), const Duration(days: 5));
  });
}
