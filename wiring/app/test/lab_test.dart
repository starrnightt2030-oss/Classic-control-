import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:wiring_academy/sim/model.dart';
import 'package:wiring_academy/sim/sizing.dart';
import 'package:wiring_academy/sim/solver.dart';

Part p(String id, Kind k, {int watts = 0, int rating = 10, bool on = false}) => Part(id, k, Offset.zero, watts: watts > 0 ? watts : defaultWatts(k), rating: rating, on: on);

/// supply -> 2P breaker -> DP switch -> water heater, plus a lighting circuit with a PIR
Sim house({int heaterA = 20, double sec = 4}) {
  final s = Sim(parts: [
    p('G1', Kind.supply),
    p('Q1', Kind.mcb2, rating: heaterA),
    p('S1', Kind.dpsw, on: true),
    p('WH1', Kind.heater, watts: 3000),
    p('Q2', Kind.mcb, rating: 10),
    p('B1', Kind.pir, on: true),
    p('E1', Kind.lamp, watts: 100),
    p('NB1', Kind.nbar),
  ], wires: [
    Wire('G1.L', 'Q1.Li', WireColor.brown, sec: sec),
    Wire('G1.N', 'Q1.Ni', WireColor.blue, sec: sec),
    Wire('Q1.Lo', 'S1.Li', WireColor.brown, sec: sec),
    Wire('Q1.No', 'S1.Ni', WireColor.blue, sec: sec),
    Wire('S1.Lo', 'WH1.L', WireColor.brown, sec: sec),
    Wire('S1.No', 'WH1.N', WireColor.blue, sec: sec),
    Wire('G1.L', 'Q2.in', WireColor.brown),
    Wire('Q2.out', 'B1.L', WireColor.brown),
    Wire('G1.N', 'NB1.n1', WireColor.blue),
    Wire('NB1.n2', 'B1.N', WireColor.blue),
    Wire('B1.O', 'E1.L', WireColor.black),
    Wire('NB1.n3', 'E1.N', WireColor.blue),
  ], power: true);
  return s;
}

void main() {
  test('new parts have sprites and terminals', () {
    for (final k in [Kind.mcb2, Kind.dpsw, Kind.heater, Kind.fan, Kind.fanreg, Kind.exhaust, Kind.pir, Kind.photocell]) {
      final t = partTypes[k]!;
      expect(t.terms, isNotEmpty, reason: k.name);
      expect(t.size.width, greaterThan(0));
    }
  });

  test('heater on a 2P breaker and DP switch works, PIR switches the lamp', () {
    final s = house();
    var r = simulate(s);
    expect(r.run['WH1'], closeTo(1, .05));
    expect(r.lamp['E1'], closeTo(1, .05));
    s.part('B1')!.on = false;
    s.part('S1')!.on = false;
    r = simulate(s);
    expect(r.run['WH1'], isNull);
    expect(r.lamp['E1'] ?? 0, lessThan(.01));
  });

  test('3 kW heater trips a 10 A breaker', () {
    final s = house(heaterA: 10);
    final r = simulate(s);
    expect(r.newlyTripped, contains('Q1'));
  });

  test('sizing: 3 kW heater = 13.6 A -> 20 A breaker, 4 mm²', () {
    final list = sizeCircuits(house());
    final q1 = list.firstWhere((c) => c.breaker.id == 'Q1');
    expect(q1.amps, closeTo(3000 / 220, .01));
    expect(q1.breakerA, 20);
    expect(q1.section, 4.0);
    expect(q1.ok, isTrue, reason: q1.warnings.join('\n'));
    final q2 = list.firstWhere((c) => c.breaker.id == 'Q2');
    expect(q2.loads.map((l) => l.id), ['E1']);
    expect(q2.breakerA, 6);
    expect(q2.section, 1.5);
  });

  test('sizing warns about thin cable on a big breaker', () {
    final list = sizeCircuits(house(sec: 1.5));
    final q1 = list.firstWhere((c) => c.breaker.id == 'Q1');
    expect(q1.ok, isFalse);
    expect(q1.warnings.join(), contains('1.5'));
  });

  test('long cable raises the section for voltage drop', () {
    final s = house();
    s.part('Q1')!.len = 100;
    final q1 = sizeCircuits(s).firstWhere((c) => c.breaker.id == 'Q1');
    expect(q1.section, greaterThan(4.0));
    expect(q1.dropPct, lessThanOrEqualTo(q1.dropLimit));
  });

  test('json round trip keeps section and cable length', () {
    final s = house();
    s.part('Q1')!.len = 33;
    final c = Sim.fromJson(s.toJson());
    expect(c.part('Q1')!.len, 33);
    expect(c.wires.first.sec, 4.0);
  });
}
