// New panel devices: pneumatic timer block, panel volt/ammeter, energy meter, signal
// tower and the wire duct.
import 'package:classic_control/lab/catalog.dart';
import 'package:classic_control/lab/lab_page.dart';
import 'package:classic_control/lab/machine_sprites.dart';
import 'package:classic_control/lab/model.dart';
import 'package:classic_control/lab/templates.dart';
import 'package:classic_control/sim/circuits.dart';
import 'package:classic_control/sim/engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void press(Lab l, String id) {
  l.actuate(id, 'press', true);
  l.run(0.3);
  l.actuate(id, 'press', false);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await Sprites.load();
    await MachineSprites.loadAll();
  });

  test('meters, energy meter, signal tower and the pneumatic timer in a DOL circuit', () {
    final l = circuitById('c_dol')!.build();
    void swap(String a, String b, List<Wire> by) {
      l.wires.removeWhere((w) => (w.a == a && w.b == b) || (w.a == b && w.b == a));
      l.wires.addAll(by);
    }

    l.comps.addAll([
      Comp('P1', 'am'),
      Comp('P2', 'vm'),
      Comp('P3', 'kwh'),
      Comp('H9', 'tower'),
      Comp('KT9', 'ptimer', p: {'T': 2.0}, attach: 'K1'),
    ]);
    swap('F2.2', 'M1.U1', [const Wire('F2.2', 'P1.X1'), const Wire('P1.X2', 'M1.U1')]);
    swap('F2.4', 'M1.V1', [const Wire('F2.4', 'P3.1'), const Wire('P3.3', 'M1.V1')]);
    l.wires.addAll(const [
      Wire('SUP.L1', 'P2.X1'), Wire('SUP.N', 'P2.X2'),
      Wire('SUP.L1', 'H9.G'), Wire('SUP.N', 'H9.N'),
      Wire('SUP.L1', 'KT9.67'), Wire('KT9.68', 'H9.R'),
    ]);
    l.solve();
    l.setPower(true);
    l.run(0.5);
    final n = l.nets!;
    expect(n.vAcross('P2.X1', 'P2.X2'), closeTo(230, 15));
    expect(n.vAcross('H9.G', 'H9.N'), greaterThan(150));
    expect(n.vAcross('H9.R', 'H9.N'), lessThan(1), reason: 'timer block still open');
    press(l, 'S1');
    l.run(0.5);
    expect(l['M1'].s.mode, 'delta');
    expect(l['P1'].s.current, greaterThan(5), reason: 'the ammeter reads the motor line');
    expect(l['P3'].s.current, greaterThan(1000), reason: 'the energy meter sees the load');
    expect(l['KT9'].s.sw, isFalse);
    l.run(2.2);
    expect(l['KT9'].s.sw, isTrue);
    expect(l.nets!.vAcross('H9.R', 'H9.N'), greaterThan(150), reason: '67-68 closed after T');
    expect(l['P3'].s.el, greaterThan(0));
    press(l, 'S0');
    l.run(0.3);
    expect(l['KT9'].s.sw, isFalse, reason: 'back at once when the contactor drops');
    expect(l['P1'].s.current, lessThan(0.1));
  });

  test('the new parts are in the library with their terminals', () {
    for (final k in ['ptimer', 'voltmeter', 'ammeter', 'kwh', 'tower', 'duct']) {
      expect(kLabParts[k], isNotNull, reason: k);
    }
    expect(kLabParts['kwh']!.termPos().keys, containsAll(['1', '3', '4', '6']));
    expect(kLabParts['ptimer']!.termPos().keys, containsAll(['55', '56', '67', '68']));
    expect(Placed('D1', 'duct', 0, 0, p: {'len': 300.0}).size, const Size(300, 40));
  });

  testWidgets('a panel with the new parts runs on screen', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(1600, 1000));
    final d = dolTemplate();
    d.parts.addAll([
      Placed('P1', 'ammeter', d.plateW + 30, 20),
      Placed('P2', 'voltmeter', d.plateW + 120, 20),
      Placed('H9', 'tower', d.plateW + 220, 20),
      Placed('D1', 'duct', 20, d.plateH - 60, p: {'len': 300.0}),
    ]);
    SharedPreferences.setMockInitialValues({'lab_doc_v3': d.toJsonString()});
    await t.pumpWidget(const MaterialApp(home: LabPage()));
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}
