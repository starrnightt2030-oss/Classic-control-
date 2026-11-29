import 'package:cc_keygen/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the PIN pad types digits and allows done from four', (t) async {
    var pin = '';
    var done = false;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: StatefulBuilder(builder: (c, set) => PinPad(value: pin, onChanged: (v) => set(() => pin = v), onDone: () => done = true)))));
    for (final d in ['1', '2', '3']) {
      await t.tap(find.text(d));
      await t.pump();
    }
    await t.tap(find.byIcon(Icons.check_rounded));
    expect(done, isFalse);
    await t.tap(find.text('4'));
    await t.pump();
    expect(pin, '1234');
    await t.tap(find.byIcon(Icons.check_rounded));
    expect(done, isTrue);
  });
}
