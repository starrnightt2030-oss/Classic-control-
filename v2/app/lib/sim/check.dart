// Wiring check of a running panel: what is wrong in the wiring, in plain words, with the
// terminals to point at. The circuit keeps running as it is wired; this only explains it.
import 'engine.dart';

class WiringIssue {
  final String title, why;
  final Set<String> terms;
  /// true: the circuit can't work like this · false: a warning
  final bool error;
  /// the part the problem is about (a coil, a lamp, a motor), if any: once it works, a
  /// problem that was seen only for a moment (while a button was held) is over
  final String? subject;
  const WiringIssue(this.title, this.why, this.terms, {this.error = true, this.subject});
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
    out.add(WiringIssue('${c.id} بيفصل ويوصل في نفس الوقت', c.why, c.terms, subject: c.id));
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
            {'$id.$miss'}, subject: id));
      } else if (on && wired(a)) {
        final pa = n.pot(a), pb = n.pot(b);
        final win = c.t.coil != null ? l.coilWindow(c) : null;
        final v = n.vAcross(a, b);
        if (pa != null && pb == null && !olOpen) {
          out.add(WiringIssue('$name $id: الطرف ${ends[1]} مش راجع لمصدر',
              'الطرف ${ends[0]} عليه ${_phName(pa.key)} بس الطرف ${ends[1]} مش واصل للنيوترال، فمفيش فرق جهد على $name. وصّل ${ends[1]} بالنيوترال (أو الطرف الراجع).',
              {b}, subject: id));
        } else if (pb != null && pa == null && pb.key != 'N' && pb.key != '0V' && pb.key != 'S0') {
          out.add(WiringIssue('$name $id: الفاز داخل من الطرف الغلط',
              'الطرف ${ends[1]} عليه ${_phName(pb.key)}. الفاز بيدخل من ${ends[0]} بعد الضواغط والتلامسات، و${ends[1]} يرجع للنيوترال.', {b},
              error: false, subject: id));
        } else if (pa != null && pb != null && pa.g == pb.g && v < 5) {
          out.add(WiringIssue('$name $id: الطرفين على نفس الجهد',
              'الطرفين ${ends[0]} و${ends[1]} عليهم ${_phName(pa.key)}، فمفيش فرق جهد. غالبًا الطرف الراجع متوصل بنفس الفاز بدل النيوترال.', {a, b}, subject: id));
        } else if (win != null && v > win[1] * 1.3) {
          out.add(WiringIssue('ملف $id عليه ${v.round()} فولت',
              'الملف جهده ${(win[0] / 0.8).round()} فولت تقريبًا والجهد عليه ${v.round()} فولت: غالبًا متوصل بين فازتين بدل فاز ونيوترال، وهيتحرق.', {a, b}, subject: id));
        } else if (win != null && v > 5 && v < win[0]) {
          out.add(WiringIssue('ملف $id عليه ${v.round()} فولت بس',
              'الجهد أقل من اللازم لجذب الملف، فبيطن ومش بيقفل. راجع جهد الملف في الخصائص ومصدر دايرة التحكم.', {a, b}, subject: id));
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
            'الطرف ${dead.join(' و')} مفيهوش جهد. تتبّع الفاز ده من القاطع للكونتاكتور للأوفرلود لحد المحرك: فيه سلك ناقص أو قطب مفتوح.', {for (final t in dead) '$id.$t'}, subject: id));
      } else if (!live.contains(false)) {
        final keys = [for (final t in ts) n.phaseOf('$id.$t')];
        if (keys.toSet().length < 3) {
          out.add(WiringIssue('المحرك $id: فازتين على نفس الطرف',
              'أطراف المحرك عليها ${keys.map(_phName).join('، ')}. كل طرف لازم ياخد فاز مختلف (L1، L2، L3).', {for (final t in ts) '$id.$t'}));
        }
      }
    }
  }
  if (on) out.addAll(_deadCoils(l, n!, wired, olOpen));
  // errors first
  out.sort((a, b) => (a.error == b.error) ? 0 : (a.error ? -1 : 1));
  return out;
}


// ------------------------------------------------------------ why a coil gets nothing
/// every contact pair [c] can have (whatever state it is in)
List<(String, String)> _allPairs(Comp c) {
  final f = c.t.links;
  if (f == null) return const [];
  final s = c.s;
  final saved = (s.on, s.pr, s.lat, s.act, s.sw, s.trip, s.pos);
  final out = <(String, String)>{};
  void take() {
    for (final l in f(c)) {
      out.add((l[0], l[1]));
    }
  }

  take();
  for (var k = 0; k < 7; k++) {
    switch (k) {
      case 0:
        s.on = !saved.$1;
      case 1:
        s.pr = !saved.$2;
      case 2:
        s.lat = !saved.$3;
      case 3:
        s.act = !saved.$4;
      case 4:
        s.sw = !saved.$5;
      case 5:
        s.trip = !saved.$6;
      case 6:
        s.pos = saved.$7 == 0 ? 1 : 0;
    }
    take();
    s.on = saved.$1;
    s.pr = saved.$2;
    s.lat = saved.$3;
    s.act = saved.$4;
    s.sw = saved.$5;
    s.trip = saved.$6;
    s.pos = saved.$7;
  }
  return out.toList();
}

/// why contact [a]-[b] of [c] is open, in words (null: it is an ordinary start button
/// that is just not pressed, or the coil's own holding contact)
String? _whyOpen(Lab l, Comp c, String a, String b, String coilId) {
  final pr = '$a-$b';
  switch (c.type) {
    case 'pb_no':
      return null;
    case 'pb_nc':
      return 'ضاغط الإيقاف ${c.id} ($pr) مضغوط';
    case 'estop':
      return 'مفتاح الطوارئ ${c.id} مضغوط (مقفول على الفصل): لفّه عشان يرجع';
    case 'sel':
      return 'مفتاح الاختيار ${c.id} على الوضع التاني، فتلامسه $pr مفتوح';
    case 'ls':
    case 'prox':
      return c.s.act ? 'مفتاح النهاية ${c.id} متداس، فتلامسه المقفول $pr فاتح' : 'مفتاح النهاية ${c.id} مش متداس، فتلامسه المفتوح $pr لسه مفتوح';
    case 'ol':
      return c.s.trip ? 'الأوفرلود ${c.id} فاصل (Trip): اعمل له Reset' : 'تلامس الأوفرلود ${c.id} $pr مفتوح';
    case 'timer':
      return 'المؤقت ${c.id} لسه ما خلّصش الزمن، فتلامسه $pr مفتوح';
    case 'counter':
      return 'العداد ${c.id} لسه ما وصلش للعدد، فتلامسه $pr مفتوح';
    case 'kc':
    case 'relay':
      if (c.s.on) return 'التلامس المقفول ${c.id} $pr فاتح لأن ${c.id} شغال (تعشيق)';
      if (c.id == coilId) return null; // its own holding contact
      return 'التلامس ${c.id} $pr مفتوح لأن ${c.id} مش شغال';
    case 'contact':
    case 'aux':
      final host = c.attach ?? c.id;
      return 'تلامس ${c.id} $pr (على $host) مفتوح';
  }
  if (c.t.breaker) return 'القاطع ${c.id} مفصول';
  return 'تلامس ${c.id} $pr مفتوح';
}

/// Coils (contactors, relays) whose return end is in place but whose feed end gets
/// nothing: where the voltage stops on the way to them.
List<WiringIssue> _deadCoils(Lab l, Nets n, bool Function(String) wired, bool olOpen) {
  final out = <WiringIssue>[];
  // every open contact pair on the panel: (comp, a, b)
  final open = <(Comp, String, String)>[];
  for (final c in l.comps) {
    final now = l.linksOf(c);
    for (final (a, b) in _allPairs(c)) {
      if (now.any((x) => (x[0] == a && x[1] == b) || (x[0] == b && x[1] == a))) continue;
      if (c.type == 'kc' && const {'1', '3', '5'}.contains(a)) continue; // power poles
      open.add((c, a, b));
    }
  }
  for (final c in l.comps) {
    if (c.type != 'kc' && c.type != 'relay') continue;
    final a1 = '${c.id}.A1', a2 = '${c.id}.A2';
    if (c.s.on || !wired(a1) || c.s.chat) continue;
    if (c.s.blocked) {
      final other = l.mech.firstWhere((m) => m.contains(c.id), orElse: () => const ['', '']);
      final o = other[0] == c.id ? other[1] : other[0];
      out.add(WiringIssue('${c.id} ممنوع بالتعشيق الميكانيكي',
          'ملف ${c.id} واخد كهربا بس القفل الميكانيكي مانعه${o.isEmpty ? '' : ' لأن $o شغال أو كان عايز يشتغل معاه في نفس اللحظة'}. لو الاتنين بياخدوا كهربا مع بعض، فيه سلك موصّل ملفين على نفس الضاغط.',
          {a1, a2},
          subject: c.id));
      continue;
    }
    if (n.pot(a2) == null || n.live(a1)) continue;
    // walk back from A1 across open contacts until a live point is found
    final seen = <String>{n.root(a1)};
    final q = [n.root(a1)];
    final gates = <(Comp, String, String)>[];
    while (q.isNotEmpty) {
      final r = q.removeLast();
      for (final g in open) {
        final ta = '${g.$1.id}.${g.$2}', tb = '${g.$1.id}.${g.$3}';
        final ra = n.root(ta), rb = n.root(tb);
        String? other;
        if (ra == r) other = tb;
        if (rb == r) other = ta;
        if (other == null) continue;
        final po = n.pot(other);
        if (po != null && po.g == n.pot(a2)?.g && !const {'N', 'PE', '0V', 'S0'}.contains(po.key)) {
          gates.add(g);
        } else if (seen.add(n.root(other))) {
          q.add(n.root(other));
        }
      }
    }
    if (gates.isEmpty) {
      out.add(WiringIssue('ملف ${c.id}: مفيش طريق للفاز',
          'مفيش أي مسار (حتى لو قفلت كل الضواغط) يوصّل الفاز لطرف A1. فيه سلك ناقص بين القاطع وضاغط الإيقاف والتشغيل وطرف A1 بتاع ${c.id}.',
          {a1},
          subject: c.id));
      continue;
    }
    final why = <String>[];
    final terms = <String>{};
    for (final (g, a, b) in gates) {
      final w = _whyOpen(l, g, a, b, c.id);
      if (w == null) continue;
      if (!why.contains(w)) why.add(w);
      terms
        ..add('${g.id}.$a')
        ..add('${g.id}.$b');
    }
    if (why.isEmpty) continue; // only waits for its start button: normal
    out.add(WiringIssue('ملف ${c.id} مش واصله كهربا',
        'الجهد واصل لحد ${why.length == 1 ? 'تلامس' : 'تلامسات'} مفتوحة قبل الملف: ${why.join('، ')}. ${olOpen ? '' : 'لو ده مش المقصود، راجع مكان السلك ده في التوصيل.'}',
        {...terms, a1},
        error: false,
        subject: c.id));
  }
  return out;
}
