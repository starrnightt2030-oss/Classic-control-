// A schematic the student drew → the same circuit on the real panel: every contact drawn
// in the schematic is given a real pair of terminals on its device (a contactor's 13-14
// and 21-22, then an auxiliary block; a relay's changeovers; a timer's 15-16-18; the
// overload's 95-96 / 97-98), and the wires follow. buildExercise then mounts the devices.
import '../schem/model.dart';
import '../sim/circuits.dart';
import '../sim/engine.dart';

class SchemToPanel {
  final Circuit? circuit;
  final List<String> warnings;
  const SchemToPanel(this.circuit, this.warnings);
}

/// the engine device types the panel lab can mount from a schematic
const _mountable = {'sup', 'mcb1', 'mcb2', 'mcb3', 'mcb4', 'fuse', 'kc', 'ol', 'relay', 'timer', 'counter', 'pb_no', 'pb_nc', 'estop', 'sel', 'lamp', 'motor', 'ls'};

SchemToPanel schemToPanel(SchemDoc doc, {String title = 'دائرتي'}) {
  final sim = doc.toSim();
  final l = sim.lab;
  final warn = <String>[...sim.warnings];
  final hosts = {for (final c in l.comps) if (c.type != 'contact') c.id: c};
  // ---- terminal pairs for each drawn contact
  final rename = <String, String>{}; // 'contactId.1' → 'K1.13'
  final usedNo = <String, int>{}, usedNc = <String, int>{};
  final needAux = <String>{};
  const kcNo = [('13', '14'), ('53', '54'), ('83', '84')], kcNc = [('21', '22'), ('61', '62'), ('71', '72')];
  // changeover devices: each contact takes one changeover (common, NC, NO)
  const relaySets = [('11', '12', '14'), ('21', '22', '24')], oneSet = [('15', '16', '18')];
  // changeover in use: (first contact, its side or 'both', which of its pins is the common)
  final coUse = <String, (String, String, String)>{};
  for (final c in l.comps.where((c) => c.type == 'contact')) {
    final h = c.attach == null ? null : hosts[c.attach];
    final kind = (c.p['kind'] as String?) ?? 'NO';
    final no = kind.endsWith('NO');
    (String, String)? pair;
    if (h == null) {
      warn.add('التلامس ${c.id} لا يتبع جهازًا، فلن يُركَّب.');
    } else if (h.type == 'kc') {
      final used = no ? usedNo : usedNc;
      final i = used[h.id] ?? 0;
      final list = no ? kcNo : kcNc;
      if (i < list.length) {
        pair = list[i];
        used[h.id] = i + 1;
        if (i > 0) needAux.add(h.id);
      } else {
        warn.add('الكونتاكتور ${h.id} عليه تلامسات ${no ? 'مفتوحة' : 'مغلقة'} أكثر من ${list.length}، فلن يُركَّب ${c.id}.');
      }
    } else if (h.type == 'ol') {
      pair = no ? ('97', '98') : ('95', '96');
    } else if (h.type == 'relay' || h.type == 'timer' || h.type == 'counter') {
      // a changeover gives one NO and one NC on a shared common: a free changeover first,
      // then the free side of one in use when the two contacts meet on one net there
      final sets = h.type == 'relay' ? relaySets : oneSet;
      final side = no ? 'NO' : 'NC';
      var done = false;
      for (var k = 0; k < sets.length && !done; k++) {
        final key = '${h.id}#$k';
        if (!coUse.containsKey(key)) {
          final s = sets[k];
          pair = no ? (s.$1, s.$3) : (s.$1, s.$2);
          coUse[key] = (c.id, side, '1');
          done = true;
        }
      }
      for (var k = 0; k < sets.length && !done; k++) {
        final key = '${h.id}#$k';
        final u = coUse[key];
        if (u == null || u.$2 == side || u.$2 == 'both') continue;
        final first = u.$1;
        final fCommon = '$first.${u.$3}', fOther = '$first.${u.$3 == '1' ? '2' : '1'}';
        String? mine; // which of my pins is the common
        var flipFirst = false;
        for (final pin in const ['1', '2']) {
          if (mine != null) break;
          if (_sameNet(l.wires, fCommon, '${c.id}.$pin')) mine = pin;
        }
        for (final pin in const ['1', '2']) {
          if (mine != null) break;
          if (_sameNet(l.wires, fOther, '${c.id}.$pin')) {
            mine = pin;
            flipFirst = true;
          }
        }
        if (mine == null) continue;
        final s = sets[k];
        if (flipFirst) {
          // the first contact turns round: its other end is the common
          final t1 = rename['$first.1']!, t2 = rename['$first.2']!;
          rename['$first.1'] = t2;
          rename['$first.2'] = t1;
        }
        final other = no ? s.$3 : s.$2;
        rename['${c.id}.$mine'] = '${h.id}.${s.$1}';
        rename['${c.id}.${mine == '1' ? '2' : '1'}'] = '${h.id}.$other';
        coUse[key] = (first, 'both', u.$3);
        done = true;
      }
      if (!done) warn.add('${h.id} ليس عليه تلامس ${no ? 'مفتوح' : 'مغلق'} حر يناسب ${c.id}، فلن يُركَّب.');
      if (pair == null) continue;
    } else {
      warn.add('التلامس ${c.id} على ${h.id} غير مدعوم في معمل اللوحة.');
    }
    if (pair != null) {
      rename['${c.id}.1'] = '${h!.id}.${pair.$1}';
      rename['${c.id}.2'] = '${h.id}.${pair.$2}';
    }
  }
  // ---- devices the panel lab has
  final skipped = <String>{};
  for (final c in l.comps) {
    if (c.type == 'contact' || _mountable.contains(c.type)) continue;
    skipped.add(c.id);
    warn.add('${c.id} (${c.type}) غير موجود بعد في معمل اللوحة، فلم يُركَّب.');
  }
  // devices are named by their tag on the panel (S1, H1, M1), not by the drawing's ids
  final devTag = <String, String>{};
  final taken = {for (final c in l.comps) if (c.type != 'contact') c.id};
  for (final sym in doc.syms) {
    final eid = sim.compOf[sym.id];
    if (eid == null || eid != sym.id || hosts[eid] == null || sym.tag.isEmpty || devTag.containsKey(eid)) continue;
    var tag = sym.tag;
    for (var n = 2; taken.contains(tag) && tag != eid; n++) {
      tag = '${sym.tag}_$n';
    }
    if (tag == eid) continue;
    taken
      ..remove(eid)
      ..add(tag);
    devTag[eid] = tag;
  }
  String rid(String t) {
    final i = t.indexOf('.');
    final id = t.substring(0, i);
    final n = devTag[id];
    return n == null ? t : '$n${t.substring(i)}';
  }

  String r(String t) => rid(rename[t] ?? t);
  final named = {for (final h in hosts.keys) devTag[h] ?? h};
  final skippedNamed = {for (final k in skipped) devTag[k] ?? k};
  bool ok(String t) {
    final id = t.substring(0, t.indexOf('.'));
    return !skippedNamed.contains(id) && named.contains(id);
  }

  var wires = <Wire>[
    for (final w in l.wires)
      if (ok(r(w.a)) && ok(r(w.b))) _colored(r(w.a), r(w.b))
  ];
  // ---- an overload fed straight from a contactor's 2-4-6 sits on that contactor
  final olAttach = <String, String>{};
  for (final o in l.comps.where((c) => c.type == 'ol')) {
    for (final k in l.comps.where((c) => c.type == 'kc')) {
      final pairs = [('${k.id}.2', '${o.id}.1'), ('${k.id}.4', '${o.id}.3'), ('${k.id}.6', '${o.id}.5')];
      if (pairs.every((p) => _sameNet(wires, p.$1, p.$2))) {
        olAttach[o.id] = k.id;
        wires = [
          for (final w in wires)
            if (!pairs.any((p) => {w.a, w.b}.containsAll({p.$1, p.$2}))) w
        ];
        break;
      }
    }
    if (!olAttach.containsKey(o.id)) {
      warn.add('الأوفرلود ${o.id} لا يتغذى مباشرة من مخارج كونتاكتور 2-4-6، فسيُركَّب مستقلًا بقاعدة.');
    }
  }
  final finalParts = <PartSpec>[
    for (final c in l.comps)
      if (c.type != 'contact' && !skipped.contains(c.id))
        () {
          final p = {...c.p};
          if (c.type == 'kc' && needAux.contains(c.id)) p['aux'] = true;
          if (c.type == 'ol' && !olAttach.containsKey(c.id)) p['free'] = true;
          return Comp(devTag[c.id] ?? c.id, c.type, p: p, attach: olAttach[c.id]);
        }
  ];
  // two limit switches and a motor: the cart that runs between them (LS1 left, LS2 right)
  final lss = [for (final c in l.comps) if (c.type == 'ls') devTag[c.id] ?? c.id]..sort();
  final motors = [for (final c in l.comps) if (c.type == 'motor' && !skipped.contains(c.id)) devTag[c.id] ?? c.id]..sort();
  final track = lss.length == 2 && motors.isNotEmpty ? (motors.first, lss[0], lss[1]) : null;
  if (lss.isNotEmpty && track == null) warn.add('مفاتيح نهاية الشوط تُركَّب على الطاولة وتُضغط باليد.');
  if (!l.comps.any((c) => c.type == 'sup')) warn.add('لا يوجد مصدر تغذية في المخطط.');
  if (finalParts.isEmpty) return SchemToPanel(null, warn);
  return SchemToPanel(
    Circuit(
      id: 'schem_custom',
      group: 'دوائري',
      title: title,
      short: title,
      desc: 'الدائرة التي رسمتها، مركّبة على لوحة حقيقية وموصّلة كما في مخططك.',
      tip: 'اضغط «بدء من جديد» لتُزال الأسلاك وتوصّلها بنفسك من المخطط.',
      parts: finalParts,
      wires: wires,
      mech: [...doc.mech],
      track: track,
      trackStart: 0.5,
      tasks: const [],
    ),
    warn,
  );
}

/// a wire in the usual colours: L1 brown, L2 black, L3 grey on the power side, earth
/// green-yellow, neutral blue, control red
Wire _colored(String a, String b) {
  String? phase(String t) {
    final term = t.substring(t.indexOf('.') + 1);
    return switch (term) {
      'L1' || 'U1' || 'U2' => 'br',
      'L2' || 'V1' || 'V2' => 'bk',
      'L3' || 'W1' || 'W2' => 'gr',
      'PE' => 'gy',
      'N' => 'bu',
      _ => null,
    };
  }

  final pa = phase(a), pb = phase(b);
  final col = pa ?? pb;
  if (col == 'bu') return Wire(a, b, col: 'bu');
  if (col == null) return Wire(a, b);
  return Wire(a, b, col: col, power: true);
}

bool _sameNet(List<Wire> wires, String a, String b) {
  final parent = <String, String>{};
  String f(String x) {
    while (parent[x] != null && parent[x] != x) {
      x = parent[x]!;
    }
    return x;
  }

  for (final w in wires) {
    final x = f(w.a), y = f(w.b);
    if (x != y) parent[x] = y;
  }
  return f(a) == f(b);
}
