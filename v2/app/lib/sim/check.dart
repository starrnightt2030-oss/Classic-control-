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
  /// how to put it right, step by step (empty: nothing beyond the reason)
  final String fix;
  const WiringIssue(this.title, this.why, this.terms, {this.error = true, this.subject, this.fix = ''});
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
        'فيه مسار من غير حمل بين جهدين مختلفين، والقاطع فصل. الأسلاك الحمراء هي مسار القصر.', sh.terms,
        fix: 'افصل التغذية، صحّح السلك اللي في مسار القصر، وبعدين ارفع القاطع.'));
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
            'الطرف $miss مفيش عليه أي سلك، فالدائرة مش مقفولة على $name وعمره ما هيشتغل.',
            {'$id.$miss'}, subject: id,
            fix: miss == ends[1]
                ? 'وصّل ${ends[1]} بتاع $id بالنيوترال N (أو الطرف الراجع للمحوّل) مباشرة.'
                : 'وصّل ${ends[0]} بتاع $id بآخر تلامس في مساره (بعد ضاغط التشغيل وتلامس التثبيت والتعشيق).'));
      } else if (on && wired(a)) {
        final pa = n.pot(a), pb = n.pot(b);
        final win = c.t.coil != null ? l.coilWindow(c) : null;
        final v = n.vAcross(a, b);
        if (pa != null && pb == null && !olOpen) {
          out.add(WiringIssue('$name $id: الطرف ${ends[1]} مش راجع لمصدر',
              'الطرف ${ends[0]} عليه ${_phName(pa.key)} بس الطرف ${ends[1]} مش واصل للنيوترال، فمفيش فرق جهد على $name.',
              {b}, subject: id, fix: 'تتبّع السلك اللي خارج من ${ends[1]} بتاع $id ووصّله بالنيوترال N.'));
        } else if (pb != null && pa == null && pb.key != 'N' && pb.key != '0V' && pb.key != 'S0') {
          out.add(WiringIssue('$name $id: الفاز داخل من الطرف الغلط',
              'الطرف ${ends[1]} عليه ${_phName(pb.key)} والطرف ${ends[0]} مفيهوش جهد.', {b},
              error: false, subject: id, fix: 'بدّل السلكين: الفاز (بعد الضواغط والتلامسات) على ${ends[0]}، و${ends[1]} يرجع للنيوترال.'));
        } else if (pa != null && pb != null && pa.g == pb.g && v < 5) {
          out.add(WiringIssue('$name $id: الطرفين على نفس الجهد',
              'الطرفين ${ends[0]} و${ends[1]} عليهم ${_phName(pa.key)}، فمفيش فرق جهد.', {a, b}, subject: id,
              fix: 'الطرف ${ends[1]} متوصل بالفاز بدل النيوترال: انقل سلكه على N.'));
        } else if (win != null && v > win[1] * 1.3) {
          out.add(WiringIssue('ملف $id عليه ${v.round()} فولت',
              'الملف جهده ${(win[0] / 0.8).round()} فولت تقريبًا والجهد عليه ${v.round()} فولت، فهيسخن ويتحرق.', {a, b}, subject: id,
              fix: 'الملف متوصل بين فازتين: خلّي ${ends[1]} على النيوترال N، أو غيّر جهد الملف في خصائصه لـ 400 فولت.'));
        } else if (win != null && v > 5 && v < win[0]) {
          out.add(WiringIssue('ملف $id عليه ${v.round()} فولت بس',
              'الجهد أقل من اللازم لجذب الملف، فبيطن ومش بيقفل.', {a, b}, subject: id,
              fix: 'خلّي جهد الملف في خصائصه زي جهد دايرة التحكم (220 أو 24 فولت).'));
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
              'أقطاب القدرة التلاتة ${row.join('، ')} لازم يتوصلوا كلهم، وإلا المحرك هيشتغل على فاز ناقص (يطنّ ويسخن).', {for (final t in miss) '$id.$t'},
              fix: row[0] == '1' ? 'وصّل ${miss.join(' و')} بخرج القاطع (كل قطب بفاز مختلف).' : 'وصّل ${miss.join(' و')} بالأوفرلود أو بالمحرك زي باقي الأقطاب.'));
        }
      }
    }
    // ---- a button with one side wired and the other left free does nothing
    if (c.type == 'pb_no' || c.type == 'pb_nc' || c.type == 'estop') {
      final ts = c.type == 'pb_no' ? const ['13', '14'] : const ['11', '12'];
      final w = [for (final t in ts) wired('$id.$t')];
      if (w[0] != w[1]) {
        final free = w[0] ? ts[1] : ts[0];
        final name = c.type == 'pb_no' ? 'ضاغط التشغيل' : (c.type == 'estop' ? 'مفتاح الطوارئ' : 'ضاغط الإيقاف');
        out.add(WiringIssue('$name $id: الطرف $free مش متوصل',
            'طرف واحد بس من $name عليه سلك، فلما تضغطه مش هيوصّل لأي حاجة.', {'$id.$free'},
            fix: c.type == 'pb_no'
                ? 'وصّل الطرف $free بطرف A1 بتاع ملف الكونتاكتور اللي بيشغّله (عن طريق التعشيق لو فيه)، وتلامس التثبيت 13-14 بتاعه على التوازي مع الضاغط.'
                : 'وصّل الطرف $free بالضاغط اللي بعده في دايرة التحكم.'));
      }
    }
    // ---- overload: its NC must be in the control circuit
    if (c.type == 'ol' && !wired('$id.95') && !wired('$id.96')) {
      final host = c.attach == null ? null : l.byId(c.attach!);
      if (host != null && (wired('${host.id}.A1') || wired('${host.id}.A2'))) {
        out.add(WiringIssue('تلامس الأوفرلود $id (95-96) مش في دايرة التحكم',
            'لو المحرك اتحمّل زيادة الأوفرلود هيفصل بس مش هيقطع ملف ${host.id}، فالمحرك يفضل شغال ويتحرق.', {'$id.95', '$id.96'},
            error: false, fix: 'حط 95-96 على التوالي في أول دايرة التحكم (بعد قاطع التحكم وقبل ضاغط الإيقاف).'));
      }
    }
    // ---- three-phase motor: all of U1 V1 W1, or none
    if (c.type == 'motor' && on) {
      final ts = const ['U1', 'V1', 'W1'];
      final live = [for (final t in ts) n.pot('$id.$t')?.g == 'M'];
      if (live.contains(true) && live.contains(false)) {
        final dead = [for (var i = 0; i < 3; i++) if (!live[i]) ts[i]];
        out.add(WiringIssue('المحرك $id واصله فاز ناقص',
            'الطرف ${dead.join(' و')} مفيهوش جهد والباقي عليه جهد، فالمحرك هيطنّ ومش هيلف ويسخن.', {for (final t in dead) '$id.$t'}, subject: id,
            fix: 'تتبّع الفاز ده من القاطع للكونتاكتور للأوفرلود لحد المحرك: فيه سلك ناقص أو متوصل في مكان غلط.'));
      } else if (!live.contains(false)) {
        final keys = [for (final t in ts) n.phaseOf('$id.$t')];
        if (keys.toSet().length < 3) {
          out.add(WiringIssue('المحرك $id: فازتين على نفس الطرف',
              'أطراف المحرك عليها ${keys.map(_phName).join('، ')}.', {for (final t in ts) '$id.$t'},
              fix: 'كل طرف من U1 وV1 وW1 لازم ياخد فاز مختلف (L1، L2، L3): راجع الأسلاك من القاطع للكونتاكتور.'));
        }
      }
    }
  }
  if (on) {
    out.addAll(_reversing(l, wired));
    out.addAll(_deadCoils(l, n!, wired));
  }
  // errors first
  out.sort((a, b) => (a.error == b.error) ? 0 : (a.error ? -1 : 1));
  return out;
}


// ------------------------------------------------------------ contacts and paths
/// every contact pair [c] can have (whatever state it is in)
List<(String, String)> _allPairs(Comp c) {
  final f = c.t.links;
  if (f == null) return const [];
  final s = c.s;
  final saved = (s.on, s.pr, s.lat, s.act, s.sw, s.trip, s.pos, s.el, s.dn);
  final out = <(String, String)>{};
  void take() {
    for (final l in f(c)) {
      out.add((l[0], l[1]));
    }
  }

  void restore() {
    s.on = saved.$1;
    s.pr = saved.$2;
    s.lat = saved.$3;
    s.act = saved.$4;
    s.sw = saved.$5;
    s.trip = saved.$6;
    s.pos = saved.$7;
    s.el = saved.$8;
    s.dn = saved.$9;
  }

  take();
  final variants = <void Function()>[
    () => s.on = !saved.$1,
    () => s.pr = !saved.$2,
    () => s.lat = !saved.$3,
    () => s.act = !saved.$4,
    () => s.sw = !saved.$5,
    () => s.trip = !saved.$6,
    () => s.dn = !saved.$9,
    for (final p in const [-1, 0, 1, 2]) () => s.pos = p,
    () {
      s.on = true;
      s.el = 1e9;
    },
  ];
  for (final v in variants) {
    v();
    take();
    restore();
  }
  return out.toList();
}

bool _hasPair(List<List<String>> links, String a, String b) => links.any((x) => (x[0] == a && x[1] == b) || (x[0] == b && x[1] == a));

/// contact pairs that are open right now and could close: (comp, a, b). Contactor power
/// poles are left out: they never feed a control circuit.
List<(Comp, String, String)> _openPairs(Lab l) {
  final open = <(Comp, String, String)>[];
  for (final c in l.comps) {
    final now = l.linksOf(c);
    for (final (a, b) in _allPairs(c)) {
      if (_hasPair(now, a, b)) continue;
      if (c.type == 'kc' && const {'1', '2', '3', '4', '5', '6'}.contains(a)) continue;
      open.add((c, a, b));
    }
  }
  return open;
}

const _returnKeys = {'N', 'PE', '0V', 'S0'};

/// a coil feed end that has a phase (not the neutral / 0 V side) on it
bool _fed(Nets n, String term) {
  final p = n.pot(term);
  return p != null && !_returnKeys.contains(p.key);
}

/// is [c] (a contactor/relay) driven, and are its NC contacts and NC blocks open?
/// Puts [c] and the blocks clipped on it in that state; returns what to restore.
Map<Comp, bool> _pull(Lab l, Comp c, bool v) {
  final saved = <Comp, bool>{c: c.s.on};
  c.s.on = v;
  for (final a in l.comps.where((a) => a.attach == c.id)) {
    if (a.type == 'aux') {
      saved[a] = a.s.on;
      a.s.on = v;
    } else if (a.type == 'contact') {
      saved[a] = a.s.on;
      final no = ((a.p['kind'] as String?) ?? 'NO').endsWith('NO');
      a.s.on = no ? v : !v;
    }
  }
  return saved;
}

void _restore(Map<Comp, bool> saved) => saved.forEach((c, v) => c.s.on = v);

/// the NC pairs of [c] and of the NC blocks clipped on it, as (comp, a, b)
List<(Comp, String, String)> _ncOf(Lab l, Comp c) {
  final off = _pull(l, c, false);
  final closed = <(Comp, String, String)>[];
  final parts = [c, ...l.comps.where((a) => a.attach == c.id)];
  final whenOff = {for (final p in parts) p: l.linksOf(p)};
  _restore(off);
  final on = _pull(l, c, true);
  for (final p in parts) {
    final whenOn = l.linksOf(p);
    for (final x in whenOff[p]!) {
      if (!_hasPair(whenOn, x[0], x[1])) closed.add((p, x[0], x[1]));
    }
  }
  _restore(on);
  return closed;
}

String _pairName((Comp, String, String) g) => g.$1.attach != null && g.$1.type != 'ol' ? '${g.$2}-${g.$3} (بلوك ${g.$1.id})' : '${g.$2}-${g.$3}';

// ------------------------------------------------------------ reversing pairs
/// sign of the phase order on U1 V1 W1: +1 / -1, or 0 if it is not three phases
int _order(Nets n, String m) {
  final k = [for (final t in const ['U1', 'V1', 'W1']) n.phaseOf('$m.$t')];
  const idx = {'L1': 0, 'L2': 1, 'L3': 2};
  if (k.any((x) => !idx.containsKey(x)) || k.toSet().length < 3) return 0;
  final p = [for (final x in k) idx[x]!];
  var inv = 0;
  for (var i = 0; i < 3; i++) {
    for (var j = i + 1; j < 3; j++) {
      if (p[i] > p[j]) inv++;
    }
  }
  return inv.isEven ? 1 : -1;
}

/// Two contactors that each drive the same motor: reversing (forward/back) needs an
/// electrical interlock, and the two must give opposite phase orders.
List<WiringIssue> _reversing(Lab l, bool Function(String) wired) {
  final out = <WiringIssue>[];
  final kcs = l.comps.where((c) => c.type == 'kc' && wired('${c.id}.1')).toList();
  if (kcs.length < 2) return out;
  for (final m in l.comps.where((c) => c.type == 'motor')) {
    // which contactors give this motor its three phases on their own, and in which order
    final drive = <Comp, int>{};
    final keep = {for (final k in kcs) k: k.s.on};
    for (final k in kcs) {
      for (final o in kcs) {
        o.s.on = o == k;
      }
      final o = _order(l.buildNets(), m.id);
      if (o != 0) drive[k] = o;
    }
    keep.forEach((k, v) => k.s.on = v);
    final ks = drive.keys.toList();
    for (var i = 0; i < ks.length; i++) {
      for (var j = i + 1; j < ks.length; j++) {
        final a = ks[i], b = ks[j];
        if (drive[a] == drive[b]) {
          out.add(WiringIssue('${a.id} و${b.id} بيلفّوا المحرك ${m.id} في نفس الاتجاه',
              'الكونتاكتورين بيوصّلوا للمحرك نفس ترتيب الفازات، فمفيش عكس حركة: الاتنين بيلفّوه في نفس الاتجاه.',
              {'${b.id}.1', '${b.id}.3', '${b.id}.5', '${b.id}.2', '${b.id}.4', '${b.id}.6'},
              fix: 'في كونتاكتور العكس ${b.id} بدّل فازتين بس (مثلًا L1 مع L3) بين دخله وخرجه، والفاز التالت يفضل زي ما هو.'));
          continue;
        }
        // electrical interlock: with one pulled in, can the other's coil still get a phase?
        for (final (x, y) in [(a, b), (b, a)]) {
          final st = _pull(l, x, true);
          final ncX = _ncOf(l, x).map((g) => '${g.$1.id}.${g.$2}-${g.$3}').toSet();
          final extra = [
            for (final g in _openPairs(l))
              if (!ncX.contains('${g.$1.id}.${g.$2}-${g.$3}') && g.$1 != x && g.$1.attach != x.id) ('${g.$1.id}.${g.$2}', '${g.$1.id}.${g.$3}')
          ];
          final n = l.buildNets(extra: extra);
          final reach = _fed(n, '${y.id}.A1');
          _restore(st);
          if (!reach) continue;
          final mechOnly = l.mech.any((p) => p.contains(x.id) && p.contains(y.id));
          final nc = _ncOf(l, x);
          final ncTxt = nc.isEmpty ? 'تلامس مقفول NC' : 'التلامس المقفول ${x.id} ${_pairName(nc.first)}';
          out.add(WiringIssue(
              mechOnly ? 'مفيش تعشيق كهربي بين ${x.id} و${y.id} (ميكانيكي بس)' : 'مفيش تعشيق بين ${x.id} و${y.id}: خطر قصر بين الفازات',
              'ملف ${y.id} يقدر ياخد كهربا و${x.id} شغال. ${x.id} و${y.id} بيعكسوا المحرك ${m.id}، فلو اشتغلوا مع بعض (تضغط التشغيل التاني والمحرك شغال، أو الضاغطين مع بعض) فازتين هيتقابلوا على أطراف المحرك ويحصل قصر.'
              '${mechOnly ? ' القفل الميكانيكي بيمنعه هنا، بس في اللوحة الحقيقية لازم التعشيق الكهربي كمان.' : ''}',
              {'${y.id}.A1', if (nc.isNotEmpty) ...['${nc.first.$1.id}.${nc.first.$2}', '${nc.first.$1.id}.${nc.first.$3}']},
              error: !mechOnly,
              subject: null,
              fix: 'وصّل $ncTxt على التوالي في مسار ملف ${y.id} (بين تلامس التثبيت/ضاغط التشغيل بتاع ${y.id} وطرف A1)، '
                  'وبالمثل التلامس المقفول بتاع ${y.id} في مسار ملف ${x.id}. كده أول ما واحد يشتغل التاني يتقطع.'));
          break;
        }
      }
    }
  }
  return out;
}

// ------------------------------------------------------------ why a coil gets nothing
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
      return 'مفتاح الطوارئ ${c.id} مضغوط (مقفول على الفصل)';
    case 'sel':
      return 'مفتاح الاختيار ${c.id} على الوضع التاني، فتلامسه $pr مفتوح';
    case 'ls':
    case 'prox':
      return c.s.act ? 'مفتاح النهاية ${c.id} متداس، فتلامسه المقفول $pr فاتح' : 'مفتاح النهاية ${c.id} مش متداس، فتلامسه $pr مفتوح';
    case 'ol':
      return c.s.trip ? 'الأوفرلود ${c.id} فاصل (Trip)' : 'تلامس الأوفرلود ${c.id} $pr مفتوح';
    case 'timer':
    case 'tsd':
      return 'المؤقت ${c.id} لسه ما خلّصش الزمن، فتلامسه $pr مفتوح';
    case 'counter':
      return 'العداد ${c.id} لسه ما وصلش للعدد، فتلامسه $pr مفتوح';
    case 'kc':
    case 'relay':
      if (c.s.on) return 'التلامس المقفول ${c.id} $pr فاتح لأن ${c.id} شغال';
      if (c.id == coilId) return null; // its own holding contact
      return 'التلامس المفتوح ${c.id} $pr مفتوح لأن ${c.id} مش شغال';
    case 'contact':
    case 'aux':
      final host = c.attach ?? c.id;
      return 'تلامس البلوك ${c.id} $pr (على $host) مفتوح';
  }
  if (c.t.breaker) return 'القاطع ${c.id} مفصول';
  return 'تلامس ${c.id} $pr مفتوح';
}

/// how to deal with a contact that keeps a coil from its phase
String _fixFor(Lab l, Comp g, String a, String b, Comp coil) {
  switch (g.type) {
    case 'pb_nc':
      return 'سيب ضاغط الإيقاف ${g.id}.';
    case 'estop':
      return 'لف مفتاح الطوارئ ${g.id} عشان يرجع.';
    case 'ol':
      return g.s.trip ? 'اعمل Reset للأوفرلود ${g.id} (بعد ما تعرف سبب الحمل الزايد).' : '';
    case 'ls':
    case 'prox':
      return g.s.act ? 'ده طبيعي لو العربية واقفة عند نهاية الشوط. لو مش المقصود، استخدم تلامس ${g.id} التاني.' : '';
    case 'kc':
    case 'relay':
      if (g.s.on) {
        return 'ده التعشيق: ${coil.id} مش هيشتغل غير لما ${g.id} يفصل (اضغط الإيقاف الأول). لو ده مش المقصود، شيل التلامس ده من مسار ملف ${coil.id}.';
      }
      if (_hasPair(const [['13', '14'], ['53', '54'], ['11', '14'], ['21', '24']], a, b)) {
        return 'ملف ${coil.id} متوصل بعد تلامس التثبيت بتاع ${g.id}، يعني مش هيشتغل غير لما ${g.id} يشتغل الأول (تشغيل متتابع). '
            'لو ده عكس حركة أو تشغيل مستقل، يبقى سلك التثبيت متوصل غلط: وصّل تلامس ${coil.id} نفسه ${coil.type == 'relay' ? '11-14' : '13-14'} على التوازي مع ضاغط تشغيله، وشيل تلامس ${g.id} $a-$b من مساره.';
      }
      return '';
  }
  if (g.t.breaker) return 'ارفع القاطع ${g.id}.';
  return '';
}

/// Coils (contactors, relays) whose return end is in place but whose feed end gets
/// nothing: the contacts every path to them goes through, why they are open, and what to do.
List<WiringIssue> _deadCoils(Lab l, Nets n, bool Function(String) wired) {
  final out = <WiringIssue>[];
  final open = _openPairs(l);
  (String, String) key((Comp, String, String) g) => ('${g.$1.id}.${g.$2}', '${g.$1.id}.${g.$3}');
  for (final c in l.comps) {
    if (c.type != 'kc' && c.type != 'relay') continue;
    final a1 = '${c.id}.A1', a2 = '${c.id}.A2';
    if (c.s.on || !wired(a1) || c.s.chat) continue;
    if (c.s.blocked) {
      final other = l.mech.firstWhere((m) => m.contains(c.id), orElse: () => const ['', '']);
      final o = other[0] == c.id ? other[1] : other[0];
      out.add(WiringIssue('${c.id} ممنوع بالقفل الميكانيكي',
          'ملف ${c.id} واخد كهربا بس القفل الميكانيكي مانعه${o.isEmpty ? '' : ' لأن $o شغال أو اتشد معاه في نفس اللحظة'}.',
          {a1, a2},
          subject: c.id,
          fix: o.isEmpty ? '' : 'لو ضغطت تشغيل واحد بس والاتنين خدوا كهربا، يبقى ملف $o و${c.id} متوصلين على نفس الضاغط أو نفس التلامس: افصل مسار كل ملف عن التاني، وحط تعشيق كهربي (NC كل واحد في مسار التاني).'));
      continue;
    }
    final ret = n.pot(a2);
    if (ret == null || !_returnKeys.contains(ret.key) || _fed(n, a1)) continue;
    // is there any way at all from a phase to A1? Every terminal of every switching part
    // taken as joined (whatever its state, sensors and machines included), coils apart
    if (!_fed(l.buildNets(extra: _lenient(l)), a1)) {
      out.add(WiringIssue('ملف ${c.id}: مفيش طريق للفاز',
          'حتى لو كل الضواغط والتلامسات اتقفلت، مفيش أي مسار يوصّل الفاز لطرف A1 بتاع ${c.id}.',
          {a1},
          subject: c.id,
          fix: 'فيه سلك ناقص في مسار الملف: من قاطع التحكم ← الأوفرلود 95-96 ← ضاغط الإيقاف ← ضاغط التشغيل (ومعاه التثبيت) ← التعشيق ← A1. تتبّعه ووصّل اللي ناقص.'));
      continue;
    }
    // only a coil somebody is asking for: one of its start buttons is held down (a coil
    // waiting for its start, a timer, a sensor or the other contactor is just the circuit
    // at rest, not a problem)
    if (!_asked(l, c, open)) continue;
    // the contacts every path goes through: open them alone (all the others closed) and A1 dies
    final cuts = <(Comp, String, String)>[];
    for (final g in open) {
      final rest = [for (final h in open) if (!identical(h, g)) key(h)];
      if (!_fed(l.buildNets(extra: rest), a1)) cuts.add(g);
    }
    // no single contact blocks every path (e.g. a start button and a holding contact in
    // parallel): the open contacts where the live part of the circuit ends
    if (cuts.every((g) => _whyOpen(l, g.$1, g.$2, g.$3, c.id) == null)) {
      final seen = <String>{n.root(a1)};
      final q = [n.root(a1)];
      while (q.isNotEmpty) {
        final r = q.removeLast();
        for (final g in open) {
          final ta = '${g.$1.id}.${g.$2}', tb = '${g.$1.id}.${g.$3}';
          final other = n.root(ta) == r ? tb : (n.root(tb) == r ? ta : null);
          if (other == null) continue;
          if (_fed(n, other)) {
            if (!cuts.contains(g)) cuts.add(g);
          } else if (seen.add(n.root(other))) {
            q.add(n.root(other));
          }
        }
      }
    }
    final why = <String>[], fix = <String>[];
    final terms = <String>{};
    var error = false;
    for (final (g, a, b) in cuts) {
      final w = _whyOpen(l, g, a, b, c.id);
      if (w == null) continue;
      if (!why.contains(w)) why.add(w);
      final f = _fixFor(l, g, a, b, c);
      if (f.isNotEmpty && !fix.contains(f)) fix.add(f);
      // a breaker left off or a contact that can never close is a fault; the rest only
      // explains the state the circuit is in
      if (g.t.breaker) error = true;
      terms
        ..add('${g.id}.$a')
        ..add('${g.id}.$b');
    }
    if (why.isEmpty) continue; // only waits for its start button: normal
    out.add(WiringIssue('ملف ${c.id} مش واصله كهربا',
        'الجهد بيقف قبل الملف عند: ${why.join('، ')}.',
        {...terms, a1},
        error: error,
        subject: c.id,
        fix: fix.join('\n')));
  }
  return out;
}

/// every terminal of each switching part joined to its first one (coil ends apart): the
/// widest the wiring could ever conduct
List<(String, String)> _lenient(Lab l) {
  final out = <(String, String)>[];
  for (final c in l.comps) {
    if (c.t.links == null || c.type == 'motor' || c.type == 'motor1') continue;
    final coil = c.t.coil ?? const <String>[];
    final ts = [for (final t in c.t.terms(c)) if (!coil.contains(t.id) && t.side != 'x') t.id];
    for (var i = 1; i < ts.length; i++) {
      out.add(('${c.id}.${ts[0]}', '${c.id}.${ts[i]}'));
    }
  }
  return out;
}

/// is a start button that feeds [c] held down right now? (a held button that every path
/// to the coil needs, with the coil's own holding contacts left open)
bool _asked(Lab l, Comp c, List<(Comp, String, String)> open) {
  final held = l.comps.where((b) => b.type == 'pb_no' && b.s.pr).toList();
  if (held.isEmpty) return false;
  final own = {c.id, ...l.comps.where((a) => a.attach == c.id).map((a) => a.id)};
  final closable = [
    for (final g in open)
      if (!own.contains(g.$1.id)) ('${g.$1.id}.${g.$2}', '${g.$1.id}.${g.$3}')
  ];
  for (final b in held) {
    final st = b.s.pr;
    b.s.pr = false;
    final n = l.buildNets(extra: closable);
    b.s.pr = st;
    if (!_fed(n, '${c.id}.A1')) return true;
  }
  return false;
}
