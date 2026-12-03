import 'dart:convert';
import 'dart:ui' as ui;
import 'package:classic_control/lab/paint.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dial preview', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final out = <String>[];
    for (final (n, v, m, u) in [('voltmeter', 230.0, 500.0, 'V'), ('ammeter', 17.0, 60.0, 'A')]) {
      final data = await rootBundle.load('assets/panel/$n.webp');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(), targetWidth: 300);
      final img = (await codec.getNextFrame()).image;
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.drawImage(img, Offset.zero, Paint());
      MeterDialPainter(v, m, u).paint(c, const Size(300, 300));
      final im = await rec.endRecording().toImage(300, 300);
      final b = await im.toByteData(format: ui.ImageByteFormat.png);
      out.add(base64Encode(b!.buffer.asUint8List()));
    }
    for (var i = 0; i < out.length; i++) {
      final s = out[i];
      for (var k = 0; k < s.length; k += 2000) {
        // ignore: avoid_print
        print('IMG$i:${s.substring(k, k + 2000 > s.length ? s.length : k + 2000)}');
      }
    }
  });
}
