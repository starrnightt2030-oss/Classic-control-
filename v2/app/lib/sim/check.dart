// Wiring check of a running panel: what is wrong in the wiring, in plain words, with the
// terminals to point at. The circuit keeps running as it is wired; this only explains it.
import 'engine.dart';

class WiringIssue {
  final String title, why;
  final Set<String> terms;
  /// true: the circuit can't work like this · false: a warning
  final bool error;
  const WiringIssue(this.title, this.why, this.terms, {this.error = true});
}

String _phName(String? k) => switch (k) {
      null => 'بدون جهد',
      'N' => 'النيوترال',
      'PE' => 'الأرضي',
      _ => k,
    };

List<WiringIssue> wiringIssues(Lab l) {
  final out = <WiringIssue>[];
  final used = <String, int>{};
  for (final w in l.wires) {
    used[w.a] = (used[w.a] ?? 0) + 1;
    used[w.b] = (used[w.b] ?? 0) + 1;
  }
  bool wired(String t) => (used[t] ?? 0) > 0;
  final n = l.nets;
  final on = l.power && n != null;
  // a tripped overload opens the return path of its coil on purpose
  final olOpen = l.comps.any((c) => c.type == 'ol' && c.s.trip);

  for (final c in l.chatterInfo) {
    out.add(WiringIssue('${c.id} بيفصل ويوصل في نفس الوقت', c.why, c.terms));
  }
  final sh = l.short;
  if (sh != null) {
    out.add(WiringIssue('قصر كهربائي بين ${_phName(sh.a)} و${_phName(sh.b)}',
        'فيه مسار من غير حمل بين مصدرين مختلفين. الأسلاك الحمراء هي مسار القصر: افصل، صحّح السلك، وارفع القاطع.', sh.terms));
  }

  for (final c in l.comps) {
    final id = c.id;
    // ---- coils and lamps: both ends must be wired, one to the supply, one back
    final ends = c.t.coil ?? (c.type == 'lamp' ? const ['X1', 'X2'] : null);
    if (ends != null) {
      final a = '$id.${ends[0]}', b = '$id.${ends[1]}';
      final name = c.type == 'lamp' ? 'لمبة البيان' : 'ملف';
      if (wired(a) != wired(b)) {
        final miss = wired(a) ? ends[1] : ends[0];
        out.add(WiringIssue('$name $id: الطرف $miss مش متوصل',
            'الملف (أو اللمبة) محتاج طرفين: واحد جاي من الفاز عن طريق الضواغط والتلامسات، والتاني راجع مباشرة للنيوترال (أو الطرف الراجع للمحوّل). من غير الطرف $miss عمره ما هيشتغل.',
            {'$id.$miss'}));
      } else if (on && wired(a)) {
        final pa = n.pot(a), pb = n.pot(b);
        final win = c.t.coil != null ? l.coilWindow(c) : null;
        final v = n.vAcross(a, b);
        if (pa != null && pb == null && !olOpen) {
          out.add(WiringIssue('$name $id: الطرف ${ends[1]} مش راجع لمصدر',
              'الطرف ${ends[0]} عليه ${_phName(pa.key)} بس الطرف ${ends[1]} مش واصل للنيوترال، فمفيش فرق جهد على $name. وصّل ${ends[1]} بالنيوترال (أو الطرف الراجع).',
              {b}));
        } else if (pb != null && pa == null && pb.key != 'N' && pb.key != '0V' && pb.key != 'S0') {
          out.add(WiringIssue('$name $id: الفاز داخل من الطرف الغلط',
              'الطرف ${ends[1]} عليه ${_phName(pb.key)}. الفاز بيدخل من ${ends[0]} بعد الضواغط والتلامسات، و${ends[1]} يرجع للنيوترال.', {b},
              error: false));
        } else if (pa != null && pb != null && pa.g == pb.g && v < 5) {
          out.add(WiringIssue('$name $id: الطرفين على نفس الجهد',
              'الطرفين ${ends[0]} و${ends[1]} عليهم ${_phName(pa.key)}، فمفيش فرق جهد. غالبًا الطرف الراجع متوصل بنفس الفاز بدل النيوترال.', {a, b}));
        } else if (win != null && v > win[1] * 1.3) {
          out.add(WiringIssue('ملف $id عليه ${v.round()} فولت',
              'الملف جهده ${(win[0] / 0.8).round()} فولت تقريبًا والجهد عليه ${v.round()} فولت: غالبًا متوصل بين فازتين بدل فاز ونيوترال، وهيتحرق.', {a, b}));
        } else if (win != null && v > 5 && v < win[0]) {
          out.add(WiringIssue('ملف $id عليه ${v.round()} فولت بس',
              'الجهد أقل من اللازم لجذب الملف، فبيطن ومش بيقفل. راجع جهد الملف في الخصائص ومصدر دايرة التحكم.', {a, b}));
        }
      }
    }
    // ---- contactor main poles: all three in, all three out
    if (c.type == 'kc') {
      for (final row in const [['1', '3', '5'], ['2', '4', '6']]) {
        final w = [for (final t in row) wired('$id.$t')];
        if (w.contains(true) && w.contains(false)) {
          final miss = [for (var i = 0; i < 3; i++) if (!w[i]) row[i]];
          out.add(WiringIssue('الكونتاكتور $id: ناقصه ${miss.length == 1 ? 'سلك' : 'سلكين'} في القدرة (${miss.join('، ')})',
              'أقطاب القدرة التلاتة ${row.join('، ')} لازم يتوصلوا كلهم، وإلا المحرك هيشتغل على فاز ناقص (يطنّ ويسخن).', {for (final t in miss) '$id.$t'}));
        }
      }
      // forced by hand while its coil circuit is still open: a reminder, not an error
      if (c.s.forced) {
        out.add(WiringIssue('$id مضغوط يدوي', 'الكونتاكتور مقفول باليد لاختبار دايرة القدرة، مهما كان ملفه. المسه تاني عشان تسيبه.',
            {'$id.A1', '$id.A2'}, error: false));
      }
    }
    if (c.type == 'relay' && c.s.forced) {
      out.add(WiringIssue('$id مضغوط يدوي', 'المرحّل مقفول باليد للاختبار. المسه تاني عشان تسيبه.', {'$id.A1', '$id.A2'}, error: false));
    }
    // ---- overload: its NC must be in the control circuit
    if (c.type == 'ol' && !wired('$id.95') && !wired('$id.96')) {
      final host = c.attach == null ? null : l.byId(c.attach!);
      if (host != null && (wired('${host.id}.A1') || wired('${host.id}.A2'))) {
        out.add(WiringIssue('تلامس الأوفرلود $id (95-96) مش في دايرة التحكم',
            'لو المحرك اتحمّل زيادة الأوفرلود هيفصل بس مش هيقطع ملف ${host.id}، فالمحرك يفضل شغال ويتحرق. حط 95-96 على التوالي في مسار الملف.', {'$id.95', '$id.96'},
            error: false));
      }
    }
    // ---- three-phase motor: all of U1 V1 W1, or none
    if (c.type == 'motor' && on) {
      final ts = const ['U1', 'V1', 'W1'];
      final live = [for (final t in ts) n.pot('$id.$t')?.g == 'M'];
      if (live.contains(true) && live.contains(false)) {
        final dead = [for (var i = 0; i < 3; i++) if (!live[i]) ts[i]];
        out.add(WiringIssue('المحرك $id واصله فاز ناقص',
            'الطرف ${dead.join(' و')} مفيهوش جهد. تتبّع الفاز ده من القاطع للكونتاكتور للأوفرلود لحد المحرك: فيه سلك ناقص أو قطب مفتوح.', {for (final t in dead) '$id.$t'}));
      } else if (!live.contains(false)) {
        final keys = [for (final t in ts) n.phaseOf('$id.$t')];
        if (keys.toSet().length < 3) {
          out.add(WiringIssue('المحرك $id: فازتين على نفس الطرف',
              'أطراف المحرك عليها ${keys.map(_phName).join('، ')}. كل طرف لازم ياخد فاز مختلف (L1، L2، L3).', {for (final t in ts) '$id.$t'}));
        }
      }
    }
  }
  // errors first
  out.sort((a, b) => (a.error == b.error) ? 0 : (a.error ? -1 : 1));
  return out;
}
