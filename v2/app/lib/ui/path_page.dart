// The certificate path: six levels of panel exercises (and a troubleshooting exam), each
// opening when the one before it is done; at the end, a PDF certificate with the name.
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import '../app_info.dart';
import '../lab/exam.dart';
import '../lab/lab_page.dart';
import '../services/export_service.dart';
import '../services/progress.dart';
import '../sim/circuits.dart';
import 'theme.dart';

class PathPage extends StatefulWidget {
  const PathPage({super.key});
  @override
  State<PathPage> createState() => _PathPageState();
}

class _PathPageState extends State<PathPage> {
  final pr = Progress.instance;

  @override
  void initState() {
    super.initState();
    pr.addListener(_changed);
    pr.load();
  }

  @override
  void dispose() {
    pr.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) setState(() {});
  }

  void _exam() {
    showExamMenu(context, onStart: (spec, name) => _open(LabPage(exam: spec, examName: name)));
  }

  @override
  Widget build(BuildContext context) {
    final frac = pr.stepsAll == 0 ? 0.0 : pr.stepsDone / pr.stepsAll;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
      Container(
        padding: const EdgeInsets.all(16),
        decoration: panelBox(radius: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(pr.allDone ? Icons.workspace_premium_rounded : Icons.route_rounded, color: CC.gold, size: 28),
            const SizedBox(width: 10),
            Expanded(
                child: Text(pr.allDone ? 'أكملت المسار! استخرج شهادتك' : 'مسار الشهادة',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
            Text('${pr.stepsDone}/${pr.stepsAll}', style: const TextStyle(fontFamily: CC.mono, color: CC.gold, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 8),
          const Text(
              'نفّذ كل تمرين على اللوحة بنفسك: وصّله من المخطط، وشغّله، وأنجز مهامه دون عرض الحل. كل مستوى يفتح بعد إتمام الذي قبله، وفي النهاية تحصل على شهادة PDF باسمك.',
              style: TextStyle(color: CC.text2, height: 1.6, fontSize: 13)),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: frac, minHeight: 8, backgroundColor: CC.line, color: CC.gold),
          ),
          if (pr.allDone) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: CC.gold, foregroundColor: const Color(0xFF1C0E00)),
                onPressed: () => makeCertificate(context),
                icon: const Icon(Icons.picture_as_pdf_rounded),
                label: const Text('استخرج الشهادة', style: TextStyle(fontWeight: FontWeight.w800))),
          ],
        ]),
      ),
      const SizedBox(height: 14),
      for (var i = 0; i < kPathLevels.length; i++) _level(i),
    ]);
  }

  Widget _level(int i) {
    final l = kPathLevels[i];
    final open = pr.levelOpen(i), done = pr.levelDone(l);
    return Opacity(
      opacity: open ? 1 : 0.55,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        decoration: panelBox(radius: 16, border: done ? CC.green : CC.line),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(done ? Icons.check_circle_rounded : (open ? Icons.radio_button_unchecked_rounded : Icons.lock_rounded),
                color: done ? CC.green : (open ? CC.accentSoft : CC.muted)),
            const SizedBox(width: 8),
            Expanded(child: Text(l.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
          ]),
          Padding(padding: const EdgeInsets.fromLTRB(32, 2, 0, 6), child: Text(l.about, style: const TextStyle(color: CC.muted, fontSize: 12.5))),
          if (l.circuits.isEmpty)
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.only(right: 24),
              enabled: open,
              leading: Icon(pr.bestExam >= kExamPass ? Icons.verified_rounded : Icons.assignment_turned_in_rounded,
                  color: pr.bestExam >= kExamPass ? CC.green : CC.gold),
              title: Text(pr.bestExam > 0 ? 'أفضل درجة: ${pr.bestExam} من 100' : 'امتحان الأعطال'),
              trailing: const Icon(Icons.chevron_left_rounded),
              onTap: open ? _exam : null,
            ),
          for (final id in l.circuits)
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.only(right: 24),
              enabled: open,
              leading: Icon(pr.done.containsKey(id) ? Icons.check_rounded : Icons.bolt_rounded, color: pr.done.containsKey(id) ? CC.green : CC.accentSoft),
              title: Text(circuitById(id)?.short ?? id),
              subtitle: pr.done.containsKey(id) ? Text('أُنجز ${pr.done[id]}', style: const TextStyle(color: CC.muted, fontSize: 11.5)) : null,
              trailing: const Icon(Icons.chevron_left_rounded),
              onTap: open ? () => _open(LabPage(exercise: id)) : null,
            ),
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------------ certificate
String _certCheck(String name, String date) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode('cc-cert-1|${name.trim()}|$date')) {
    h ^= b;
    h = (h * 0x01000193) & 0xffffffff;
  }
  const a = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
  return List.generate(8, (i) => a[(h >> (i * 4)) & 31]).join();
}

Future<void> makeCertificate(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  final ctrl = TextEditingController(text: prefs.getString('exam_name') ?? '');
  if (!context.mounted) return;
  final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
            title: const Text('الاسم على الشهادة'),
            content: TextField(controller: ctrl, autofocus: true, decoration: const InputDecoration(hintText: 'اسمك كاملًا')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('استخرج')),
            ],
          ));
  if (name == null || name.isEmpty) return;
  await prefs.setString('exam_name', name);
  final date = DateTime.now().toIso8601String().substring(0, 10);
  final png = await _certificatePng(name, date, Progress.instance.bestExam);
  final doc = pw.Document(title: 'شهادة إتمام · ${AppInfo.brandEn}', author: AppInfo.brandEn);
  doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Image(pw.MemoryImage(png), fit: pw.BoxFit.cover)));
  await ExportService.deliverBytes(await doc.save(), 'ControlAcademy_Certificate.pdf', mime: 'application/pdf', text: 'شهادة إتمام مسار التحكم الكلاسيكي');
}

/// the certificate drawn with Flutter (Arabic shaped right), A4 landscape at 150 dpi
Future<Uint8List> _certificatePng(String name, String date, int exam) async {
  const w = 1754.0, h = 1240.0;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec, const Rect.fromLTWH(0, 0, w, h));
  c.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFF0A1428));
  final gold = const Color(0xFFF5B83D), cyan = const Color(0xFF22D3EE);
  c.drawRect(const Rect.fromLTWH(40, 40, w - 80, h - 80), Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 6
    ..color = gold);
  c.drawRect(const Rect.fromLTWH(62, 62, w - 124, h - 124), Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..color = cyan.withValues(alpha: 0.6));
  // circuit-like corner traces
  final trace = Paint()
    ..color = cyan.withValues(alpha: 0.25)
    ..strokeWidth = 3
    ..style = PaintingStyle.stroke;
  for (final s in [1.0, -1.0]) {
    final x0 = s > 0 ? 90.0 : w - 90;
    final p = Path()
      ..moveTo(x0, 220)
      ..lineTo(x0, 120)
      ..lineTo(x0 + s * 220, 120);
    c.drawPath(p, trace);
    c.drawCircle(Offset(x0 + s * 220, 120), 8, Paint()..color = cyan.withValues(alpha: 0.4));
  }
  try {
    final data = await rootBundle.load('assets/images/logo_small.webp');
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(), targetWidth: 170);
    final img = (await codec.getNextFrame()).image;
    c.drawImage(img, Offset(w / 2 - img.width / 2, 110), Paint());
  } catch (_) {}
  void text(String t, double y, double size, Color col, {FontWeight wt = FontWeight.w600, String family = 'Cairo', double maxW = w - 260}) {
    final tp = TextPainter(
        text: TextSpan(text: t, style: TextStyle(fontFamily: family, fontSize: size, color: col, fontWeight: wt, height: 1.4)),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.center)
      ..layout(maxWidth: maxW);
    tp.paint(c, Offset(w / 2 - tp.width / 2, y));
  }

  text('${AppInfo.brandAr} · ${AppInfo.brandEn}', 300, 30, cyan);
  text('شهادة إتمام', 360, 84, gold, wt: FontWeight.w800);
  text('تشهد الأكاديمية بأن', 500, 32, const Color(0xFFB9C6DE));
  text(name, 560, 76, Colors.white, wt: FontWeight.w800);
  c.drawLine(Offset(w / 2 - 380, 680), Offset(w / 2 + 380, 680), Paint()
    ..color = gold.withValues(alpha: 0.7)
    ..strokeWidth = 2);
  text('أتمّ مسار التحكم الكلاسيكي في المحركات الكهربائية على اللوحة الافتراضية:', 705, 30, const Color(0xFFE6EEF9));
  text('${kPathLevels.where((l) => l.circuits.isNotEmpty).map((l) => l.title.split('·').last.trim()).join(' · ')}', 760, 28, const Color(0xFFB9C6DE));
  text('${kPathLevels.fold<int>(0, (a, l) => a + l.circuits.length)} تمرينًا موصّلًا بيده ومُشغّلًا، وامتحان أعطال بدرجة $exam من 100', 815, 28, const Color(0xFFB9C6DE));
  text('التاريخ: $date', 930, 28, const Color(0xFFE6EEF9));
  text('كود التحقق: ${_certCheck(name, date)}', 985, 26, gold, family: CC.mono);
  text('control-academy.pages.dev', 1080, 24, cyan, family: CC.mono);
  final pic = rec.endRecording();
  final im = await pic.toImage(w.toInt(), h.toInt());
  final bytes = await im.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

/// for tests: the same check the certificate prints
@visibleForTesting
String certificateCheck(String name, String date) => _certCheck(name, date);
