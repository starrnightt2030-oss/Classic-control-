// Closed-panel training for the production lines: the line's panel is a real cabinet.
// It starts with its door shut; the student opens it, wires the back plate and the
// door's inner side freely, tests, lays the wires into the trunking (the covers go on),
// shuts the door and runs the line from the switches on its front.
//
// The plate is the line's panel-lab exercise with slotted ducts round every rail
// (buildCabinet); the door's front is drawn over the plate when it is shut
// (CabinetDoorPainter), its devices placed by [cabinetFront].
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../sim/circuits.dart';
import 'exercise.dart';
import 'model.dart';
import 'paint.dart';

/// the production lines that come as a closed panel
const kCabinetLines = {'l_belt', 'l_tank2', 'l_gate'};

/// width of a duct and the clearance kept between it and the devices (mm)
const double kDuctW = 40, _clear = 16, _side = 12;

/// The line's exercise on a cabinet plate: the same devices (so the same reference
/// wiring), the rails spaced out, a duct above and below every row of devices and one
/// down each side.
LabExercise buildCabinet(Circuit c) {
  final e = buildExercise(c);
  final d = e.doc;
  final oldW = d.plateW;
  const grow = 2 * (kDuctW + _side) + 8;
  final plate = [for (final p in d.parts) if (p.x < oldW) p];
  for (final p in d.parts) {
    p.x += p.x < oldW ? grow / 2 : grow;
  }
  d.plateW = oldW + grow;

  // the rows of devices, top to bottom: a rail and what sits on it
  final rails = [for (final p in plate) if (p.def == 'din_rail') p]..sort((a, b) => a.y.compareTo(b.y));
  final rows = <(Placed, Set<String>)>[for (final r in rails) (r, d.railLoad(r))];
  Rect band((Placed, Set<String>) row) {
    var r = row.$1.rect;
    for (final id in row.$2) {
      r = r.expandToInclude(d.byId(id)!.rect);
    }
    return r;
  }

  void shiftFrom(double y, double dy) {
    for (final p in plate) {
      if (p.y >= y - 0.01) p.y += dy;
    }
  }

  // room for a duct over the first row and between every two rows
  const top = _side + kDuctW + _clear;
  final b0 = band(rows.first);
  if (b0.top < top) shiftFrom(b0.top, top - b0.top);
  for (var i = 0; i + 1 < rows.length; i++) {
    final a = band(rows[i]), b = band(rows[i + 1]);
    final need = kDuctW + 2 * _clear;
    if (b.top - a.bottom < need) shiftFrom(b.top, need - (b.top - a.bottom));
  }
  final bands = [for (final r in rows) band(r)];
  final ys = <double>[
    bands.first.top - _clear - kDuctW,
    for (var i = 0; i + 1 < bands.length; i++) (bands[i].bottom + bands[i + 1].top) / 2 - kDuctW / 2,
    bands.last.bottom + _clear,
  ];
  final x0 = _side, x1 = d.plateW - _side;
  var n = 1;
  for (final y in ys) {
    d.parts.add(Placed('D${n++}', 'duct', x0 + kDuctW, y, p: {'len': x1 - x0 - 2 * kDuctW}));
  }
  final yTop = ys.first, yBot = ys.last + kDuctW;
  d.parts.add(Placed('D${n++}', 'duct', x0, yTop, p: {'len': yBot - yTop, 'vert': true}));
  d.parts.add(Placed('D${n++}', 'duct', x1 - kDuctW, yTop, p: {'len': yBot - yTop, 'vert': true}));
  d.plateH = math.max(d.plateH, yBot + _side + 10);
  d.cab = 'closed';
  return LabExercise(c, d, e.reference);
}

/// the door devices: on the door's inner side (the bench door) when it is open
bool onDoor(LabDoc d, Placed p) {
  final r = d.doorRect;
  return r != null && !p.structural && r.contains(p.rect.center);
}

/// what sits on the front of the shut door (mm, plate coordinates)
class CabinetFront {
  final Rect door, nameplate, handle, isolator, voltmeter, ammeter;
  final List<Offset> phaseLamps;

  /// a door device of the circuit → its face on the door
  final Map<String, Rect> faces;

  /// cable glands along the bottom edge, one for each cable to the bench
  final List<Offset> glands;
  const CabinetFront(
      {required this.door,
      required this.nameplate,
      required this.handle,
      required this.isolator,
      required this.voltmeter,
      required this.ammeter,
      required this.phaseLamps,
      required this.faces,
      required this.glands});
}

/// the face of a door device as it shows from the front (no terminal lugs)
Size faceSize(Placed p) {
  final i = p.d.info;
  if (i == null) return const Size(30, 30);
  return Size(i.wMm, i.hMm);
}

CabinetFront cabinetFront(LabDoc d) {
  final w = d.plateW, h = d.plateH;
  final door = Rect.fromLTWH(-6, -6, w + 12, h + 12);
  final cx = w / 2;
  final devs = [for (final p in d.parts) if (onDoor(d, p)) p];
  // lamps on one row, then the switches; left to right as on the door's inside, mirrored
  // (the inside is seen from the back)
  int order(Placed p) => p.d.engine == 'lamp' ? 0 : 1;
  final lamps = devs.where((p) => order(p) == 0).toList()..sort((a, b) => a.id.compareTo(b.id));
  final sws = devs.where((p) => order(p) == 1).toList()..sort((a, b) => a.id.compareTo(b.id));
  const pitch = 74.0, rowH = 78.0;
  final perRow = math.max(2, ((w - 90) / pitch).floor());
  final faces = <String, Rect>{};
  var y = 238.0;
  for (final group in [lamps, sws]) {
    for (var i = 0; i < group.length; i += perRow) {
      final row = group.sublist(i, math.min(group.length, i + perRow));
      final x0 = cx - (row.length - 1) * pitch / 2;
      for (var k = 0; k < row.length; k++) {
        final s = faceSize(row[k]);
        faces[row[k].id] = Rect.fromCenter(center: Offset(x0 + k * pitch, y), width: s.width, height: s.height);
      }
      y += rowH;
    }
  }
  final isoY = math.max(y + 40, h - 120);
  final cables = d.parts.where((p) => !p.structural && p.x >= w && !onDoor(d, p) && (p.d.engine.startsWith('motor') || p.d.machine != null)).length;
  return CabinetFront(
    door: door,
    nameplate: Rect.fromCenter(center: Offset(cx, 34), width: math.min(300, w - 120), height: 26),
    handle: Rect.fromLTWH(w - 34, h / 2 - 50, 20, 100),
    isolator: Rect.fromCenter(center: Offset(cx, isoY), width: 78, height: 78),
    voltmeter: Rect.fromCenter(center: Offset(cx - 95, 160), width: 64, height: 64),
    ammeter: Rect.fromCenter(center: Offset(cx + 95, 160), width: 64, height: 64),
    phaseLamps: [for (var i = -1; i <= 1; i++) Offset(cx + i * 58, 86)],
    faces: faces,
    glands: [for (var i = 0; i < math.max(1, cables); i++) Offset(w * 0.55 + i * 34, h + 6)],
  );
}

/// The front of the shut door: sheet steel, the name plate, phase lamps, the meters,
/// the main isolator, the lock handle, the holes the devices sit in and the cables
/// leaving through the glands. The devices' faces and the meters' needles are drawn
/// over it by the lab page.
class CabinetDoorPainter extends CustomPainter {
  final LabDoc doc;
  final CabinetFront f;
  final String title;

  /// supply phases live (phase lamps) and the main isolator closed
  final List<bool> phases;
  final bool isoOn;

  /// where the cables go on the bench (mm)
  final List<Offset> cableTo;
  CabinetDoorPainter(this.doc, this.f, this.title, {required this.phases, required this.isoOn, required this.cableTo});

  @override
  void paint(Canvas c, Size size) {
    Rect px(Rect r) => Rect.fromLTRB(r.left * kPx, r.top * kPx, r.right * kPx, r.bottom * kPx);
    final door = px(f.door);
    // the cabinet body: its rim shows round the door
    final body = RRect.fromRectAndRadius(door.inflate(5 * kPx), Radius.circular(6 * kPx));
    c.drawShadow(Path()..addRRect(body), Colors.black, 22, false);
    c.drawRRect(body, Paint()..color = const Color(0xFF8B949C));
    final rr = RRect.fromRectAndRadius(door, Radius.circular(4 * kPx));
    c.drawRRect(
        rr,
        Paint()
          ..shader = const LinearGradient(
                  begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFE4E8EB), Color(0xFFCBD1D6), Color(0xFFD9DEE2)], stops: [0, 0.6, 1])
              .createShader(door));
    // a pressed rim round the door's edge
    c.drawRRect(
        rr.deflate(7 * kPx),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 * kPx
          ..color = const Color(0x22000000));
    c.drawRRect(
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * kPx
          ..color = const Color(0xFF7D868E));
    // hinges on the right (the door swings open to the bench)
    for (final yy in [0.18, 0.82]) {
      final hr = Rect.fromLTWH(door.right - 2 * kPx, door.top + door.height * yy - 18 * kPx, 7 * kPx, 36 * kPx);
      c.drawRRect(RRect.fromRectAndRadius(hr, Radius.circular(2 * kPx)), Paint()..color = const Color(0xFF5E666E));
    }
    // ventilation louvres, bottom left
    final lv = Paint()
      ..color = const Color(0x33000000)
      ..strokeWidth = 2.2 * kPx
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 6; i++) {
      final y = door.bottom - (30 + i * 9) * kPx;
      c.drawLine(Offset(door.left + 26 * kPx, y), Offset(door.left + 86 * kPx, y), lv);
    }
    // the name plate
    final np = px(f.nameplate);
    c.drawRRect(RRect.fromRectAndRadius(np, Radius.circular(3 * kPx)), Paint()..color = const Color(0xFF1C2A3E));
    _text(c, title, np.center, 8.5, const Color(0xFFEAF2FF), bold: true);
    // phase lamps
    const names = ['L1', 'L2', 'L3'];
    for (var i = 0; i < 3; i++) {
      final o = f.phaseLamps[i] * kPx;
      _bezel(c, o, 13 * kPx);
      final on = i < phases.length && phases[i];
      c.drawCircle(
          o,
          9 * kPx,
          Paint()
            ..shader = RadialGradient(colors: on ? const [Color(0xFFFFFFFF), Color(0xFFFFF4D6), Color(0xFFE8D9A8)] : const [Color(0xFF9A9C9E), Color(0xFF6E7276)])
                .createShader(Rect.fromCircle(center: o, radius: 9 * kPx)));
      if (on) c.drawCircle(o, 16 * kPx, Paint()..color = const Color(0x40FFF6CC)..maskFilter = MaskFilter.blur(BlurStyle.normal, 6 * kPx));
      _tag(c, names[i], o + Offset(0, -21 * kPx));
    }
    // meter bezels (the dials are drawn by the page)
    for (final m in [f.voltmeter, f.ammeter]) {
      final r = px(m);
      c.drawRect(r.inflate(3 * kPx), Paint()..color = const Color(0xFF2A2F35));
    }
    _tag(c, 'فولت', px(f.voltmeter).bottomCenter + Offset(0, 8 * kPx));
    _tag(c, 'أمبير', px(f.ammeter).bottomCenter + Offset(0, 8 * kPx));
    // the holes of the circuit's own devices
    for (final e in f.faces.entries) {
      final r = px(e.value);
      _bezel(c, r.center, math.min(r.width, r.height) / 2 + 3 * kPx);
    }
    // main isolator: yellow plate, red rotary handle
    final iso = px(f.isolator);
    c.drawRRect(RRect.fromRectAndRadius(iso, Radius.circular(4 * kPx)), Paint()..color = const Color(0xFFF2C31B));
    c.drawRRect(
        RRect.fromRectAndRadius(iso, Radius.circular(4 * kPx)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 * kPx
          ..color = const Color(0xFF9C7A06));
    _text(c, '0', iso.center + Offset(-26 * kPx, -26 * kPx), 7, const Color(0xFF3A2E05), bold: true);
    _text(c, 'I', iso.center + Offset(26 * kPx, -26 * kPx), 7, const Color(0xFF3A2E05), bold: true);
    c.drawCircle(iso.center, 21 * kPx, Paint()..color = const Color(0xFFB01F1A));
    c.save();
    c.translate(iso.center.dx, iso.center.dy);
    c.rotate(isoOn ? 0 : -math.pi / 2);
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 12 * kPx, height: 46 * kPx), Radius.circular(5 * kPx)),
        Paint()..color = const Color(0xFFE53328));
    c.drawCircle(Offset(0, -17 * kPx), 2.4 * kPx, Paint()..color = Colors.white);
    c.restore();
    _tag(c, 'مفتاح العزل الرئيسي', iso.bottomCenter + Offset(0, 9 * kPx));
    // lock handle
    final hd = px(f.handle);
    c.drawRRect(RRect.fromRectAndRadius(hd, Radius.circular(6 * kPx)), Paint()..color = const Color(0xFF2B3036));
    c.drawRRect(RRect.fromRectAndRadius(hd.deflate(4 * kPx), Radius.circular(4 * kPx)), Paint()..color = const Color(0xFF454C54));
    c.drawCircle(hd.topCenter + Offset(0, 14 * kPx), 4 * kPx, Paint()..color = const Color(0xFFB8BEC4));
    _tag(c, 'افتح', hd.bottomCenter + Offset(0, 9 * kPx));
    // the cable glands
    for (final g in f.glands) {
      final o = g * kPx;
      c.drawRect(Rect.fromCenter(center: o, width: 16 * kPx, height: 10 * kPx), Paint()..color = const Color(0xFF3A4048));
      c.drawRect(Rect.fromCenter(center: o + Offset(0, 6 * kPx), width: 11 * kPx, height: 6 * kPx), Paint()..color = const Color(0xFF23272D));
    }
    // the cables: down out of the glands, along under the cabinet, up the gap beside the
    // bench and over into the motors and the machine
    final cable = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6 * kPx
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = const Color(0xFF1E2228);
    final sheen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2 * kPx
      ..color = const Color(0x40FFFFFF);
    final up = doc.plateW + LabDoc.benchGap / 2;
    for (var i = 0; i < f.glands.length && i < cableTo.length; i++) {
      final g = f.glands[i], t = cableTo[i];
      final low = f.door.bottom + 22 + (f.glands.length - 1 - i) * 9;
      final x = up - 9 + (f.glands.length - 1 - i) * 9;
      final over = t.dy - 16 - i * 6;
      final pts = [g, Offset(g.dx, low), Offset(x, low), Offset(x, over), Offset(t.dx, over), t];
      final path = _rounded(pts, 12);
      c.drawPath(path, cable);
      c.drawPath(path.shift(Offset(-1.4 * kPx, -1.4 * kPx)), sheen);
    }
  }

  /// a polyline (mm) with its corners rounded, in pixels
  static Path _rounded(List<Offset> pts, double r) {
    final p = Path()..moveTo(pts.first.dx * kPx, pts.first.dy * kPx);
    for (var i = 1; i < pts.length - 1; i++) {
      final a = pts[i - 1], b = pts[i], c = pts[i + 1];
      final d1 = (b - a), d2 = (c - b);
      final k1 = math.min(r, d1.distance / 2), k2 = math.min(r, d2.distance / 2);
      final p1 = d1.distance == 0 ? b : b - d1 / d1.distance * k1;
      final p2 = d2.distance == 0 ? b : b + d2 / d2.distance * k2;
      p
        ..lineTo(p1.dx * kPx, p1.dy * kPx)
        ..quadraticBezierTo(b.dx * kPx, b.dy * kPx, p2.dx * kPx, p2.dy * kPx);
    }
    p.lineTo(pts.last.dx * kPx, pts.last.dy * kPx);
    return p;
  }

  static void _bezel(Canvas c, Offset o, double r) {
    c.drawCircle(o, r + 1.5 * kPx, Paint()..color = const Color(0xFF9CA3A9));
    c.drawCircle(o, r, Paint()..color = const Color(0xFF2A2F35));
  }

  static void _tag(Canvas c, String t, Offset at) {
    final tp = TextPainter(
        text: TextSpan(text: t, style: TextStyle(fontSize: 5.2 * kPx, fontWeight: FontWeight.w700, color: const Color(0xFF1B1F24))),
        textDirection: TextDirection.rtl)
      ..layout();
    final r = Rect.fromCenter(center: at, width: tp.width + 6 * kPx, height: tp.height + 1.5 * kPx);
    c.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(1.5 * kPx)), Paint()..color = const Color(0xFFF7F8F9));
    c.drawRRect(
        RRect.fromRectAndRadius(r, Radius.circular(1.5 * kPx)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.5 * kPx
          ..color = const Color(0xFF8E969D));
    tp.paint(c, at - Offset(tp.width / 2, tp.height / 2));
  }

  static void _text(Canvas c, String t, Offset at, double size, Color col, {bool bold = false}) {
    final tp = TextPainter(
        text: TextSpan(text: t, style: TextStyle(fontSize: size * kPx, fontWeight: bold ? FontWeight.w800 : FontWeight.w500, color: col)),
        textDirection: TextDirection.rtl)
      ..layout();
    tp.paint(c, at - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant CabinetDoorPainter old) =>
      old.isoOn != isoOn || old.phases.toString() != phases.toString() || old.doc != doc || old.title != title;
}
