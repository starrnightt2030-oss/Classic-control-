import 'package:classic_control/sim/check.dart';
import 'package:classic_control/sim/circuits.dart';
import 'package:classic_control/sim/engine.dart';
import 'package:flutter_test/flutter_test.dart';

/// every ready circuit, idle and with each start button pressed in turn: the wiring check
/// must find nothing wrong in the reference wiring
void main() {
  test('reference circuits show no wiring problems', () {
    final bad = <String>[];
    for (final c in [...kCircuits, ...kLineCircuits]) {
      final l = c.build();
      l.setPower(true);
      l.run(0.6);
      void look(String when) {
        for (final i in wiringIssues(l)) {
          bad.add('${c.id} [$when] ${i.error ? 'ERR' : 'info'}: ${i.title} | ${i.why}');
        }
      }

      look('idle');
      for (final b in l.comps.where((x) => x.type == 'pb_no').map((x) => x.id).toList()) {
        l.actuate(b, 'press', true);
        l.run(0.2);
        look('press $b');
        l.actuate(b, 'press', false);
        l.run(1.5);
        look('after $b');
      }
    }
    // ignore: avoid_print
    for (final b in bad) print('CHECK $b');
    expect(bad.where((b) => b.contains(' ERR: ')), isEmpty);
  });
}
