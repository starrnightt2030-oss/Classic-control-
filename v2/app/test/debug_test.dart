import 'package:classic_control/lab/exercise.dart';
import 'package:classic_control/lab/model.dart';
import 'package:classic_control/sim/circuits.dart';
import 'package:classic_control/sim/engine.dart';
import 'package:classic_control/sim/plant.dart';
import 'package:flutter_test/flutter_test.dart';

Lab wired(String id) {
  final e = buildExercise(circuitById(id)!);
  for (final w in e.reference) {
    e.doc.wires.add(LabWire(w.a, w.b, 'rd'));
  }
  return e.doc.toLab()..setPower(true);
}

void press(Lab l, String id) {
  l.actuate(id, 'press', true);
  l.run(0.3);
  l.actuate(id, 'press', false);
}

// ignore: avoid_print
void p(Object o) => print(o);

void main() {
  test('debug bottle3', () {
    final l = wired('l_bottle3');
    press(l, 'S1');
    for (var i = 0; i < 400; i++) {
      l.run(0.1);
      final pl = l.plants['W1'] as Bottle3Plant;
      if (i % 4 == 0) {
        p('t=${(i / 10).toStringAsFixed(1)} K1=${l['K1'].s.on} M1=${l['M1'].s.mode} KT1=${l['KT1'].s.on}/${l['KT1'].s.sw} KC1=${l['KC1'].s.cnt} ms=${l['W1'].s.ms[0]} '
            'cv=${l['W1'].s.cv} b=${pl.bottles.map((b) => '${b.s.toStringAsFixed(2)}:${pl.done[b.id] ?? 0}:${b.fill.toStringAsFixed(1)}').join(' ')} n=${pl.count}');
      }
    }
  });
  test('debug incline', () {
    final l = wired('l_incline');
    press(l, 'S1');
    l.run(12);
    final pl = l.plants['W1'] as InclinePlant;
    pl.jam = true;
    for (var i = 0; i < 100; i++) {
      l.run(0.1);
      if (i % 3 == 0) {
        p('t=${(i / 10).toStringAsFixed(1)} KA1=${l['KA1'].s.on} K1=${l['K1'].s.on} KA2=${l['KA2'].s.on} KT1=${l['KT1'].s.on}/${l['KT1'].s.el.toStringAsFixed(1)}/${l['KT1'].s.sw} '
            'KT2=${l['KT2'].s.on}/${l['KT2'].s.el.toStringAsFixed(1)}/${l['KT2'].s.sw} ms=${l['W1'].s.ms[0]} ang=${pl.angle.toStringAsFixed(0)} cv=${l['W1'].s.cv} n=${pl.count}');
      }
    }
  });
}
