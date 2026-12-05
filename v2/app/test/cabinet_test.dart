// Closed-panel training: the cabinet plate with its trunking, the wires laid into the
// ducts, the door's front layout, and the state kept across a save.
import 'package:classic_control/lab/cabinet.dart';
import 'package:classic_control/lab/catalog.dart';
import 'package:classic_control/lab/lab_page.dart';
import 'package:classic_control/lab/model.dart';
import 'package:classic_control/lab/tidy.dart';
import 'package:classic_control/lines/lines.dart';
import 'package:classic_control/sim/circuits.dart';
import 'package:classic_control/sim/plant.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

LabDoc wiredCabinet(String id) {
  final e = buildCabinet(circuitById(id)!);
  for (final w in e.reference) {
    e.doc.wires.add(LabWire(w.a, w.b, 'rd'));
  }
  return e.doc;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await Sprites.load();
  });

  test('the cabinet lines are ready production lines', () {
    for (final id in kCabinetLines) {
      expect(kLines.any((l) => l.circuit == id), isTrue, reason: id);
      expect(circuitById(id), isNotNull, reason: id);
    }
  });

  for (final id in kCabinetLines) {
    group(id, () {
      test('plate: ducts round every row, none over a device, door shut at the start', () {
        final d = buildCabinet(circuitById(id)!).doc;
        expect(d.cab, 'closed');
        expect(d.ducted, isFalse);
        final ducts = d.ductRects;
        expect(ducts.where((r) => r.height > r.width).length, 2, reason: 'one down each side');
        expect(ducts.where((r) => r.width > r.height).length, greaterThanOrEqualTo(3), reason: 'above, between and below the rows');
        for (final r in ducts) {
          expect(Rect.fromLTWH(0, 0, d.plateW, d.plateH).contains(r.topLeft) && r.right <= d.plateW && r.bottom <= d.plateH, isTrue,
              reason: 'duct $r on the plate');
          for (final p in d.parts) {
            if (p.structural) continue;
            expect(p.rect.overlaps(r), isFalse, reason: '${p.id} sits on a duct');
          }
        }
        // every device that was on the plate is still on it, the rest on the bench
        for (final p in d.parts.where((p) => !p.structural)) {
          final onPlate = p.rect.left < d.plateW;
          expect(onPlate ? p.rect.right <= d.plateW : p.rect.left >= d.plateW, isTrue, reason: '${p.id} straddles the plate edge');
        }
      });

      test('the wires laid into the trunking: square, round the parts, mostly inside the ducts', () {
        final d = wiredCabinet(id);
        final n = tidyWires(d, ducts: d.ductRects);
        // (a few reference ends are names the engine resolves itself, with no lug drawn)
        final drawn = d.wires.where((w) => d.termPos(w.a) != null && d.termPos(w.b) != null).toList();
        expect(n, drawn.length, reason: 'every wire found a way');
        var inDuct = 0.0, total = 0.0;
        for (final w in drawn) {
          final r = [d.termPos(w.a)!, ...w.pts, d.termPos(w.b)!];
          for (var k = 0; k + 1 < r.length; k++) {
            final p = r[k], q = r[k + 1];
            expect((p.dx - q.dx).abs() < 0.01 || (p.dy - q.dy).abs() < 0.01, isTrue, reason: '${w.a}-${w.b} leg $k square');
            for (var t = 0.0; t <= 1.0; t += 0.05) {
              final s = Offset.lerp(p, q, t)!;
              final len = (q - p).distance * 0.05;
              if (s.dx > d.plateW) continue; // across to the bench
              total += len;
              if (d.ductRects.any((r) => r.inflate(0.5).contains(s))) inDuct += len;
            }
          }
        }
        expect(inDuct / total, greaterThan(0.6), reason: 'the runs on the plate go along the trunking (${(inDuct / total * 100).round()} %)');
      });

      test('the door front: every door device has its own place on the shut door', () {
        final d = buildCabinet(circuitById(id)!).doc;
        final f = cabinetFront(d);
        final devs = [for (final p in d.parts) if (onDoor(d, p)) p.id];
        expect(devs, isNotEmpty);
        expect(f.faces.keys.toSet(), devs.toSet());
        final fixed = [f.nameplate, f.handle, f.isolator, f.voltmeter, f.ammeter];
        final rects = [...f.faces.values, ...fixed];
        for (var i = 0; i < rects.length; i++) {
          expect(f.door.contains(rects[i].topLeft) && f.door.contains(rects[i].bottomRight), isTrue, reason: 'on the door: ${rects[i]}');
          for (var j = i + 1; j < rects.length; j++) {
            expect(rects[i].overlaps(rects[j]), isFalse, reason: '${rects[i]} and ${rects[j]} overlap');
          }
        }
      });
    });
  }

  test('the closed panel keeps its state and its vertical ducts across a save', () {
    final d = wiredCabinet('l_belt');
    tidyWires(d, ducts: d.ductRects);
    d
      ..ducted = true
      ..cab = 'open';
    final r = LabDoc.fromJsonString(d.toJsonString());
    expect(r.cab, 'open');
    expect(r.ducted, isTrue);
    expect(r.ductRects, d.ductRects);
    expect(r.wires.map((w) => w.pts.length).toList(), d.wires.map((w) => w.pts.length).toList());
    // an ordinary plate stays ordinary
    final plain = LabDoc.fromJsonString(LabDoc().toJsonString());
    expect(plain.cab, '');
    expect(plain.ducted, isFalse);
  });

  test('the cabinet is wired like the line\'s exercise: the reference runs the belt', () {
    final d = wiredCabinet('l_belt');
    final l = d.toLab()..setPower(true);
    l.actuate('S1', 'press', true);
    l.run(0.3);
    l.actuate('S1', 'press', false);
    l.run(1.5);
    expect(l['K1'].s.on, isTrue);
  });

  testWidgets('the closed panel opens, refuses to shut on bad wiring, and opens again from a save', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.binding.setSurfaceSize(const Size(1600, 1000));
    await t.pumpWidget(const MaterialApp(home: LabPage(exercise: 'l_belt', cabinet: true)));
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(t.takeException(), isNull);
    expect(find.text('افتح اللوحة'), findsOneWidget);
    expect(find.text('اقفل اللوحة'), findsNothing);
    // the opening hint sits over the toolbar for a few seconds
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    await t.tap(find.text('افتح اللوحة'));
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('اقفل اللوحة'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    // no wires yet: the door stays open and the check shows what is missing
    await t.tap(find.text('اقفل اللوحة'));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('اقفل اللوحة'), findsOneWidget);
    expect(find.text('نتيجة فحص التوصيل'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    final saved = (await SharedPreferences.getInstance()).getString('lab_cab_l_belt');
    expect(saved, isNotNull);
    expect(LabDoc.fromJsonString(saved!).cab, 'open');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  test('the tank\'s draw follows the slider', () {
    final a = Tank2Plant()..draw = 0, b = Tank2Plant()..draw = 0.05;
    final io = _Io();
    for (var i = 0; i < 20; i++) {
      a.step(0.1, io);
      b.step(0.1, io);
    }
    expect(a.level, closeTo(0.5, 1e-9));
    expect(b.level, lessThan(0.5));
  });
}

class _Io implements PlantIo {
  @override
  double motor(String tag) => 0;
  @override
  bool on(String tag) => false;
  @override
  void sense(String tag, bool active) {}
  @override
  bool has(String tag) => true;
}
