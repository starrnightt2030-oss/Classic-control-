// Every ready-made sheet opens on the panel (wired), the on-delay circuits and the
// extra sheets run on the panel, and the preset counter counts.
import 'package:classic_control/lab/catalog.dart';
import 'package:classic_control/lab/exercise.dart';
import 'package:classic_control/lab/model.dart';
import 'package:classic_control/schem/ladder.dart';
import 'package:classic_control/sim/circuits.dart';
import 'package:classic_control/sim/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void press(Lab l, String id, {double hold = 0.3}) {
  l.actuate(id, 'press', true);
  l.run(hold);
  l.actuate(id, 'press', false);
}

bool until(Lab l, bool Function() cond, {double timeout = 40}) {
  var t = 0.0;
  while (t < timeout) {
    if (cond()) return true;
    l.run(0.1);
    t += 0.1;
  }
  return cond();
}

Lab wired(String id) {
  final e = buildExercise(circuitById(id)!);
  for (final w in e.reference) {
    e.doc.wires.add(LabWire(w.a, w.b, 'rd'));
  }
  return e.doc.toLab()..setPower(true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(Sprites.load);

  test('every ready-made sheet has a panel exercise, and its wiring is clean', () {
    for (final r in kReady) {
      final id = labCircuitFor(r.id);
      expect(id, isNotNull, reason: '${r.id} has no panel exercise');
      final e = buildExercise(circuitById(id!)!);
      final terms = e.doc.toLab().allTerms();
      for (final w in e.reference) {
        expect(terms.contains(w.a) && terms.contains(w.b), isTrue, reason: '$id: $w');
      }
      final l = wired(id);
      l.run(0.5);
      expect(l.short, isNull, reason: id);
    }
  });

  test('c_on_run: runs for the timer\'s time, then stops by itself', () {
    final c = circuitById('c_on_run')!, l = wired('c_on_run');
    expect(c.tasks[0].done(l), isTrue);
    press(l, 'S1');
    expect(until(l, () => c.tasks[1].done(l)), isTrue);
    expect(until(l, () => c.tasks[2].done(l)), isTrue);
    expect(l.t, greaterThan(5.5));
    press(l, 'S1');
    expect(until(l, () => c.tasks[3].done(l)), isTrue);
  });

  test('c_on_warn: warning first, motor after the time', () {
    final c = circuitById('c_on_warn')!, l = wired('c_on_warn');
    press(l, 'S1');
    expect(until(l, () => c.tasks[1].done(l)), isTrue);
    expect(until(l, () => c.tasks[2].done(l)), isTrue);
    press(l, 'S0');
    expect(until(l, () => c.tasks[3].done(l)), isTrue);
  });

  test('c_flash: the lamp flashes', () {
    final c = circuitById('c_flash')!, l = wired('c_flash');
    press(l, 'S1');
    for (var i = 1; i < 4; i++) {
      expect(until(l, () => c.tasks[i].done(l), timeout: 10), isTrue, reason: c.tasks[i].text);
    }
    press(l, 'S0');
    expect(until(l, () => c.tasks[4].done(l)), isTrue);
  });

  test('x_jog / x_tank / x_hoist / x_press run their tasks on the panel', () {
    var c = circuitById('x_jog')!;
    var l = wired('x_jog');
    l.actuate('S1', 'press', true);
    expect(until(l, () => c.tasks[1].done(l)), isTrue);
    l.actuate('S1', 'press', false);
    l.run(0.3);
    expect(isOn(l, 'K1'), isFalse, reason: 'jog: lets go');
    l.actuate('S3', 'sel');
    press(l, 'S1');
    expect(until(l, () => c.tasks[2].done(l)), isTrue);
    press(l, 'S0');
    expect(until(l, () => c.tasks[3].done(l)), isTrue);

    c = circuitById('x_tank')!;
    l = wired('x_tank');
    expect(until(l, () => c.tasks[1].done(l)), isTrue);
    expect(until(l, () => c.tasks[2].done(l), timeout: 60), isTrue);

    c = circuitById('x_hoist')!;
    l = wired('x_hoist');
    l.actuate('S1', 'press', true);
    expect(until(l, () => c.tasks[1].done(l)), isTrue);
    l.actuate('S1', 'press', false);
    l.actuate('S2', 'press', true);
    expect(until(l, () => c.tasks[2].done(l)), isTrue);
    l.actuate('S2', 'press', false);

    c = circuitById('x_press')!;
    l = wired('x_press');
    l.run(0.5);
    press(l, 'S1');
    expect(until(l, () => c.tasks[1].done(l)), isTrue);
    expect(until(l, () => c.tasks[2].done(l)), isTrue);
  });

  test('preset counter: counts pulls-in, changes over at the preset, reset clears', () {
    final l = Lab()
      ..comps.addAll([Comp('X0', 'sup'), Comp('S1', 'pb_no'), Comp('S2', 'pb_no'), Comp('KC1', 'cnt', p: {'N': 3}), Comp('H1', 'lamp')])
      ..wires.addAll([
        const Wire('X0.L1', 'S1.13'), const Wire('S1.14', 'KC1.A1'), const Wire('KC1.A2', 'X0.N'),
        const Wire('X0.L1', 'S2.13'), const Wire('S2.14', 'KC1.R1'), const Wire('KC1.R2', 'X0.N'),
        const Wire('X0.L1', 'KC1.11'), const Wire('KC1.14', 'H1.X1'), const Wire('H1.X2', 'X0.N'),
      ]);
    l.setPower(true);
    for (var i = 0; i < 2; i++) {
      press(l, 'S1');
      l.run(0.2);
    }
    expect(l['KC1'].s.cnt, 2);
    expect(l['H1'].s.v, lessThan(50));
    press(l, 'S1');
    l.run(0.2);
    expect(l['KC1'].s.sw, isTrue);
    expect(l['H1'].s.v, greaterThan(150));
    press(l, 'S2');
    l.run(0.2);
    expect(l['KC1'].s.cnt, 0);
    expect(l['H1'].s.v, lessThan(50));
  });
}
