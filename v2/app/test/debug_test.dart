import 'package:classic_control/lab/exercise.dart';
import 'package:classic_control/lab/model.dart';
import 'package:classic_control/sim/circuits.dart';
import 'package:classic_control/sim/engine.dart';
import 'package:classic_control/sim/plant.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('debug pack2 timeline', () {
    final e = buildExercise(circuitById('l_pack2')!);
    for (final w in e.reference) {
      e.doc.wires.add(LabWire(w.a, w.b, 'rd'));
    }
    final l = e.doc.toLab()..setPower(true);
    l.actuate('S1', 'press', true);
    l.run(0.3);
    l.actuate('S1', 'press', false);
    for (var i = 0; i < 300; i++) {
      l.run(0.1);
      final p = l.plants['W1'] as Pack2Plant;
      final w = l['W1'];
      if (i % 5 == 0) {
        // ignore: avoid_print
        print('t=${(i / 10).toStringAsFixed(1)} K1=${l['K1'].s.on} K2=${l['K2'].s.on} KA1=${l['KA1'].s.on} M1=${l['M1'].s.mode}/${l['M1'].s.spd.toStringAsFixed(2)} '
            'KC1=${l['KC1'].s.cnt} sw=${l['KC1'].s.sw} on=${l['KC1'].s.on} v=${l['KC1'].s.v.toStringAsFixed(0)} rst=${l['KC1'].s.rst} ms=${w.s.ms.take(2).toList()} '
            'items=${p.items.map((b) => b.s.toStringAsFixed(2)).join(",")} cartons=${p.cartons.map((c) => "${c.s.toStringAsFixed(2)}:${c.items}").join(",")} n=${p.count}');
      }
    }
  });
}
