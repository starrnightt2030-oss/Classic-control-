// Painting the schematic sheet: frame, title block, wires, symbols, live state.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';

import 'model.dart';
import 'symbols.dart';
import '../ui/perf.dart';

/// live look of one symbol from the running simulation
SymLook? lookOf(SPlaced s, SchemSim? sim) {
  if (sim == null) return null;
  final l = sim.lab;
  final c = l.byId(sim.compOf[s.id] ?? '');
  switch (s.d.role) {
    case SymRole.source:
      return SymLook(energised: l.power);
    case SymRole.contact:
      return SymLook(closed: c?.s.on ?? false);
    case SymRole.hostPart:
      if (s.sym == 'coil_cntr') return SymLook(energised: c?.s.rst ?? false, note: (c?.s.rst ?? false) ? 'RESET' : null);
      if (s.sym == 'coil_cntd') return SymLook(energised: c?.s.dn ?? false);
      return SymLook(closed: c?.s.on ?? false);
    case SymRole.host:
      if (c == null) return const SymLook();
      if (c.type == 'ol') {
        return SymLook(fault: c.s.trip, note: c.s.trip ? 'TRIP' : '${c.s.current.toStringAsFixed(1)} / ${c.num_('set').toStringAsFixed(1)} A');
      }
      String? note;
      if (c.type == 'timer' && (c.p['mode'] == 'off' ? (!c.s.on && c.s.sw) : c.s.on)) note = '${math.min(c.s.el, c.num_('T')).toStringAsFixed(1)}s';
      if (c.type == 'counter') note = '${c.s.cnt} / ${c.num_('N').round()}';
      if (c.s.hum) note = 'HUM';
      if (c.s.dead) note = 'BURNT';
      return SymLook(energised: c.s.on, fault: c.s.hum || c.s.dead, note: note);
    case SymRole.device:
      if (c == null) return const SymLook();
      switch (c.type) {
        case 'pb_no':
          return SymLook(closed: c.s.pr);
        case 'pb_nc':
          return SymLook(closed: !c.s.pr);
        case 'estop':
          return SymLook(closed: !c.s.lat);
        case 'sel':
          return SymLook(closed: c.s.pos != 0);
        case 'ls':
          return SymLook(closed: s.d.kind == 'NC' ? !c.s.act : c.s.act);
        case 'prox':
          return SymLook(closed: c.s.act);
        case 'tb':
          return const SymLook(closed: true);
        case 'trafo':
        case 'psu':
          return SymLook(energised: c.s.k > 0.05);
        case 'phr':
          return SymLook(closed: c.s.on);
        case 'lamp':
          return SymLook(energised: !c.s.dead && c.s.v > c.num_('V') * 0.6, fault: c.s.dead);
        case 'motor1':
          final bad = c.s.mode == 'single' || c.s.mode == 'over' || c.s.mode == 'dead';
          final mode = {'run': c.s.dir < 0 ? 'RUN <' : 'RUN >', 'single': 'HUM', 'over': 'OVERVOLT', 'dead': 'BURNT'}[c.s.mode];
          return SymLook(energised: c.s.mode == 'run' && c.s.spd > 0.02, fault: bad, angle: c.s.ang, note: mode == null ? null : '$mode · ${c.s.current.toStringAsFixed(1)} A');
        case 'motor':
          final run = c.s.mode == 'star' || c.s.mode == 'delta';
          final bad = c.s.mode == 'single' || c.s.mode == 'over' || c.s.mode == 'dead';
          final mode = {'star': 'STAR', 'delta': 'DELTA', 'single': 'PHASE LOSS', 'over': 'OVERVOLT', 'dead': 'BURNT'}[c.s.mode];
          return SymLook(
              energised: run && c.s.spd > 0.02,
              fault: bad,
              angle: c.s.ang,
              note: mode == null ? null : '$mode · ${(c.s.spd * 1450).round()} rpm · ${c.s.current.toStringAsFixed(1)} A');
        default: // breakers, fuse
          return SymLook(closed: c.s.on, fault: c.s.trip);
      }
  }
}

/// the paper: shadow, white sheet, grid dots, border and title block
void paintPaper(Canvas c, SchemDoc doc, {bool print = false, String date = ''}) {
  const g = kG;
  final w = doc.sheetW * g, h = doc.sheetH * g;
  final sheet = Rect.fromLTWH(0, 0, w, h);
  if (!print) c.drawShadow(Path()..addRect(sheet), Colors.black, 16, false);
  c.drawRect(sheet, Paint()..color = Colors.white);
  if (!print) {
    final xy = <double>[
      for (var x = 1; x < doc.sheetW; x++)
        for (var y = 1; y < doc.sheetH; y++) ...[x * g, y * g]
    ];
    final pts = Float32List.fromList(xy);
    c.drawRawPoints(
        PointMode.points,
        pts,
        Paint()
          ..color = const Color(0xFFD5DBE5)
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round);
  }
  SheetPainter._frame(c, w, h, doc, date);
}

/// The paper under a live sheet, in its own layer: it only repaints when the sheet's
/// size, title or date change, not on every frame of a running simulation.
class SheetBgPainter extends CustomPainter {
  final SchemDoc doc;
  final String date;
  final double w, h;
  final String title;
  SheetBgPainter(this.doc, {this.date = ''})
      : w = doc.sheetW,
        h = doc.sheetH,
        title = doc.title;

  @override
  void paint(Canvas c, Size size) => paintPaper(c, doc, date: date);

  @override
  bool shouldRepaint(covariant SheetBgPainter old) => old.w != w || old.h != h || old.title != title || old.date != date;
}

class SheetPainter extends CustomPainter {
  final SchemDoc doc;
  final SchemSim? sim;
  final Map<int, int> flows; // document wire index → ±1
  final Set<int> flash;
  final double phase;
  final String? selected;
  final int? selWire;
  final String? pending;
  final (Offset, Offset, bool)? drag; // from pin (grid), to (grid), from-pin up
  /// instruments on the sheet: red probe pin, black probe pin, clamped wire
  final (String?, String?, int?)? probes;
  final bool print; // no grid dots, no pin markers
  final String date;

  /// false when the paper (shadow, grid, frame, title block) is drawn underneath by a
  /// [SheetBgPainter] that is only repainted when the sheet itself changes
  final bool paper;
  SheetPainter(this.doc,
      {this.sim,
      this.flows = const {},
      this.flash = const {},
      this.phase = 0,
      this.selected,
      this.selWire,
      this.pending,
      this.drag,
      this.probes,
      this.print = false,
      this.date = '',
      this.paper = true});

  @override
  void paint(Canvas c, Size size) {
    const g = kG;
    if (paper) paintPaper(c, doc, print: print, date: date);
    _wires(c);
    final nums = doc.contactNumbers();
    // timed contacts take the delay kind (IEC arc direction) from their coil
    final offTags = {for (final s in doc.syms) if (s.sym == 'coil_kto' || (s.sym == 'coil_kt' && s.p['mode'] == 'off')) s.tag};
    for (final s in doc.syms) {
      c.save();
      c.translate(s.x * g, s.y * g);
      c.save();
      symTransform(c, s.d.w, s.d.h, s.rot, s.flip);
      paintSymbol(c, s.d, look: lookOf(s, sim), tag: s.tag, p: (s.sym == 'tno' || s.sym == 'tnc') && offTags.contains(s.tag) ? {...s.p, 'mode': 'off'} : s.p, contactNo: nums[s.id] ?? '', rot: s.rot, flip: s.flip);
      c.restore();
      if (s.p['burnt'] == true) _burnt(c, s);
      c.restore();
      if (s.id == selected) {
        c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(s.x * g, s.y * g, s.size.width * g, s.size.height * g).inflate(8), const Radius.circular(6)), Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xFF3D8BFF));
      }
    }
    if (!print && sim == null) _pins(c);
    final pr = probes;
    if (pr != null) _instruments(c, pr);
    final dg = drag;
    if (dg != null) {
      final a = dg.$1 * g, b = dg.$2 * g;
      final p = Path()
        ..moveTo(a.dx, a.dy)
        ..lineTo(a.dx, b.dy)
        ..lineTo(b.dx, b.dy);
      c.drawPath(p, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0xFF3D8BFF));
      c.drawCircle(b, 6, Paint()..color = const Color(0x553D8BFF));
    }
  }

  void _instruments(Canvas c, (String?, String?, int?) pr) {
    const g = kG;
    void probe(String? pin, Color col, bool left) {
      final at = pin == null ? null : doc.pinPos(pin);
      if (at == null) return;
      final o = at * g;
      final dir = Offset(left ? -0.42 : 0.42, -0.9);
      final tip = o + dir * 9, end = o + dir * 52;
      // lead
      final lead = Path()
        ..moveTo(end.dx, end.dy)
        ..quadraticBezierTo(end.dx + (left ? -30 : 30), end.dy - 10, end.dx + (left ? -44 : 44), end.dy + 26);
      c.drawPath(lead, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = col);
      c.drawLine(tip, end, Paint()
        ..strokeWidth = 7
        ..strokeCap = StrokeCap.round
        ..color = col);
      c.drawLine(tip + dir * 3.2, tip + dir * 3.2 + Offset(-dir.dy, dir.dx) * 6, Paint()
        ..strokeWidth = 2
        ..color = col);
      c.drawLine(o, tip, Paint()
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFFB8C0CC));
      c.drawCircle(o, 5, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = col);
    }

    probe(pr.$1, const Color(0xFFE53935), false);
    probe(pr.$2, const Color(0xFF111111), true);
    final wi = pr.$3;
    if (wi != null && wi < doc.wires.length) {
      final r = doc.route(doc.wires[wi]);
      if (r != null && r.length >= 2) {
        var best = 0, bl = -1.0;
        for (var k = 0; k < r.length - 1; k++) {
          final d = (r[k + 1] - r[k]).distance;
          if (d > bl) {
            bl = d;
            best = k;
          }
        }
        final m = (r[best] + r[best + 1]) / 2 * g;
        final vertical = (r[best].dx - r[best + 1].dx).abs() < 0.01;
        c.save();
        c.translate(m.dx, m.dy);
        if (vertical) c.rotate(math.pi / 2);
        final jaw = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..strokeCap = StrokeCap.round
          ..color = const Color(0xFFE8541E);
        c.drawOval(const Rect.fromLTRB(-8, -15, 8, 15), Paint()..color = const Color(0x33E8541E));
        c.drawArc(const Rect.fromLTRB(-8, -15, 8, 15), -math.pi * 0.45, math.pi * 0.9, false, jaw);
        c.drawArc(const Rect.fromLTRB(-8, -15, 8, 15), math.pi * 0.55, math.pi * 0.9, false, jaw);
        c.drawLine(const Offset(0, -15), const Offset(0, -34), Paint()
          ..strokeWidth = 9
          ..strokeCap = StrokeCap.round
          ..color = const Color(0xFF2B2F27));
        c.restore();
      }
    }
  }

  void _burnt(Canvas c, SPlaced s) {
    final r = Rect.fromLTWH(0, 0, s.size.width * kG, s.size.height * kG);
    c.drawRect(r.deflate(2), Paint()..color = const Color(0x332A0A0A));
    final tp = TextPainter(
        text: const TextSpan(text: 'محترق', style: TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w800)), textDirection: TextDirection.rtl)
      ..layout();
    final box = Rect.fromCenter(center: Offset(r.center.dx, -8), width: tp.width + 10, height: tp.height + 2);
    c.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(4)), Paint()..color = kBad);
    tp.paint(c, box.topLeft + const Offset(5, 1));
  }

  static void _frame(Canvas c, double w, double h, SchemDoc doc, String date) {
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..color = kInk
      ..strokeWidth = 1.6;
    c.drawRect(Rect.fromLTWH(10, 10, w - 20, h - 20), pen);
    // title block, bottom-right
    const bw = 360.0, bh = 66.0;
    final r = Rect.fromLTWH(w - 10 - bw, h - 10 - bh, bw, bh);
    c.drawRect(r, Paint()..color = Colors.white);
    c.drawRect(r, pen);
    c.drawLine(Offset(r.left, r.top + 30), Offset(r.right, r.top + 30), pen..strokeWidth = 1);
    c.drawLine(Offset(r.left + 220, r.top + 30), Offset(r.left + 220, r.bottom), pen);
    void t(String s, Offset at, double size, {bool bold = false, TextDirection dir = TextDirection.rtl, double maxW = 340}) {
      final tp = TextCache.get(s, TextStyle(fontSize: size, color: kInk, fontWeight: bold ? FontWeight.w700 : FontWeight.w500, fontFamily: 'Cairo'),
          dir: dir, maxLines: 1, ellipsis: '…', maxWidth: maxW);
      tp.paint(c, at - Offset(dir == TextDirection.rtl ? tp.width : 0, tp.height / 2));
    }

    t(doc.title, Offset(r.right - 10, r.top + 15), 15, bold: true);
    t('أكاديمية التحكم الكهربائي', Offset(r.right - 10, r.top + 48), 11.5, maxW: 130);
    t(date.isEmpty ? 'لوحة 1/1' : date, Offset(r.left + 10, r.top + 48), 11, dir: TextDirection.ltr, maxW: 200);
  }

  void _pins(Canvas c) {
    final used = <String, int>{};
    for (final w in doc.wires) {
      used[w.a] = (used[w.a] ?? 0) + 1;
      used[w.b] = (used[w.b] ?? 0) + 1;
    }
    for (final s in doc.syms) {
      for (final pn in s.d.pins) {
        final k = '${s.id}.${pn.id}';
        final o = s.pinPos(pn) * kG;
        final isP = k == pending;
        c.drawCircle(o, isP ? 6 : 3.6, Paint()..color = isP ? const Color(0x663D8BFF) : (used.containsKey(k) ? const Color(0xFF1B2330) : const Color(0xFFFFFFFF)));
        c.drawCircle(o, isP ? 6 : 3.6, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = const Color(0xFF3D8BFF));
      }
    }
  }

  void _wires(Canvas c) {
    const g = kG;
    final n = sim?.lab.nets;
    final pinTerm = sim?.pinToTerm ?? const <String, String>{};
    final nums = doc.wireNumbers();
    final ends = <Offset, int>{};
    for (var i = 0; i < doc.wires.length; i++) {
      final w = doc.wires[i];
      final pts = doc.route(w);
      if (pts == null) continue;
      final path = Path()..moveTo(pts.first.dx * g, pts.first.dy * g);
      for (final p in pts.skip(1)) {
        path.lineTo(p.dx * g, p.dy * g);
      }
      for (final p in pts) {
        ends[p] = (ends[p] ?? 0) + 1;
      }
      final term = pinTerm[w.a];
      final live = n != null && term != null && n.live(term);
      final hot = flash.contains(i);
      if (i == selWire) {
        c.drawPath(path, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0x553D8BFF));
      }
      if (hot) {
        c.drawPath(path, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 9
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
          ..color = kBad.withValues(alpha: 0.5 + 0.5 * math.sin(phase * math.pi * 12)));
      }
      final own = wireColor(w.c);
      Color col = own ?? kInk;
      if (live) {
        final ph = n.phaseOf(term);
        final liveCol = switch (ph) { 'N' => const Color(0xFF2F7FE0), 'PE' => const Color(0xFF2EAA4A), _ => const Color(0xFFC62828) };
        if (own == null) {
          col = liveCol;
        } else {
          // a coloured wire keeps its colour; a soft halo shows it is live
          c.drawPath(path, Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 7
            ..strokeJoin = StrokeJoin.round
            ..color = liveCol.withValues(alpha: 0.22));
        }
      }
      c.drawPath(path, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = live || own != null ? 2.4 : 1.8
        ..strokeJoin = StrokeJoin.round
        ..color = col);
      if (w.c == 'gnye') {
        // green-yellow: yellow stripes over the green
        final stripe = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = const Color(0xFFFFD60A);
        for (final m in path.computeMetrics()) {
          for (var t = 0.0; t < m.length; t += 10) {
            c.drawPath(m.extractPath(t, math.min(t + 5, m.length)), stripe);
          }
        }
      }
      final f = flows[i];
      if (f != null) {
        final dash = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..color = const Color(0xFFFFA000);
        for (final m in path.computeMetrics()) {
          const seg = 7.0, gap = 13.0;
          final shift = (phase * 3 % 1) * (seg + gap);
          for (var t = -seg - gap + shift; t < m.length; t += seg + gap) {
            final s0 = f > 0 ? t : m.length - t - seg;
            final x0 = s0.clamp(0.0, m.length).toDouble(), x1 = (s0 + seg).clamp(0.0, m.length).toDouble();
            if (x1 - x0 > 0.5) c.drawPath(m.extractPath(x0, x1), dash);
          }
        }
      }
      // wire number at the middle of the longest segment
      if (pts.length >= 2) {
        var best = 0, bl = 0.0;
        for (var k = 0; k < pts.length - 1; k++) {
          final d = (pts[k + 1] - pts[k]).distance;
          if (d > bl) {
            bl = d;
            best = k;
          }
        }
        if (bl > 1.6) {
          final mid = (pts[best] + pts[best + 1]) / 2 * g;
          final vertical = (pts[best].dx - pts[best + 1].dx).abs() < 0.01;
          final tp = TextCache.get('${nums[i]}', const TextStyle(fontSize: 8.5, color: Color(0xFF6B7588), fontFamily: 'JetBrainsMono'));
          tp.paint(c, mid + (vertical ? Offset(3, -tp.height / 2) : Offset(-tp.width / 2, -tp.height - 1)));
        }
      }
    }
    // junction dots where three or more wire ends meet
    for (final e in ends.entries) {
      if (e.value >= 3) c.drawCircle(e.key * g, 3.4, Paint()..color = kInk);
    }
  }

  @override
  bool shouldRepaint(covariant SheetPainter old) => true;
}

/// distance (grid units) from a point to a wire's route
double wireDistance(SchemDoc d, SWire w, Offset p) {
  final pts = d.route(w);
  if (pts == null || pts.length < 2) return double.infinity;
  return nearestLeg(pts, p).$2;
}

/// the bill of materials page (A4 portrait, 1 px = 1 pt × [k])
void paintBom(Canvas c, SchemDoc d, {double k = 2, String date = ''}) {
  const w = 595.0, h = 842.0;
  c.scale(k);
  c.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = Colors.white);
  void t(String s, double xRight, double y, double size, {bool bold = false, Color col = kInk, double maxW = 500, TextDirection dir = TextDirection.rtl}) {
    final tp = TextCache.get(s, TextStyle(fontSize: size, color: col, fontWeight: bold ? FontWeight.w700 : FontWeight.w500, fontFamily: 'Cairo', height: 1.3),
        dir: dir, maxLines: 2, ellipsis: '…', maxWidth: maxW);
    tp.paint(c, Offset(dir == TextDirection.rtl ? xRight - tp.width : xRight, y));
  }

  t('قائمة مكونات الدائرة', w - 40, 40, 22, bold: true);
  t(d.title, w - 40, 72, 14, col: const Color(0xFF3D4A5E));
  t(date, 40, 76, 11, dir: TextDirection.ltr, col: const Color(0xFF6B7588));
  final line = Paint()
    ..color = const Color(0xFFCBD3DF)
    ..strokeWidth = 1;
  var y = 110.0;
  c.drawRect(Rect.fromLTWH(40, y, w - 80, 26), Paint()..color = const Color(0xFF0F2150));
  t('الرمز', w - 50, y + 3, 12, bold: true, col: Colors.white);
  t('المكوّن', w - 130, y + 3, 12, bold: true, col: Colors.white);
  t('المواصفات', w - 330, y + 3, 12, bold: true, col: Colors.white);
  y += 26;
  var i = 0;
  for (final (tag, name, spec) in d.bom()) {
    if (i.isOdd) c.drawRect(Rect.fromLTWH(40, y, w - 80, 26), Paint()..color = const Color(0xFFF2F5FA));
    t(tag, w - 50, y + 4, 12, bold: true, dir: TextDirection.ltr, maxW: 70);
    t(name, w - 130, y + 4, 12, maxW: 190);
    t(spec, w - 330, y + 4, 11, col: const Color(0xFF3D4A5E), maxW: 210);
    y += 26;
    c.drawLine(Offset(40, y), Offset(w - 40, y), line);
    i++;
    if (y > h - 80) break;
  }
  t('عدد الأسلاك في الرسم: ${d.wires.length}', w - 40, y + 18, 11, col: const Color(0xFF6B7588));
  t('أكاديمية التحكم الكهربائي · Control Academy', w - 40, h - 40, 10, col: const Color(0xFF8A94A6));
}
