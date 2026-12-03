// A drawn schematic mounted on the panel: every ready schematic, converted, behaves like
// its ready-made panel when the buttons are pressed.
import 'package:classic_control/lab/exercise.dart';
import 'package:classic_control/lab/from_schem.dart';
import 'package:classic_control/lab/model.dart';
import 'package:classic_control/schem/ladder.dart';
import 'package:classic_control/sim/circuits.dart';
import 'package:classic_control/sim/engine.dart';
import 'package:flutter_test/flutter_test.dart';

LabDoc wired(Circuit c) {
  final e = buildExercise(c);
  for (final w in e.reference) {
    e.doc.wires.add(LabWire(w.a, w.b, w.power ? 'br' : 'rd'));
  }
  return e.doc;
}

/// motors and lamps after each button press: what the panel does
String behaviour(Lab l) {
  final out = StringBuffer();
  void snap(String when) {
    out.write('[$when]');
    for (final c in l.comps.where((c) => c.type == 'motor').toList()..sort((a, b) => a.id.compareTo(b.id))) {
      out.write('${c.id}:${c.s.mode}${c.s.dir};');
    }
  }

  l.setPower(true);
  l.run(0.8);
  snap('idle');
  final starts = [for (final c in l.comps) if (c.type == 'pb_no') c.id]..sort();
  final stops = [for (final c in l.comps) if (c.type == 'pb_nc') c.id]..sort();
  for (final b in [...starts, ...stops]) {
    l.actuate(b, 'press', true);
    l.run(0.3);
    l.actuate(b, 'press', false);
    l.run(6);
    snap(b);
  }
  return out.toString();
}

void main() {
  test('ready schematics converted to the panel run like the ready panels', () {
    final report = <String>[];
    var same = 0, tried = 0;
    for (final c in kCircuits) {
      final ready = readyById(c.id);
      if (ready == null) continue;
      final res = schemToPanel(ready.build(), title: c.short);
      expect(res.circuit, isNotNull, reason: '${c.id}: ${res.warnings}');
      tried++;
      final d = res.circuit!;
      // the cart starts where the ready panel's does
      final drawn = Circuit(id: d.id, group: d.group, title: d.title, short: d.short, desc: d.desc, tip: d.tip, parts: d.parts, wires: d.wires, mech: d.mech, track: d.track, trackStart: c.trackStart, tasks: d.tasks);
      final a = behaviour(wired(c).toLab()), b = behaviour(wired(drawn).toLab());
      if (a == b) {
        same++;
      } else {
        report.add('${c.id} differs\n  ready: $a\n  drawn: $b\n  notes: ${res.warnings}');
      }
    }
    // ignore: avoid_print
    for (final r in report) print(r);
    // ignore: avoid_print
    print('same behaviour: $same / $tried');
    expect(tried, greaterThan(10));
    expect(same, tried);
  });
}
