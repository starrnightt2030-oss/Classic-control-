// The «تحديث مطلوب» screen closes itself when a later check finds the new program
// comes as a small code patch after all (it used to stay open, asking for the APK).
import 'package:classic_control/services/update_service.dart';
import 'package:classic_control/ui/update_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the update screen closes when the update turns out to be a code patch', (t) async {
    const info = UpdateInfo(build: 90, version: '2.3.0', sha: '', notes: 'جديد', tag: 'v2-app-build-90', repo: 'x/y');
    final svc = UpdateService.instance;
    svc.status.value = const UpdateStatus(UpdatePhase.available, info: info);
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () => showUpdateDialog(c, info), child: const Text('open'))))));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('تحديث مطلوب'), findsOneWidget);
    svc.status.value = const UpdateStatus(UpdatePhase.downloading, info: info);
    await t.pumpAndSettle();
    expect(find.text('تحديث مطلوب'), findsOneWidget, reason: 'stays while something downloads');
    svc.status.value = const UpdateStatus(UpdatePhase.restartRequired, info: info);
    await t.pumpAndSettle();
    expect(find.text('تحديث مطلوب'), findsNothing);
    expect(find.text('open'), findsOneWidget, reason: 'only the dialog closed, not the page under it');
    svc.status.value = const UpdateStatus(UpdatePhase.idle);
  });
}
