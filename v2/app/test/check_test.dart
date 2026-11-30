import 'package:classic_control/sim/check.dart';
import 'package:classic_control/sim/circuits.dart';
import 'package:classic_control/sim/engine.dart';
import 'package:flutter_test/flutter_test.dart';

/// the DOL circuit with [drop] wires taken out and [add] wires put in
Lab dol({List<String> drop = const [], List<(String, String)> add = const []}) {
  final l = circuitById('c_dol')!.build();
  l.wires.removeWhere((w) => drop.contains('${w.a} ${w.b}') || drop.contains('${w.b} ${w.a}'));
  for (final (a, b) in add) {
    l.wires.add(Wire(a, b));
  }
  return l;
}

void press(Lab l, String id) {
  l.actuate(id, 'press', true);
  l.run(0.3);
  l.actuate(id, 'press', false);
}

void main() {
  test('pushing the contactor in by hand runs the motor with no control wiring', () {
    // no coil feed at all: only the power circuit is wired
    final l = dol(drop: ['K1.14 K1.A1']);
    l.setPower(true);
    l.run(0.5);
    expect(l['K1'].s.on, isFalse);
    l.actuate('K1', 'force', true);
    expect(l['K1'].s.on, isTrue);
    l.run(4);
    expect(motorRunning(l, 'M1'), isTrue);
    l.actuate('K1', 'force', false);
    l.run(0.5);
    expect(l['K1'].s.on, isFalse);
  });

  test('a coil fed through its own NC contact: the culprit contact is named and the panel settles', () {
    final l = dol(drop: ['K1.14 K1.A1'], add: [('K1.22', 'K1.A1')]);
    l.setPower(true);
    final ev = l.drain();
    final ch = ev.where((e) => e.t == 'chatter' && e.id == 'K1').toList();
    expect(ch, isNotEmpty);
    expect(ch.first.data['why'] as String, contains('21-22'));
    expect(l.chatterInfo.single.terms, containsAll(['K1.21', 'K1.22']));
    expect(l['K1'].s.chat, isTrue);
    expect(l['K1'].s.on, isFalse);
    // the rest still runs: the stop lamp side of the circuit is solved and stable
    l.run(1);
    expect(l.chatterInfo, isNotEmpty);
    final issues = wiringIssues(l);
    expect(issues.first.title, contains('K1'));
    expect(issues.first.terms, contains('K1.22'));
  });

  test('a coil with its return end left open is reported', () {
    final l = circuitById('c_dol')!.build();
    l.wires.removeWhere((w) => w.a == 'K1.A2' || w.b == 'K1.A2');
    l.setPower(true);
    l.actuate('S1', 'press', true);
    final issues = wiringIssues(l);
    expect(issues.any((i) => i.terms.contains('K1.A2')), isTrue, reason: issues.map((i) => i.title).join(' | '));
  });

  test('a missing power wire: the contactor pole and the motor phase are pointed at', () {
    final l = dol();
    final w = l.wires.firstWhere((w) => w.a == 'K1.3' || w.b == 'K1.3');
    l.wires.remove(w);
    l.setPower(true);
    l.actuate('K1', 'force', true);
    final issues = wiringIssues(l);
    expect(issues.any((i) => i.terms.contains('K1.3')), isTrue, reason: issues.map((i) => i.title).join(' | '));
    expect(issues.any((i) => i.title.contains('فاز ناقص')), isTrue, reason: issues.map((i) => i.title).join(' | '));
  });

  test('a coil behind an open limit/stop contact says where the voltage stops', () {
    final l = circuitById('c_dol')!.build();
    l.setPower(true);
    l.actuate('S0', 'press', true); // stop held down
    l.actuate('S1', 'press', true); // and start pressed: K1 gets nothing
    expect(l['K1'].s.on, isFalse);
    final issues = wiringIssues(l);
    final k1 = issues.where((i) => i.title.contains('K1')).toList();
    expect(k1, isNotEmpty, reason: issues.map((i) => i.title).join(' | '));
    expect(k1.first.why, contains('S0'));
  });

  test('the reference DOL wiring shows no problems', () {
    final l = circuitById('c_dol')!.build();
    l.setPower(true);
    l.run(0.5);
    expect(wiringIssues(l), isEmpty, reason: wiringIssues(l).map((i) => i.title).join(' | '));
    press(l, 'S1');
    l.run(0.5);
    expect(wiringIssues(l), isEmpty, reason: wiringIssues(l).map((i) => i.title).join(' | '));
  });

  test('reversing: the reference circuit has no errors, and the interlock is explained', () {
    final l = circuitById('c_rev')!.build();
    l.setPower(true);
    l.run(0.5);
    expect(wiringIssues(l).where((i) => i.error), isEmpty, reason: wiringIssues(l).map((i) => i.title).join(' | '));
    press(l, 'S1');
    expect(l['K1'].s.on, isTrue);
    l.actuate('S2', 'press', true);
    final issues = wiringIssues(l);
    expect(issues.where((i) => i.error), isEmpty, reason: issues.map((i) => i.title).join(' | '));
    final k2 = issues.firstWhere((i) => i.subject == 'K2');
    expect(k2.why, contains('K1'));
    expect(k2.why, contains('21-22'));
  });

  test('reversing without the electrical interlock: phase-to-phase short risk is an error', () {
    final l = circuitById('c_rev')!.build();
    l.wires.removeWhere((w) => {'K1.14 K2.21', 'K2.22 K1.A1'}.contains('${w.a} ${w.b}'));
    l.wires.add(Wire('K1.14', 'K1.A1'));
    l.mech.clear();
    l.setPower(true);
    l.run(0.5);
    final issues = wiringIssues(l);
    final il = issues.where((i) => i.title.contains('قصر بين الفازات')).toList();
    expect(il, isNotEmpty, reason: issues.map((i) => i.title).join(' | '));
    expect(il.first.error, isTrue);
    expect(il.first.fix, contains('21-22'));
  });

  test('a coil wired after another contactor\'s holding contact is called out with the fix', () {
    final l = circuitById('c_rev')!.build();
    // K2 fed from K1's holding contact instead of its own start/hold
    l.wires.removeWhere((w) => {'S2.14 K2.14', 'K2.14 K1.21'}.contains('${w.a} ${w.b}'));
    l.wires.add(Wire('K1.14', 'K1.21'));
    l.setPower(true);
    l.run(0.5);
    l.actuate('S2', 'press', true);
    final issues = wiringIssues(l);
    final k2 = issues.where((i) => i.subject == 'K2').toList();
    expect(k2, isNotEmpty, reason: issues.map((i) => i.title).join(' | '));
    expect(k2.first.why, contains('K1 13-14'));
    expect(k2.first.fix, contains('13-14'));
  });
}
