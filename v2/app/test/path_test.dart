// The certificate path: levels open in order, the exam level needs a pass, the page draws.
import 'package:classic_control/services/progress.dart';
import 'package:classic_control/sim/circuits.dart';
import 'package:classic_control/ui/path_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('every exercise on the path exists, and levels open one after another', () async {
    SharedPreferences.setMockInitialValues({});
    for (final l in kPathLevels) {
      for (final id in l.circuits) {
        expect(circuitById(id), isNotNull, reason: id);
      }
    }
    final p = Progress.instance;
    await p.load();
    expect(p.levelOpen(0), isTrue);
    expect(p.levelOpen(1), isFalse);
    for (final id in kPathLevels[0].circuits) {
      expect(await p.finish(id), isTrue);
    }
    expect(await p.finish('c_dol'), isFalse, reason: 'counted once');
    expect(p.levelOpen(1), isTrue);
    expect(p.levelDone(kPathLevels.last), isFalse);
    await p.exam(65);
    expect(p.levelDone(kPathLevels.last), isFalse);
    await p.exam(80);
    expect(p.levelDone(kPathLevels.last), isTrue);
    expect(p.allDone, isFalse);
    expect(certificateCheck('أحمد علي', '2026-12-03'), certificateCheck(' أحمد علي ', '2026-12-03'));
  });

  testWidgets('the path page draws', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: PathPage())));
    await t.pump(const Duration(milliseconds: 200));
    expect(t.takeException(), isNull);
    expect(find.textContaining('المستوى 1'), findsOneWidget);
  });
}
