// Troubleshooting exam: codes, picking faults that show, scoring, and the exam screen.
import 'package:classic_control/lab/exam.dart';
import 'package:classic_control/lab/lab_page.dart';
import 'package:classic_control/lab/machine_sprites.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await MachineSprites.loadAll();
  });

  test('an exam code round-trips and a changed character is refused', () {
    const s = ExamSpec(circuit: 19, faults: 3, minutesIdx: 2, hard: true, seed: 0x2abcdef);
    final code = s.code;
    expect(RegExp(r'^EX-[2-9A-HJ-NP-Z]{5}-[2-9A-HJ-NP-Z]{5}$').hasMatch(code), isTrue, reason: code);
    final p = ExamSpec.parse(code.toLowerCase().replaceAll('-', ' '))!;
    expect([p.circuit, p.faults, p.minutesIdx, p.hard, p.seed], [19, 3, 2, true, 0x2abcdef]);
    expect(p.circuitId, 'c_sd');
    final bad = code.substring(0, 6) + (code[6] == 'A' ? 'B' : 'A') + code.substring(7);
    expect(ExamSpec.parse(bad), isNull);
    expect(ExamSpec.parse('EX-123'), isNull);
    expect(resultCheck(code, 'أحمد', 80), resultCheck(code, ' أحمد ', 80));
    expect(resultCheck(code, 'أحمد', 80), isNot(resultCheck(code, 'أحمد', 90)));
  });

  test('faults are the same for the same code, and each one shows on the panel', () {
    for (final id in ['c_dol', 'c_rev', 'c_sd', 'c_seq_time', 'l_belt']) {
      final i = kExamCircuitIds.indexOf(id);
      for (final n in [1, 2, 3]) {
        final spec = ExamSpec(circuit: i, faults: n, minutesIdx: 0, hard: false, seed: 4242 + n);
        final d = examDoc(spec);
        final a = pickFaults(d, n, spec.seed), b = pickFaults(examDoc(spec), n, spec.seed);
        expect(a, isNotEmpty, reason: '$id×$n');
        expect([for (final f in a) f.describe(d)], [for (final f in b) f.describe(d)], reason: 'deterministic $id×$n');
        final clean = panelSignature(d, const []);
        for (final f in a) {
          expect(panelSignature(d, [f]), isNot(clean), reason: '$id: ${f.describe(d)} must show');
        }
        if (n == 1) expect(a.length, 1);
      }
    }
  });

  test('scoring: a wrong answer and a hint cost part of that fault', () {
    const spec = ExamSpec(circuit: 0, faults: 2, minutesIdx: 0, hard: false, seed: 77);
    final d = examDoc(spec);
    final r = ExamRun(spec, 'س', pickFaults(d, 2, 77));
    expect(r.faults.length, 2);
    final f0 = r.faults[0], f1 = r.faults[1];
    String t(f) => f.kind == 'wire' ? f.wireKey! : f.partId!;
    expect(r.submit('weld', 'nothing'), isFalse);
    expect(r.submit(f0.kind, t(f0)), isTrue); // 50 × 0.85
    r.hint();
    expect(r.submit(f1.kind, t(f1)), isTrue); // 50 × 0.75
    expect(r.allFound, isTrue);
    expect(r.score, 80);
    expect(r.shareText(d), contains('كود التحقق: ${resultCheck(spec.code, 'س', 80)}'));
  });

  testWidgets('the exam screen starts, runs powered, and is read-only', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(1600, 1000));
    await t.pumpWidget(const MaterialApp(home: LabPage(exam: ExamSpec(circuit: 15, faults: 2, minutesIdx: 0, hard: true, seed: 99), examName: 'متدرب')));
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(t.takeException(), isNull);
    expect(find.textContaining('0/2'), findsWidgets);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}
