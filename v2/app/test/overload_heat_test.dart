// The overload feels a low setting: the motor warms up step by step, then it trips.
import 'package:classic_control/sim/circuits.dart';
import 'package:classic_control/sim/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Lab running() {
    final l = circuitById('c_dol')!.build()..setPower(true);
    l.run(0.5);
    l.actuate('S1', 'press', true);
    l.run(0.3);
    l.actuate('S1', 'press', false);
    l.run(3);
    return l;
  }

  test('set at the motor current: a start warms it, then it cools and never trips', () {
    final l = running();
    l.run(30);
    expect(l['F2'].s.trip, isFalse);
    expect(l['M1'].s.heat, lessThan(100), reason: 'warm but well below the trip point');
  });

  test('turned down while running: the heat climbs through the colours, then it trips', () {
    final l = running();
    l['F2'].p['set'] = 7.2; // ~15 % below the motor's 8.5 A
    final seen = <double>[];
    var t = 0.0;
    while (!l['F2'].s.trip && t < 60) {
      l.run(1);
      t += 1;
      seen.add(l['M1'].s.heat);
    }
    expect(l['F2'].s.trip, isTrue);
    expect(t, inInclusiveRange(3, 25), reason: 'tripped after $t s');
    expect(seen.where((h) => h > 50 && h < 140), isNotEmpty, reason: 'warming was visible on the way');
    l.run(1);
    expect(l['M1'].s.mode, 'off', reason: '95-96 opened and the contactor dropped');
  });
}
