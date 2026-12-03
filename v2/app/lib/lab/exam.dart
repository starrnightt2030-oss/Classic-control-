// Troubleshooting exam: a ready circuit, fully wired, with 1–3 hidden faults. The trainee
// runs it, measures, and names each fault and its place before the time runs out; the
// result is scored out of 100. A trainer makes an exam CODE so every trainee gets the same
// circuit and the same faults, and checks a result's verification code.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../license/native.dart';
import '../services/audio_service.dart';
import '../services/progress.dart';
import '../sim/circuits.dart';
import '../ui/theme.dart';
import 'exercise.dart';
import 'faults.dart';
import 'model.dart';

/// circuits an exam code can name. APPEND ONLY: a code stores the index.
const kExamCircuitIds = [
  'c_dol', 'c_2loc', 'c_2start', 'c_2hand', 'c_ondelay', 'c_offdelay', 'c_stair', 'c_fan_after', 'c_restart_lock', 'c_count', //
  'c_seq_on', 'c_seq_off', 'c_seq_time', 'c_seq_swap', 'c_seq3', 'c_rev', 'c_rev_semi', 'c_rev_auto', 'c_rev_timer', 'c_sd', //
  'c_sd2', 'l_belt', 'l_fan', 'l_press2h', 'l_gate', 'l_crusher', 'l_crane', 'l_oven', 'l_mixer', 'l_fill', //
  'l_sort', 'l_tank2', 'l_washer', 'l_lift', 'l_hpress', 'l_line3', 'l_sort3', 'l_pack2', 'l_cutter', 'l_punch', //
  'l_shutter', 'l_traffic', 'l_chem', 'l_comp', 'l_parking', 'l_tunnel', 'l_bottle3', 'l_incline',
];
const kExamMinutes = [10, 15, 20, 30];
const _b32 = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
const _salt = 'cc-exam-1:Ω7#tq';
const _histKey = 'lab_exam_history_v1';

int _fnv(String s) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(s)) {
    h ^= b;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h;
}

String _enc(int v, int chars) {
  var s = '';
  for (var i = chars - 1; i >= 0; i--) {
    s += _b32[(v >> (i * 5)) & 31];
  }
  return s;
}

class ExamSpec {
  final int circuit; // index in kExamCircuitIds
  final int faults; // 1..3
  final int minutesIdx; // index in kExamMinutes
  final bool hard; // no voltage glow: the meter only
  final int seed; // 26 bits
  final bool practice; // a random self-test, not from a code
  const ExamSpec({required this.circuit, required this.faults, required this.minutesIdx, required this.hard, required this.seed, this.practice = false});

  String get circuitId => kExamCircuitIds[circuit];
  Circuit? get circuitDef => circuitById(circuitId);
  int get minutes => kExamMinutes[minutesIdx];

  int get _body => (circuit << 31) | ((faults - 1) << 29) | (minutesIdx << 27) | ((hard ? 1 : 0) << 26) | seed;

  /// EX-XXXXX-XXXXX: 38 bits of exam + 12 bits of check, in the device-code alphabet
  String get code {
    final body = _body;
    final chk = _fnv('$_salt|$body') & 0xfff;
    final v = (body << 12) | chk;
    final s = _enc(v, 10);
    return 'EX-${s.substring(0, 5)}-${s.substring(5)}';
  }

  static ExamSpec? parse(String text) {
    final t = text.toUpperCase().replaceAll(RegExp(r'[^0-9A-Z]'), '').replaceFirst(RegExp(r'^EX'), '');
    if (t.length != 10) return null;
    var v = 0;
    for (final c in t.split('')) {
      final i = _b32.indexOf(c);
      if (i < 0) return null;
      v = (v << 5) | i;
    }
    final body = v >> 12, chk = v & 0xfff;
    if ((_fnv('$_salt|$body') & 0xfff) != chk) return null;
    final circuit = body >> 31, faults = ((body >> 29) & 3) + 1;
    if (circuit >= kExamCircuitIds.length || faults > 3) return null;
    return ExamSpec(circuit: circuit, faults: faults, minutesIdx: (body >> 27) & 3, hard: ((body >> 26) & 1) == 1, seed: body & 0x3ffffff);
  }

  static ExamSpec random({required int circuit, required int faults, required int minutesIdx, required bool hard, bool practice = false}) =>
      ExamSpec(circuit: circuit, faults: faults, minutesIdx: minutesIdx, hard: hard, seed: math.Random().nextInt(1 << 26), practice: practice);
}

/// 6-character check a trainer can recompute from the exam code, the name and the score
String resultCheck(String examCode, String name, int score) {
  final h = _fnv('$_salt|r|${examCode.toUpperCase()}|${name.trim()}|$score');
  return _enc(h & 0x3fffffff, 6);
}

// ------------------------------------------------------------------ picking faults
/// what the trainee can see and measure while working the panel: every device's state and
/// the phase on every wired terminal, idle and around each push button
String panelSignature(LabDoc doc, List<FaultSession> faults) {
  final l = doc.toLab();
  for (final f in faults) {
    f.applyTo(l);
  }
  final terms = <String>{for (final w in l.wires) ...[w.a, w.b]}.toList()..sort();
  final out = StringBuffer();
  void snap(String when) {
    final n = l.nets ?? l.buildNets();
    out.write('[$when]');
    for (final c in l.comps) {
      final s = c.s;
      final lit = c.type == 'lamp' && s.v > 1 && !s.dead && s.fault != 'lamp_dead';
      out.write('${c.id}:${s.on ? 1 : 0}${s.trip ? 1 : 0}${s.mode}${s.dir}${lit ? 1 : 0}${s.dead ? 1 : 0};');
    }
    for (final t in terms) {
      out.write('${n.phaseOf(t) ?? '-'},');
    }
  }

  l.setPower(true);
  l.run(0.8);
  snap('idle');
  final starts = [for (final c in l.comps) if (c.type == 'pb_no') c.id];
  final stops = [for (final c in l.comps) if (c.type == 'pb_nc') c.id];
  for (final b in starts) {
    l.actuate(b, 'press', true);
    l.run(0.3);
    snap('+$b');
    l.actuate(b, 'press', false);
    l.run(4);
    snap('~$b');
  }
  for (final b in stops) {
    l.actuate(b, 'press', true);
    l.run(0.3);
    snap('+$b');
    l.actuate(b, 'press', false);
    l.run(1);
    snap('~$b');
  }
  return out.toString();
}

/// [n] faults for [doc] (wired), the same for the same seed: each one changes what the
/// trainee sees, no two on the same device or wire, and a lost phase only alone
List<FaultSession> pickFaults(LabDoc doc, int n, int seed) {
  final cands = faultCandidates(doc)..shuffle(math.Random(seed));
  final clean = panelSignature(doc, const []);
  final out = <FaultSession>[];
  final used = <String>{};
  for (final f in cands) {
    if (out.length >= n) break;
    if (n > 1 && (f.kind == 'phase_loss' || f.kind == 'ol_set')) continue;
    final key = f.kind == 'wire' ? 'w:${f.wireKey}' : 'p:${f.partId}';
    if (used.contains(key)) continue;
    if (panelSignature(doc, [f]) == clean) continue; // nothing to find
    if (out.isNotEmpty && panelSignature(doc, [...out, f]) == panelSignature(doc, out)) continue; // hidden by another
    out.add(f);
    used.add(key);
  }
  return out;
}

// ------------------------------------------------------------------ a running exam
class ExamRun {
  final ExamSpec spec;
  final String name;
  final List<FaultSession> faults;
  final Set<int> found = {};
  final Map<int, double> credit = {};
  int seconds = 0;
  int wrong = 0; // wrong answers since the last fault found
  int wrongTotal = 0;
  int hints = 0;
  bool hintNow = false; // a hint was taken since the last fault found
  bool finished = false;

  ExamRun(this.spec, this.name, this.faults);

  int get limit => spec.minutes * 60;
  int get left => math.max(0, limit - seconds);
  String clock(int s) => '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  String get leftText => clock(left);

  /// a found fault is worth its share less 15 % per wrong answer before it (at most
  /// half) and 25 % if a hint was used
  int get score => credit.values.fold<double>(0, (a, b) => a + b).round();

  String get grade => switch (score) {
        >= 85 => 'ممتاز',
        >= 75 => 'جيد جدًا',
        >= 65 => 'جيد',
        >= 50 => 'مقبول',
        _ => 'لم يجتز',
      };

  /// the answer: index of the fault it names, or -1
  int answer(String kind, String target) {
    for (var i = 0; i < faults.length; i++) {
      if (found.contains(i)) continue;
      final f = faults[i];
      if (f.kind != kind) continue;
      if (kind == 'wire' ? target == f.wireKey : target == f.partId) return i;
    }
    return -1;
  }

  bool submit(String kind, String target) {
    final i = answer(kind, target);
    if (i < 0) {
      wrong++;
      wrongTotal++;
      return false;
    }
    final share = 100 / faults.length;
    var k = 1 - math.min(0.5, wrong * 0.15);
    if (hintNow) k -= 0.25;
    credit[i] = share * math.max(0.25, k);
    found.add(i);
    wrong = 0;
    hintNow = false;
    return true;
  }

  /// the symptom of the first fault still hidden
  String hint() {
    for (var i = 0; i < faults.length; i++) {
      if (!found.contains(i)) {
        if (!hintNow) hints++;
        hintNow = true;
        return faultKind(faults[i].kind).hint;
      }
    }
    return '';
  }

  bool get allFound => found.length == faults.length;

  String shareText(LabDoc doc) {
    final c = spec.circuitDef;
    final b = StringBuffer()
      ..writeln('نتيجة امتحان الأعطال · Control Academy')
      ..writeln('الاسم: $name')
      ..writeln('الدائرة: ${c?.short ?? spec.circuitId}')
      ..writeln('كود الامتحان: ${spec.practice ? 'تدريب حر' : spec.code}')
      ..writeln('الدرجة: $score / 100 ($grade)')
      ..writeln('الأعطال: ${found.length} من ${faults.length} · الزمن ${clock(math.min(seconds, limit))} من ${spec.minutes}:00 · إجابات خاطئة $wrongTotal · تلميحات $hints');
    if (!spec.practice) b.writeln('كود التحقق: ${resultCheck(spec.code, name, score)}');
    return b.toString().trim();
  }

  Future<void> record(LabDoc doc) async {
    final prefs = await SharedPreferences.getInstance();
    final l = (jsonDecode(prefs.getString(_histKey) ?? '[]') as List).cast<Map<String, dynamic>>();
    l.insert(0, {
      'at': DateTime.now().toIso8601String(),
      'name': name,
      'circuit': spec.circuitDef?.short ?? spec.circuitId,
      'code': spec.practice ? '' : spec.code,
      'score': score,
      'found': found.length,
      'of': faults.length,
      'seconds': math.min(seconds, limit),
      'text': shareText(doc),
    });
    if (l.length > 200) l.removeRange(200, l.length);
    await prefs.setString(_histKey, jsonEncode(l));
    await Progress.instance.exam(score);
  }
}

// ------------------------------------------------------------------ the answer sheet
class ExamSheet extends StatefulWidget {
  final ExamRun run;
  final LabDoc doc;
  final VoidCallback onChange;
  final VoidCallback onFinish;
  const ExamSheet({super.key, required this.run, required this.doc, required this.onChange, required this.onFinish});
  @override
  State<ExamSheet> createState() => _ExamSheetState();
}

class _ExamSheetState extends State<ExamSheet> {
  String? kind, target, message;
  bool good = false;

  ExamRun get r => widget.run;

  void _submit() {
    if (kind == null || target == null) return;
    final ok = r.submit(kind!, target!);
    AudioService.instance.sfx(ok ? 'success_fanfare' : 'soft_fail');
    setState(() {
      good = ok;
      message = ok
          ? (r.allFound ? 'أحسنت! وجدت كل الأعطال.' : 'صحيح! بقي ${r.faults.length - r.found.length} ${r.faults.length - r.found.length == 1 ? 'عطل' : 'أعطال'}.')
          : 'ليس هذا. راجع العَرَض وقِس مرة أخرى. (كل إجابة خاطئة تخصم من درجة هذا العطل)';
      if (ok) {
        kind = null;
        target = null;
      }
    });
    widget.onChange();
    if (ok && r.allFound) {
      Navigator.pop(context);
      widget.onFinish();
    }
  }

  @override
  Widget build(BuildContext context) {
    final targets = faultTargets(widget.doc, kind);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 24 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('حدّد العطل', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
          Text('${r.leftText} · ${r.found.length}/${r.faults.length}', style: const TextStyle(fontFamily: CC.mono, color: CC.gold)),
        ]),
        const SizedBox(height: 6),
        Text(
            'في اللوحة ${r.faults.length == 1 ? 'عطل واحد' : '${r.faults.length} أعطال'}. شغّل اللوحة واضغط الضواغط، وقِس بالأفوميتر${r.spec.hard ? ' (الجهد غير ظاهر على الأسلاك في هذا المستوى)' : ''}، ثم اختر نوع العطل ومكانه.',
            style: const TextStyle(color: CC.muted, height: 1.6, fontSize: 13)),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: kind,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'نوع العطل'),
          items: [for (final k in kFaultKinds) DropdownMenuItem(value: k.key, child: Text(k.nameAr))],
          onChanged: (v) => setState(() {
            kind = v;
            target = null;
          }),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          key: ValueKey(kind),
          value: target,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'المكان'),
          items: [for (final (v, t) in targets) DropdownMenuItem(value: v, child: Text(t, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => target = v),
        ),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: FilledButton(onPressed: kind != null && target != null ? _submit : null, child: const Text('تأكيد'))),
          const SizedBox(width: 8),
          OutlinedButton(
              onPressed: () {
                final h = r.hint();
                widget.onChange();
                setState(() {
                  good = false;
                  message = 'تلميح (يخصم 25% من درجة هذا العطل): $h';
                });
              },
              child: const Text('تلميح')),
          const SizedBox(width: 8),
          TextButton(
              onPressed: () async {
                final ok = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                          title: const Text('إنهاء الامتحان؟'),
                          content: const Text('ستُحسب درجتك على الأعطال التي وجدتها فقط.'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('متابعة')),
                            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('إنهاء')),
                          ],
                        ));
                if (ok == true && context.mounted) {
                  Navigator.pop(context);
                  widget.onFinish();
                }
              },
              child: const Text('إنهاء', style: TextStyle(color: CC.red))),
        ]),
        if (message != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: panelBox(color: good ? const Color(0xFF0E2A1C) : CC.goldBg, border: good ? CC.green : CC.goldLine, radius: 12),
            child: Text(message!, style: const TextStyle(height: 1.7)),
          ),
        ],
      ]),
    );
  }
}

// ------------------------------------------------------------------ the result
Future<void> showExamResult(BuildContext context, ExamRun r, LabDoc doc, {required bool timeUp}) {
  final text = r.shareText(doc);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (timeUp) const Text('انتهى الوقت', textAlign: TextAlign.center, style: TextStyle(color: CC.gold, fontWeight: FontWeight.w700)),
          Text('${r.score}', textAlign: TextAlign.center, style: TextStyle(fontSize: 56, fontWeight: FontWeight.w800, fontFamily: CC.mono, color: r.score >= 50 ? CC.green : CC.red)),
          Text('من 100 · ${r.grade}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          for (var i = 0; i < r.faults.length; i++)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: panelBox(radius: 12),
              child: Row(children: [
                Icon(r.found.contains(i) ? Icons.check_circle_rounded : Icons.cancel_rounded, color: r.found.contains(i) ? CC.green : CC.red),
                const SizedBox(width: 10),
                Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.faults[i].describe(doc), style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(r.found.contains(i) ? '${r.credit[i]!.round()} درجة' : faultKind(r.faults[i].kind).hint,
                      style: const TextStyle(color: CC.muted, fontSize: 12.5, height: 1.5)),
                ])),
              ]),
            ),
          const SizedBox(height: 6),
          Text('الزمن ${r.clock(math.min(r.seconds, r.limit))} · إجابات خاطئة ${r.wrongTotal} · تلميحات ${r.hints}',
              textAlign: TextAlign.center, style: const TextStyle(color: CC.muted)),
          if (!r.spec.practice) ...[
            const SizedBox(height: 6),
            Directionality(
                textDirection: TextDirection.ltr,
                child: Text('كود التحقق: ${resultCheck(r.spec.code, r.name, r.score)}',
                    textAlign: TextAlign.center, style: const TextStyle(fontFamily: CC.mono, color: CC.gold, fontWeight: FontWeight.w700))),
          ],
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
                child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1FA463)),
                    onPressed: () async {
                      final ok = await Native.openUrl('https://wa.me/?text=${Uri.encodeComponent(text)}');
                      if (!ok) await Clipboard.setData(ClipboardData(text: text));
                    },
                    icon: const Icon(Icons.share_rounded),
                    label: const Text('إرسال النتيجة'))),
            const SizedBox(width: 8),
            OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: text));
                  if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('تم نسخ النتيجة')));
                },
                icon: const Icon(Icons.copy_rounded),
                label: const Text('نسخ')),
          ]),
          const SizedBox(height: 8),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
        ]),
      ),
    ),
  );
}

// ------------------------------------------------------------------ start / make / check
/// the exam menu: a quick self-test, enter a trainer's code, make a code, check a result.
/// Calls [onStart] with the exam and the trainee's name.
Future<void> showExamMenu(BuildContext context, {required void Function(ExamSpec spec, String name) onStart}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _ExamMenu(onStart: onStart),
  );
}

class _ExamMenu extends StatefulWidget {
  final void Function(ExamSpec spec, String name) onStart;
  const _ExamMenu({required this.onStart});
  @override
  State<_ExamMenu> createState() => _ExamMenuState();
}

class _ExamMenuState extends State<_ExamMenu> {
  int tab = 0; // 0 practice · 1 code · 2 make · 3 check
  int circuit = 0, faults = 1, minutesIdx = 1;
  bool hard = false;
  final _name = TextEditingController(), _code = TextEditingController();
  final _vName = TextEditingController(), _vScore = TextEditingController(), _vCheck = TextEditingController(), _vCode = TextEditingController();
  String? made, msg;
  bool msgOk = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final n = p.getString('exam_name');
      if (n != null && mounted) setState(() => _name.text = n);
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _code, _vName, _vScore, _vCheck, _vCode]) {
      c.dispose();
    }
    super.dispose();
  }

  List<DropdownMenuItem<int>> get _circuits => [
        for (var i = 0; i < kExamCircuitIds.length; i++)
          if (circuitById(kExamCircuitIds[i]) != null) DropdownMenuItem(value: i, child: Text(circuitById(kExamCircuitIds[i])!.short, overflow: TextOverflow.ellipsis)),
      ];

  Widget _options() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<int>(value: circuit, isExpanded: true, decoration: const InputDecoration(labelText: 'الدائرة'), items: _circuits, onChanged: (v) => setState(() => circuit = v ?? 0)),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
              child: DropdownButtonFormField<int>(
                  value: faults,
                  decoration: const InputDecoration(labelText: 'عدد الأعطال'),
                  items: const [DropdownMenuItem(value: 1, child: Text('عطل واحد')), DropdownMenuItem(value: 2, child: Text('عطلان')), DropdownMenuItem(value: 3, child: Text('3 أعطال'))],
                  onChanged: (v) => setState(() => faults = v ?? 1))),
          const SizedBox(width: 10),
          Expanded(
              child: DropdownButtonFormField<int>(
                  value: minutesIdx,
                  decoration: const InputDecoration(labelText: 'الزمن'),
                  items: [for (var i = 0; i < kExamMinutes.length; i++) DropdownMenuItem(value: i, child: Text('${kExamMinutes[i]} دقيقة'))],
                  onChanged: (v) => setState(() => minutesIdx = v ?? 1))),
        ]),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: hard,
          onChanged: (v) => setState(() => hard = v),
          title: const Text('مستوى صعب'),
          subtitle: const Text('لا يظهر الجهد على الأسلاك: القياس بالأفوميتر فقط', style: TextStyle(color: CC.muted, fontSize: 12.5)),
        ),
      ]);

  void _go(ExamSpec spec) async {
    final name = _name.text.trim();
    if (!spec.practice && name.isEmpty) {
      setState(() {
        msgOk = false;
        msg = 'اكتب اسمك أولًا: يظهر في النتيجة ويدخل في كود التحقق.';
      });
      return;
    }
    (await SharedPreferences.getInstance()).setString('exam_name', name);
    if (!mounted) return;
    Navigator.pop(context);
    widget.onStart(spec, name.isEmpty ? 'متدرب' : name);
  }

  @override
  Widget build(BuildContext context) {
    final nameField = TextField(controller: _name, decoration: const InputDecoration(labelText: 'اسمك'));
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('امتحان الأعطال', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text('لوحة موصّلة كاملة فيها أعطال مخفية: شغّلها وقِس وحدّد كل عطل ومكانه قبل انتهاء الوقت، وخذ درجتك من 100.',
              style: TextStyle(color: CC.muted, height: 1.6, fontSize: 13)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (i, t) in const [(0, 'تدريب حر'), (1, 'دخول بكود'), (2, 'إنشاء امتحان (للمدرّب)'), (3, 'تحقق من نتيجة')])
              ChoiceChip(
                  selected: tab == i,
                  label: Text(t),
                  onSelected: (_) => setState(() {
                        tab = i;
                        msg = null;
                        made = null;
                      })),
          ]),
          const SizedBox(height: 14),
          if (tab == 0) ...[
            _options(),
            nameField,
            const SizedBox(height: 12),
            FilledButton.icon(
                onPressed: () => _go(ExamSpec.random(circuit: circuit, faults: faults, minutesIdx: minutesIdx, hard: hard, practice: true)),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('ابدأ')),
            TextButton(
                onPressed: () => _go(ExamSpec.random(
                    circuit: math.Random().nextInt(kExamCircuitIds.length), faults: faults, minutesIdx: minutesIdx, hard: hard, practice: true)),
                child: const Text('دائرة عشوائية')),
          ],
          if (tab == 1) ...[
            TextField(
                controller: _code,
                textDirection: TextDirection.ltr,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'كود الامتحان', hintText: 'EX-XXXXX-XXXXX')),
            const SizedBox(height: 10),
            nameField,
            const SizedBox(height: 12),
            FilledButton.icon(
                onPressed: () {
                  final s = ExamSpec.parse(_code.text);
                  if (s == null || s.circuitDef == null) {
                    setState(() {
                      msgOk = false;
                      msg = 'كود الامتحان غير صحيح. انسخه كما أرسله المدرّب.';
                    });
                    return;
                  }
                  _go(s);
                },
                icon: const Icon(Icons.login_rounded),
                label: const Text('ابدأ الامتحان')),
          ],
          if (tab == 2) ...[
            _options(),
            FilledButton.icon(
                onPressed: () => setState(() => made = ExamSpec.random(circuit: circuit, faults: faults, minutesIdx: minutesIdx, hard: hard).code),
                icon: const Icon(Icons.qr_code_rounded),
                label: const Text('أنشئ كود الامتحان')),
            if (made != null) ...[
              const SizedBox(height: 12),
              SelectableText(made!, textAlign: TextAlign.center, style: const TextStyle(fontFamily: CC.mono, fontSize: 24, fontWeight: FontWeight.w800, color: CC.gold, letterSpacing: 2)),
              const SizedBox(height: 6),
              const Text('كل من يدخل هذا الكود يحصل على نفس الدائرة ونفس الأعطال ونفس الزمن.', textAlign: TextAlign.center, style: TextStyle(color: CC.muted, fontSize: 12.5)),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                    child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1FA463)),
                        onPressed: () {
                          final s = ExamSpec.parse(made!)!;
                          final t = 'امتحان أعطال · Control Academy\nالدائرة: ${s.circuitDef?.short}\nالزمن: ${s.minutes} دقيقة · ${s.faults == 1 ? 'عطل واحد' : '${s.faults} أعطال'}\n'
                              'افتح معمل اللوحة ← المزيد ← امتحان الأعطال ← دخول بكود، واكتب:\n$made';
                          Native.openUrl('https://wa.me/?text=${Uri.encodeComponent(t)}');
                        },
                        icon: const Icon(Icons.share_rounded),
                        label: const Text('إرسال للمتدربين'))),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: () => Clipboard.setData(ClipboardData(text: made!)), child: const Text('نسخ')),
              ]),
            ],
          ],
          if (tab == 3) ...[
            TextField(controller: _vCode, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'كود الامتحان')),
            TextField(controller: _vName, decoration: const InputDecoration(labelText: 'الاسم كما في النتيجة')),
            Row(children: [
              Expanded(child: TextField(controller: _vScore, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الدرجة'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _vCheck, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'كود التحقق'))),
            ]),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: () {
                  final s = ExamSpec.parse(_vCode.text);
                  final score = int.tryParse(_vScore.text.trim());
                  final ok = s != null && score != null && resultCheck(s.code, _vName.text, score) == _vCheck.text.trim().toUpperCase();
                  setState(() {
                    msgOk = ok;
                    msg = ok ? 'النتيجة صحيحة: ${_vName.text.trim()} حصل على $score من 100 في هذا الامتحان.' : 'النتيجة غير مطابقة: الاسم أو الدرجة أو كود التحقق تغيّر.';
                  });
                },
                child: const Text('تحقق')),
          ],
          if (msg != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: panelBox(color: msgOk ? const Color(0xFF0E2A1C) : CC.goldBg, border: msgOk ? CC.green : CC.goldLine, radius: 12),
              child: Text(msg!, style: const TextStyle(height: 1.6)),
            ),
          ],
          const SizedBox(height: 8),
          TextButton.icon(onPressed: () => showExamHistory(context), icon: const Icon(Icons.history_rounded), label: const Text('سجل امتحاناتي')),
        ]),
      ),
    );
  }
}

Future<void> showExamHistory(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  final l = (jsonDecode(prefs.getString(_histKey) ?? '[]') as List).cast<Map<String, dynamic>>();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      builder: (ctx, sc) => ListView(controller: sc, padding: const EdgeInsets.all(16), children: [
        const Text('سجل الامتحانات', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (l.isEmpty) const Text('لا توجد امتحانات بعد.', style: TextStyle(color: CC.muted)),
        for (final e in l)
          InkWell(
            onTap: () => Clipboard.setData(ClipboardData(text: '${e['text']}')),
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: panelBox(radius: 12),
              child: Row(children: [
                Text('${e['score']}', style: TextStyle(fontFamily: CC.mono, fontSize: 22, fontWeight: FontWeight.w800, color: (e['score'] as num) >= 50 ? CC.green : CC.red)),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${e['circuit']} · ${e['found']}/${e['of']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text('${e['name']} · ${(e['seconds'] as num) ~/ 60} د${(e['code'] as String).isEmpty ? '' : ' · ${e['code']}'}',
                      style: const TextStyle(color: CC.muted, fontSize: 12.5)),
                ])),
              ]),
            ),
          ),
      ]),
    ),
  );
}

/// the exam's panel: the circuit's exercise, fully wired with its reference solution
LabDoc examDoc(ExamSpec spec) {
  final e = buildExercise(spec.circuitDef!);
  final d = e.doc;
  for (final w in e.reference) {
    final col = w.power ? (const {'br': 'br', 'bk': 'bk', 'gr': 'gy', 'gy': 'ge', 'bu': 'bu'}[w.col] ?? 'rd') : (w.col == 'bu' ? 'bu' : 'rd');
    d.wires.add(LabWire(w.a, w.b, col));
  }
  return d;
}
