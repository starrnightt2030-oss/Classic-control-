import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wiring_academy/services/progress.dart';
import 'package:wiring_academy/theme.dart';
import 'package:wiring_academy/ui/lab/lab_page.dart';

void main() {
  for (final size in const [Size(412, 860), Size(1366, 800)]) {
    testWidgets('open lab fills the screen ${size.width.toInt()}x${size.height.toInt()}', (t) async {
      SharedPreferences.setMockInitialValues({});
      await Progress.i.load();
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(theme: buildTheme(), home: const Directionality(textDirection: TextDirection.rtl, child: LabPage())));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(InteractiveViewer), findsOneWidget);
      final box = t.getSize(find.byType(InteractiveViewer));
      expect(box, size);
      await t.pumpWidget(const SizedBox());
    });
  }
}
