// The machines drawn from their Blender models (v2/models/render_machines.py): a
// still layer plus the moving parts as separate sprites, moved by the machine's state
// with the projection the renderer saved. Used on the panel lab's bench and as the
// flat view of the schematic's machine panel.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../schem/plant_paint.dart';
import '../sim/plant.dart';

class MachineSprite {
  final String kind;
  final double w, h;
  final List<List<double>> a; // 2×4: Blender world (m) → image pixels
  final Map<String, (Rect, ui.Image)> layers;
  final Map<String, Offset> lamps;
  final Map<String, List<double>> points;
  MachineSprite(this.kind, this.w, this.h, this.a, this.layers, this.lamps, this.points);

  /// image pixels of a world point
  Offset px(double x, double y, double z) => Offset(a[0][0] * x + a[0][1] * y + a[0][2] * z + a[0][3], a[1][0] * x + a[1][1] * y + a[1][2] * z + a[1][3]);

  /// image pixels of a world displacement
  Offset dpx(double x, double y, double z) => Offset(a[0][0] * x + a[0][1] * y + a[0][2] * z, a[1][0] * x + a[1][1] * y + a[1][2] * z);

  Offset point(String n, {double dz = 0}) {
    final p = points[n]!;
    return px(p[0], p[1], p[2] + dz);
  }
}

class MachineSprites {
  MachineSprites._();
  static Map<String, dynamic>? _json;
  static final Map<String, MachineSprite> _ready = {};
  static final Map<String, Future<MachineSprite?>> _loading = {};

  /// the sprite if it has loaded (start loading with [load])
  static MachineSprite? of(String kind) => _ready[kind];

  static Future<MachineSprite?> load(String kind) => _loading[kind] ??= _load(kind);

  static Future<void> loadAll() => Future.wait([for (final k in const ['cart', 'hoist', 'lift', 'sort', 'press', 'fill', 'belt', 'fan', 'gate', 'crusher', 'crane', 'oven', 'mixer', 'tank2', 'washer', 'hpress', 'line3', 'sort3', 'pack2', 'cutter', 'punch', 'shutter', 'traffic', 'chem', 'comp', 'parking', 'tunnel', 'bottle3', 'incline', 'drill', 'paint', 'carwash', 'silo', 'seal']) load(k)]);

  static Future<MachineSprite?> _load(String kind) async {
    try {
      _json ??= jsonDecode(await rootBundle.loadString('assets/panel/machine_sprites.json')) as Map<String, dynamic>;
      final j = _json![kind] as Map<String, dynamic>?;
      if (j == null) return null;
      final layers = <String, (Rect, ui.Image)>{};
      for (final e in (j['layers'] as Map<String, dynamic>).entries) {
        final b = (e.value as List).map((v) => (v as num).toDouble()).toList();
        final data = await rootBundle.load('assets/panel/mach_${kind}_${e.key}.webp');
        final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
        final img = (await codec.getNextFrame()).image;
        layers[e.key] = (Rect.fromLTWH(b[0], b[1], b[2], b[3]), img);
      }
      List<double> nums(Object? l) => (l as List).map((v) => (v as num).toDouble()).toList();
      final s = MachineSprite(
        kind,
        (j['w'] as num).toDouble(),
        (j['h'] as num).toDouble(),
        [for (final r in j['A'] as List) nums(r)],
        layers,
        {for (final e in (j['lamps'] as Map<String, dynamic>).entries) e.key: Offset(nums(e.value)[0], nums(e.value)[1])},
        {for (final e in (j['points'] as Map<String, dynamic>).entries) e.key: nums(e.value)},
      );
      return _ready[kind] = s;
    } catch (_) {
      return null; // no sprites (tests, old content): the lab draws the machine itself
    }
  }
}

/// a push button on a machine's own control station (the green / red buttons in the
/// Blender model): pressing it on the bench presses the panel button it doubles.
/// [role] is a panel button id (S1…) or 'start' / 'stop' (see [localButtonTarget]).
class LocalButton {
  final String role;
  final double x, y, z;
  final bool green;
  const LocalButton(this.role, this.x, this.y, this.z, {this.green = true});
}

/// where each machine's local buttons sit in its model (v2/models/machines.py)
const kLocalButtons = <String, List<LocalButton>>{
  'fan': [LocalButton('start', 0.86, -0.1, 1.33), LocalButton('stop', 0.99, -0.1, 1.33, green: false)],
  'belt': [LocalButton('start', 0.38, -0.47, 1.1), LocalButton('stop', 0.50, -0.47, 1.1, green: false)],
  'sort': [LocalButton('start', 0.38, -0.47, 1.1), LocalButton('stop', 0.50, -0.47, 1.1, green: false)],
  'fill': [LocalButton('start', 0.38, -0.37, 1.1), LocalButton('stop', 0.50, -0.37, 1.1, green: false)],
  'mixer': [LocalButton('start', 0.31, -0.39, 1.2), LocalButton('stop', 0.45, -0.39, 1.2, green: false)],
  'hoist': [LocalButton('S1', 1.3, -0.19, 1.25), LocalButton('S2', 1.3, -0.19, 1.18, green: false)],
  'lift': [LocalButton('S1', 1.9, -0.11, 1.1), LocalButton('S2', 1.9, -0.11, 3.7), LocalButton('S3', 1.9, -0.11, 6.3)],
  'press': [LocalButton('S1', -0.2, -0.75, 1.08), LocalButton('S2', 0.2, -0.75, 1.08), LocalButton('stop', 0, -0.75, 1.08, green: false)],
};

/// machines whose model has no control station get a small one drawn on the bench
/// beside them: (role, label, green)
const kLocalPanel = <String, List<(String, String, bool)>>{
  'crusher': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'oven': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'cart': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'tank2': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'washer': [('start', 'بدء', true), ('stop', 'إيقاف', false)],
  'hpress': [('S1', 'طلمبة', true), ('S2', 'كبس', true), ('stop', 'إيقاف', false)],
  'line3': [('start', 'تشغيل', true), ('stop', 'إيقاف', false), ('S00', 'طوارئ', false)],
  'sort3': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'pack2': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'cutter': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'punch': [('start', 'دورة', true), ('stop', 'إيقاف', false)],
  'shutter': [('S1', 'فتح', true), ('S2', 'غلق', true), ('stop', 'إيقاف', false)],
  'traffic': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'chem': [('start', 'بدء دفعة', true), ('stop', 'إيقاف', false)],
  'comp': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'drill': [('S1', 'دورة', true), ('stop', 'إيقاف', false)],
  'paint': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'carwash': [('S1', 'غسيل', true), ('stop', 'إيقاف', false)],
  'silo': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'seal': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'parking': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'tunnel': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'bottle3': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'incline': [('start', 'تشغيل', true), ('stop', 'إيقاف', false)],
  'gate': [('S1', 'فتح', true), ('S2', 'قفل', true), ('stop', 'إيقاف', false)],
  'crane': [('S1', 'رفع', true), ('S2', 'تنزيل', true), ('S3', 'يمين', true), ('S4', 'شمال', true), ('S5', 'قدام', true), ('S6', 'ورا', true)],
};

/// the roles of a machine's local buttons, on its model or on its drawn station
List<String> localRoles(String? kind) =>
    [for (final b in kLocalButtons[kind] ?? const <LocalButton>[]) b.role, if (!kLocalButtons.containsKey(kind)) for (final b in kLocalPanel[kind] ?? const <(String, String, bool)>[]) b.$1];

/// the panel button a local button presses: a named one, or for start / stop the
/// button marked as the machine's own («جنبها»), else S1 / S0, else the first of its kind.
/// [buttons] are (id, type pb_no / pb_nc, label).
String? localButtonTarget(String role, Iterable<(String, String, String)> buttons) {
  if (role != 'start' && role != 'stop') {
    return buttons.any((b) => b.$1 == role) ? role : null;
  }
  final type = role == 'start' ? 'pb_no' : 'pb_nc';
  final of = buttons.where((b) => b.$2 == type).toList();
  if (of.isEmpty) return null;
  return (of.where((b) => b.$3.contains('جنب')).firstOrNull ??
          of.where((b) => b.$1 == (role == 'start' ? 'S1' : 'S0')).firstOrNull ??
          of.first)
      .$1;
}

/// [p] (sprite pixels) in a canvas of [size] the sprite is fitted into, as the painter draws it
Offset spriteToCanvas(MachineSprite s, Size size, Offset p) {
  final k = (size.width / s.w) < (size.height / s.h) ? size.width / s.w : size.height / s.h;
  return Offset((size.width - s.w * k) / 2 + p.dx * k, (size.height - s.h * k) / 2 + p.dy * k);
}

/// what a machine shows now, from a Plant or from the panel lab's own machines
class MachineLook {
  final double x, z, door, ext;
  final double angle; // fan blades, flywheel, mixer hook: degrees
  final double y, heat; // crane bridge · oven temperature
  final int part; // press: 0 none · 1 raw · 2 pressed
  final List<(double, bool)> boxes; // sort: position, metal
  final List<(double, double)> bottles; // fill: position, level
  final bool stream;
  final Map<String, bool> lamps;
  final double ext2; // 3-size sorter: second pusher
  final List<(double, int, double)> parts; // 3-size sorter: position, size 0–2, pushed 0–1
  final List<(double, double)> items; // packing: position on the upper belt (≥ 1 falling), fall 0–1
  final List<(double, int)> cartons; // packing: position on the lower belt, products inside
  const MachineLook(
      {this.x = 0,
      this.z = 0,
      this.door = 1,
      this.ext = 0,
      this.angle = 0,
      this.y = 0,
      this.heat = 0,
      this.part = 0,
      this.boxes = const [],
      this.bottles = const [],
      this.stream = false,
      this.lamps = const {},
      this.ext2 = 0,
      this.parts = const [],
      this.items = const [],
      this.cartons = const []});

  static MachineLook ofPlant(Plant p, PlantIo? io) {
    bool on(String t) => io != null && io.has(t) && io.on(t);
    bool run(String t) => io != null && io.has(t) && io.motor(t).abs() > 0.01;
    Map<String, bool> lamps(List<String> s, {List<String> v = const [], List<String> m = const []}) => {
          for (final t in s) t: p.sensor(t),
          for (final t in v) t: on(t),
          for (final t in m) t: run(t),
        };
    return switch (p) {
      CartPlant c => MachineLook(x: c.x, lamps: {...lamps(['LS1', 'LS2']), 'RUN': run('M1')}),
      HoistPlant h => MachineLook(z: h.z, lamps: lamps(['B1', 'B2'])),
      LiftPlant l => MachineLook(z: l.z, door: l.door, lamps: {...lamps(['B1', 'B2', 'B3']), 'CAR': true}),
      SortPlant s => MachineLook(ext: s.ext, boxes: [for (final b in s.boxes) (b.s, b.metal)], lamps: lamps(['B1', 'B2', 'B3', 'B4'], v: ['Y1'], m: ['M1'])),
      PressPlant s => MachineLook(ext: s.ext, part: s.part == null ? 0 : (s.part!.pressed ? 2 : 1), lamps: lamps(['B1', 'B2', 'B3'], v: ['Y1'])),
      FillPlant f => MachineLook(
          bottles: [for (final b in f.bottles) (b.s, b.fill)],
          stream: on('Y1') && f.bottles.any((b) => (b.s - FillPlant.nozzle).abs() < 0.03),
          lamps: lamps(['B1', 'B2'], v: ['Y1'], m: ['M1'])),
      BeltPlant b => MachineLook(boxes: [for (final x in b.boxes) (x.s, false)], lamps: {...lamps(['B1']), 'M1': run('M1')}),
      FanPlant f => MachineLook(angle: f.angle, lamps: {'RUN': run('M1')}),
      CrusherPlant k => MachineLook(angle: k.angle),
      CranePlant k => MachineLook(x: k.x, y: k.y, z: k.z, lamps: lamps(['B1', 'B2', 'B3', 'B4', 'B5', 'B6'])),
      OvenPlant k => MachineLook(angle: k.angle, heat: k.temp, lamps: lamps(['B1'], v: ['E1'])),
      MixerPlant k => MachineLook(angle: k.angle, lamps: {...lamps(['B1']), 'RUN': run('M1')}),
      Tank2Plant k => MachineLook(z: k.level, lamps: lamps(['B1', 'B2'], m: ['M1', 'M2'])),
      WasherPlant _ => MachineLook(lamps: lamps(['B1'], v: ['Y1', 'Y2', 'Y3'])),
      HPressPlant k => MachineLook(z: k.z, lamps: lamps(['B1', 'B2'], v: ['Y1', 'Y2'])),
      Line3Plant k => MachineLook(boxes: [for (final b in k.boxes) (b.s, false)], lamps: lamps(['B1'], m: ['M1', 'M2', 'M3'])),
      Sort3Plant k => MachineLook(ext: k.ext1, ext2: k.ext2, parts: [for (final b in k.parts) (b.s, b.size, b.y)], lamps: lamps(['B1', 'B2', 'B3'], v: ['Y1', 'Y2'], m: ['M1'])),
      Pack2Plant k => MachineLook(
          items: [for (final b in k.items) (b.s, b.s >= 1 ? (b.dwell / Pack2Plant.fall).clamp(0.0, 1.0).toDouble() : 0.0)],
          cartons: [for (final c in k.cartons) (c.s, c.items)],
          lamps: lamps(['B1', 'B2'], m: ['M1', 'M2'])),
      CutterPlant k => MachineLook(x: k.x, z: k.knife, part: k.pieces, lamps: lamps(['B1', 'B2'], v: ['Y1'], m: ['M1'])),
      PunchPlant k => MachineLook(z: k.z, part: k.holes, lamps: lamps(['B1', 'B2'], v: ['Y1', 'Y2'])),
      ShutterPlant k => MachineLook(z: k.z, ext: k.car ? 1 : 0, lamps: {...lamps(['B1', 'B2', 'B3']), 'RUN': run('M1')}),
      TrafficPlant k => MachineLook(
          boxes: [for (final c in k.a) (c.s, false), for (final c in k.b) (c.s, true)], lamps: lamps(const [], v: ['R1', 'Y1', 'G1', 'R2', 'Y2', 'G2'])),
      ChemPlant k => MachineLook(z: k.level, angle: k.angle, lamps: lamps(['B1', 'B2'], v: ['Y1', 'Y2'], m: ['M1'])),
      CompressorPlant k => MachineLook(z: k.p, angle: k.angle, lamps: lamps(['B1'], v: ['Y1'])),
      ParkingPlant k => MachineLook(ext: k.arm, x: k.entry, y: k.exit, part: k.inside, lamps: lamps(['B1', 'B2', 'B3'], v: ['Y1'])),
      TunnelPlant k => MachineLook(heat: k.temp, angle: k.angle, boxes: [for (final b in k.trays) (b.s, b.fill >= 6)], lamps: lamps(['B1'], v: ['E1'], m: ['M1', 'M2'])),
      Bottle3Plant k => MachineLook(ext: k.head, parts: [for (final b in k.bottles) (b.s, k.done[b.id] ?? 0, b.fill)], lamps: lamps(['B1'], v: ['Y1', 'Y2', 'Y3'], m: ['M1'])),
      InclinePlant k => MachineLook(angle: k.angle, ext: k.jam ? 1 : 0, boxes: [for (final b in k.sacks) (b.s, false)], lamps: lamps(['B1'], v: ['P1'], m: ['M1'])),
      DrillPlant k => MachineLook(z: k.z, ext: k.clamp, part: k.part ? (k.drilled ? 2 : 1) : 0, lamps: lamps(['B1', 'B2', 'B3', 'B4'], v: ['Y1', 'Y2'], m: ['M1'])),
      PaintPlant k => MachineLook(angle: k.angle, parts: [for (final q in k.parts) (q.x, 0, q.done)], stream: on('Y1'), lamps: lamps(['B1'], v: ['Y1'], m: ['M1', 'M2'])),
      CarWashPlant k => MachineLook(x: k.x, angle: k.angle, lamps: lamps(['B1', 'B2'], v: ['Y1', 'Y2'])),
      SiloPlant k => MachineLook(z: k.level, y: k.chain, stream: run('M1'), lamps: lamps(['B1'], m: ['M1', 'M2'])),
      SealPlant k => MachineLook(z: k.z, heat: k.heat, parts: [for (final q in k.bags) (q.x, 0, q.done)], lamps: lamps(['B1', 'B2'], v: ['Y1', 'Y2'], m: ['M1'])),
      _ => const MachineLook(),
    };
  }
}

/// draws [s] fitted (contain) into the canvas
class MachineSpritePainter extends CustomPainter {
  final MachineSprite s;
  final MachineLook look;
  final int frame; // repaint key
  final bool background;

  /// the local buttons that can be pressed now: true while held
  final List<bool> local;
  MachineSpritePainter(this.s, this.look, this.frame, {this.background = false, this.local = const []});

  static final _img = Paint()..filterQuality = FilterQuality.medium;

  void _layer(Canvas c, String name, Offset by, {double opacity = 1}) {
    final l = s.layers[name];
    if (l == null) return;
    final (r, img) = l;
    final dst = r.shift(by);
    if (opacity < 1) {
      c.drawImageRect(img, Offset.zero & Size(img.width.toDouble(), img.height.toDouble()), dst, Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(0, 0, 0, opacity.clamp(0.0, 1.0)));
    } else {
      c.drawImageRect(img, Offset.zero & Size(img.width.toDouble(), img.height.toDouble()), dst, _img);
    }
  }

  /// the layer clipped to a box in the world (metres): the hull of its projected corners
  void _clipped(Canvas c, String name, Offset by, List<double> lo, List<double> hi, {double opacity = 1}) {
    final pts = [
      for (final x in [lo[0], hi[0]])
        for (final y in [lo[1], hi[1]])
          for (final z in [lo[2], hi[2]]) s.px(x, y, z)
    ]..sort((a, b) => a.dx != b.dx ? a.dx.compareTo(b.dx) : a.dy.compareTo(b.dy));
    double cross(Offset o, Offset a, Offset b) => (a.dx - o.dx) * (b.dy - o.dy) - (a.dy - o.dy) * (b.dx - o.dx);
    final hull = <Offset>[];
    for (final pass in [pts, pts.reversed.toList()]) {
      final start = hull.length;
      for (final p in pass) {
        while (hull.length >= start + 2 && cross(hull[hull.length - 2], hull.last, p) <= 0) {
          hull.removeLast();
        }
        hull.add(p);
      }
      hull.removeLast();
    }
    c.save();
    c.clipPath(Path()..addPolygon(hull, true));
    _layer(c, name, by, opacity: opacity);
    c.restore();
  }

  /// a level (0…1) of a layer between its saved bounds n_lo / n_hi, from the bottom up
  void _level(Canvas c, String layer, String n, double level) {
    final lo = s.points['${n}_lo'], hi = s.points['${n}_hi'];
    if (lo == null || hi == null || level <= 0.01) return;
    _clipped(c, layer, Offset.zero, [lo[0] - 0.05, lo[1] - 0.05, lo[2] - 0.05], [hi[0] + 0.05, hi[1] + 0.05, lo[2] + (hi[2] - lo[2]) * level.clamp(0.0, 1.0)]);
  }

  void _rope(Canvas c, Offset a, Offset b, double width) {
    c.drawLine(a, b, Paint()
      ..color = const Color(0xFF2A2F36)
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round);
  }

  @override
  void paint(Canvas c, Size size) {
    if (background) {
      final bg = Paint()
        ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF16233F), Color(0xFF0A1122)])
            .createShader(Offset.zero & size);
      c.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14)), bg);
    }
    final k = (size.width / s.w) < (size.height / s.h) ? size.width / s.w : size.height / s.h;
    c.save();
    c.translate((size.width - s.w * k) / 2, (size.height - s.h * k) / 2);
    c.scale(k);
    _layer(c, 'base', Offset.zero);
    final l = look;
    switch (s.kind) {
      case 'cart':
        _layer(c, 'cart', s.dpx(l.x * 2.8, 0, 0));
      case 'hoist':
        final dz = l.z * 0.95;
        final hook = s.points['hook'];
        if (s.points['rope'] != null && hook != null) {
          _rope(c, s.point('rope'), s.px(hook[0], hook[1], hook[2] + dz + 0.12), 5);
        }
        _layer(c, 'hook', s.dpx(0, 0, dz));
      case 'lift':
        final cz = l.z * 5.2;
        _layer(c, 'cw', s.dpx(0, 0, (1 - l.z) * 5.4 + 0.1));
        final rc = s.points['rope_car'];
        if (rc != null) _rope(c, s.px(rc[0], rc[1], rc[2]), s.px(rc[0], rc[1], cz + 2.6), 4);
        final at = s.dpx(0, 0, cz);
        _layer(c, 'car', at);
        if (l.door > 0.02) _layer(c, 'car_open', at, opacity: l.door);
      case 'sort':
        _layer(c, 'rod', s.dpx(0, l.ext * 0.55, 0));
        for (final (pos, metal) in l.boxes) {
          final p0 = s.points[metal ? 'proto_metal' : 'proto_plastic'];
          if (p0 == null) continue;
          _layer(c, metal ? 'metal' : 'plastic', s.dpx(0.11 + pos * (3.2 - 0.22) - p0[0], 0, 0));
        }
      case 'gate':
        _layer(c, 'leaf', s.dpx(-l.x * 2.2, 0, 0));
      case 'belt':
        final p0 = s.points['proto_box'];
        if (p0 != null) {
          // far boxes first, so the nearer ones overlap them
          for (final pos in [for (final b in l.boxes) b.$1]..sort()) {
            _layer(c, 'box', s.dpx(0.25 + pos * 3.85 - p0[0], 0, 0));
          }
        }
      case 'fan':
        // four blades repeat every 90°: the nearest of the six rendered steps of 15°
        final i = ((l.angle % 90) / 15).round() % 6;
        _layer(c, 'blades$i', Offset.zero);
      case 'crusher':
        _layer(c, 'fly${((l.angle % 60) / 10).round() % 6}', Offset.zero);
      case 'crane':
        final by = s.dpx(0, -0.8 + l.y * 1.6, 0), tx = s.dpx(l.x * 2.4, 0, 0), dz = s.dpx(0, 0, l.z * 1.4);
        _layer(c, 'bridge', by);
        final tp = s.px(0.3, 0, 3.55) + by + tx, hp = s.px(0.3, 0, 1.55) + by + tx + dz;
        _rope(c, tp, hp, 4);
        _layer(c, 'trolley', by + tx);
        _layer(c, 'hook', by + tx + dz);
      case 'oven':
        if (l.heat > 0.15) _layer(c, 'glow', Offset.zero, opacity: ((l.heat - 0.15) / 0.65).clamp(0.0, 1.0));
        _layer(c, 'fan${((l.angle % 90) / 15).round() % 6}', Offset.zero);
      case 'mixer':
        _layer(c, 'hook${((l.angle % 180) / 30).round() % 6}', Offset.zero);
      case 'tank2':
        final lo = s.points['water_lo'], hi = s.points['water_hi'], w = s.layers['water'];
        if (lo != null && hi != null && w != null && l.z > 0.01) {
          final y = s.px(0, 0, lo[2] + (hi[2] - lo[2]) * l.z.clamp(0.0, 1.0)).dy;
          c.save();
          c.clipRect(Rect.fromLTRB(w.$1.left - 4, y - 8, w.$1.right + 4, w.$1.bottom + 4));
          _layer(c, 'water', Offset.zero);
          c.restore();
        }
      case 'washer':
        if (l.lamps['Y1'] ?? false) _layer(c, 'wash', Offset.zero);
        if (l.lamps['Y2'] ?? false) _layer(c, 'rinse', Offset.zero);
        if (l.lamps['Y3'] ?? false) _layer(c, 'air', Offset.zero);
      case 'hpress':
        _layer(c, 'ram', s.dpx(0, 0, -l.z * 0.62));
      case 'line3':
        final p0 = s.points['proto_box'];
        if (p0 != null) {
          for (final pos in [for (final b in l.boxes) b.$1]..sort()) {
            _layer(c, 'box', s.dpx(0.3 + pos * 1.6 - p0[0], 0, 0));
          }
        }
      case 'sort3':
        // the far parts first; a pushed part slides across the belt towards its bin
        final at = s.points['proto_s'];
        for (final (pos, sz, y) in [...l.parts]..sort((a, b) => b.$3.compareTo(a.$3))) {
          final p0 = s.points['proto_${const ['s', 'm', 'l'][sz]}'];
          if (p0 == null || at == null) continue;
          _layer(c, 'part${const ['s', 'm', 'l'][sz]}', s.dpx(0.15 + pos * 3.3 - p0[0], y * 0.62, 0));
        }
        _layer(c, 'rod1', s.dpx(0, l.ext * 0.62, 0));
        _layer(c, 'rod2', s.dpx(0, l.ext2 * 0.62, 0));
      case 'pack2':
        final pc = s.points['proto_carton'], pi = s.points['proto_item'];
        if (pc != null) {
          for (final (pos, n) in l.cartons) {
            final at = s.dpx(1.6 + pos * 3.0 - pc[0], 0, 0);
            _layer(c, 'carton', at);
            // products inside: two rows of three
            if (pi != null) {
              for (var i = 0; i < n && i < 9; i++) {
                _layer(c, 'item', at + s.dpx(pc[0] - pi[0] - 0.09 + (i % 3) * 0.09, (i ~/ 3 % 2) * 0.1 - 0.05, pc[2] - pi[2] + 0.02 + (i ~/ 6) * 0.06));
              }
            }
          }
        }
        if (pi != null) {
          for (final (pos, fall) in l.items) {
            // along the upper belt, then down into the carton under its end
            final x = 0.1 + math.min(pos, 1.0) * 2.25 + fall * 0.12;
            _layer(c, 'item', s.dpx(x - pi[0], 0, -fall * fall * 0.4));
          }
        }
      case 'cutter':
        // the strip end beyond the knife, then the knife, then the cut pieces in the tray
        final kp = s.points['pt_knife'];
        if (kp != null && l.x > 0.005) {
          final kx = s.px(kp[0], kp[1], kp[2]).dx;
          c.save();
          c.clipRect(Rect.fromLTRB(kx, 0, s.w, s.h));
          _layer(c, 'strip', s.dpx((l.x - 1) * 1.2, 0, 0));
          c.restore();
        }
        for (var i = 0; i < l.part; i++) {
          _layer(c, 'piece', s.dpx(0, 0, i * 0.012));
        }
        _layer(c, 'knife', s.dpx(0, 0, -l.z * 0.05));
      case 'punch':
        for (var i = 0; i < l.part && i < 8; i++) {
          _layer(c, 'hole', s.dpx(i * 0.095, 0, 0));
        }
        _layer(c, 'ram', s.dpx(0, 0, -l.z * 0.09));
      case 'shutter':
        final lo = s.points['pt_open_lo'], hi = s.points['pt_open_hi'];
        if (lo != null && hi != null) {
          final quad = Path()
            ..addPolygon([s.px(lo[0], lo[1], lo[2]), s.px(hi[0], lo[1], lo[2]), s.px(hi[0], lo[1], hi[2]), s.px(lo[0], lo[1], hi[2])], true);
          c.save();
          c.clipPath(quad);
          _layer(c, 'curtain', s.dpx(0, 0, l.z * 1.95));
          c.restore();
        }
        if (l.ext > 0.5) _layer(c, 'car', Offset.zero);
      case 'traffic':
        // far cars first (road B runs away from the viewer)
        final cars = [for (final (pos, b) in l.boxes) (pos, b, b ? -3 + pos * 6 : -0.3)]..sort((p, q) => q.$3.compareTo(p.$3));
        for (final (pos, b, _) in cars) {
          _layer(c, b ? 'car_b' : 'car_a', b ? s.dpx(0, -3 + pos * 6, 0) : s.dpx(-3 + pos * 6, 0, 0));
        }
      case 'chem':
        final lo = s.points['liquid_lo'], hi = s.points['liquid_hi'], w = s.layers['liquid'];
        if (lo != null && hi != null && w != null && l.z > 0.01) {
          final y = s.px(0, 0, lo[2] + (hi[2] - lo[2]) * l.z.clamp(0.0, 1.0)).dy;
          c.save();
          c.clipRect(Rect.fromLTRB(w.$1.left - 4, y - 8, w.$1.right + 4, w.$1.bottom + 4));
          _layer(c, 'liquid', Offset.zero);
          c.restore();
        }
        _layer(c, 'agit${((l.angle % 90) / 15).round() % 6}', Offset.zero);
      case 'comp':
        _layer(c, 'fly${((l.angle % 60) / 10).round() % 6}', Offset.zero);
        final g = s.points['pt_gauge'];
        if (g != null) {
          final a = (225 - l.z.clamp(0.0, 1.05) / 1.05 * 270) * math.pi / 180;
          final o = s.px(g[0], g[1], g[2]);
          c.drawLine(o, o + s.dpx(math.cos(a) * 0.065, 0, math.sin(a) * 0.065), Paint()
            ..color = const Color(0xFFD32F2F)
            ..strokeWidth = 4
            ..strokeCap = StrokeCap.round);
          c.drawCircle(o, 5, Paint()..color = const Color(0xFF222222));
        }
      case 'parking':
        if (l.y >= 0) _layer(c, 'car', s.dpx(3 - l.y * 6, 1.1, 0));
        if (l.x >= 0) _layer(c, 'car', s.dpx(-3 + l.x * 6, 0, 0));
        _layer(c, 'arm${(l.ext * 2).round().clamp(0, 2)}', Offset.zero);
      case 'tunnel':
        if (l.heat > 0.15) _layer(c, 'glow', Offset.zero, opacity: ((l.heat - 0.15) / 0.65).clamp(0.0, 1.0));
        final p0 = s.points['proto_tray'];
        if (p0 != null) {
          for (final (pos, baked) in l.boxes) {
            _layer(c, baked ? 'baked' : 'tray', s.dpx(0.2 + pos * 3.8 - p0[0], 0, 0));
          }
        }
        _layer(c, 'hood', Offset.zero);
        _layer(c, 'tfan${((l.angle % 90) / 15).round() % 6}', Offset.zero);
      case 'bottle3':
        final lo = s.points['proto_liquid_lo'], hi = s.points['proto_liquid_hi'];
        for (final (pos, bits, fill) in l.parts) {
          final by = s.dpx(pos * 0.55, 0, 0);
          _layer(c, 'bottle', by);
          final liq = s.layers['liquid'];
          if (liq != null && fill > 0.01 && lo != null && hi != null) {
            final y = s.px(lo[0], lo[1], lo[2] + (hi[2] - lo[2]) * fill.clamp(0.0, 1.0)).dy + by.dy;
            final r = liq.$1.shift(by);
            c.save();
            c.clipRect(Rect.fromLTRB(r.left - 4, y - 6, r.right + 4, r.bottom + 4));
            _layer(c, 'liquid', by);
            c.restore();
          }
          if (bits & 4 != 0) _layer(c, 'label', by);
          if (bits & 2 != 0) _layer(c, 'cap', by);
        }
        _layer(c, 'head', s.dpx(0, 0, -l.ext * 0.04));
      case 'incline':
        _layer(c, 'cam${((l.angle % 180) / 30).round() % 6}', Offset.zero);
        for (final (pos, _) in l.boxes) {
          _layer(c, 'sack', s.dpx(3.2 * (pos - 0.05), 0, 1.5 * (pos - 0.05)));
        }
      case 'drill':
        if (l.part == 1) _layer(c, 'part', Offset.zero);
        if (l.part == 2) _layer(c, 'part_done', Offset.zero);
        _layer(c, 'jaw', s.dpx(-l.ext * 0.07, 0, 0));
        _layer(c, 'head', s.dpx(0, 0, -l.z * 0.25));
      case 'paint':
        final p0 = s.points['proto_part'];
        if (p0 != null) {
          for (final (x, _, done) in l.parts) {
            final by = s.dpx(x - p0[0], 0, 0);
            _layer(c, 'part', by);
            if (done > 0.02) _layer(c, 'painted', by, opacity: done);
          }
        }
        if (l.stream) _layer(c, 'spray', Offset.zero);
        _layer(c, 'fan${((l.angle % 90) / 15).round() % 6}', Offset.zero);
      case 'carwash':
        final g = s.dpx(l.x * 3.4, 0, 0);
        _layer(c, 'gantry', g);
        _layer(c, 'brush${((l.angle % 45) / 7.5).round() % 6}', g);
        if (l.lamps['Y1'] ?? false) _layer(c, 'water', g);
        if (l.lamps['Y2'] ?? false) _layer(c, 'air', g);
      case 'silo':
        _level(c, 'grain', 'grain', l.z);
        _layer(c, 'chain${((l.y % 0.2) / 0.05).floor() % 4}', Offset.zero);
        if (l.stream) _layer(c, 'grain_belt', Offset.zero);
      case 'seal':
        final p0 = s.points['proto_bag'];
        if (p0 != null) {
          for (final (x, _, done) in l.parts) {
            _layer(c, done >= 1 ? 'sealed' : 'bag', s.dpx(x - p0[0], 0, 0));
          }
        }
        final j = s.dpx(0, 0, -l.z * 0.3);
        _layer(c, 'jaw', j);
        if (l.heat > 0.05) _layer(c, 'glow', j, opacity: l.heat);
      case 'press':
        if (l.part == 1) _layer(c, 'part_raw', Offset.zero);
        if (l.part == 2) _layer(c, 'part_pressed', Offset.zero);
        _layer(c, 'ram', s.dpx(0, 0, -l.ext * (l.part == 1 ? 0.3 : 0.33)));
      case 'fill':
        final p0 = s.points['proto_bottle'];
        final lo = s.points['liquid_lo'], hi = s.points['liquid_hi'];
        if (p0 != null) {
          for (final (pos, level) in l.bottles) {
            final by = s.dpx(pos * 3.2 - p0[0], 0, 0);
            _layer(c, 'bottle', by);
            final full = s.layers['bottle_full'];
            if (full != null && level > 0.01 && lo != null && hi != null) {
              // the liquid rises from the bottom of its own height
              final zTop = lo[2] + (hi[2] - lo[2]) * level.clamp(0.0, 1.0);
              final y = s.px(lo[0], lo[1], zTop).dy + by.dy;
              final r = full.$1.shift(by);
              c.save();
              c.clipRect(Rect.fromLTRB(r.left - 4, y - 6, r.right + 4, r.bottom + 4));
              _layer(c, 'bottle_full', by);
              c.restore();
            }
          }
        }
        if (l.stream) _layer(c, 'stream', Offset.zero);
    }
    // indicator lamps of the sensors and valves
    for (final e in l.lamps.entries) {
      if (!e.value) continue;
      final at = s.lamps[e.key];
      if (at == null) continue;
      var p = at;
      if (s.kind == 'lift' && e.key == 'CAR') p = at + s.dpx(0, 0, l.z * 5.2);
      if (s.kind == 'crane') {
        final by = s.dpx(0, -0.8 + l.y * 1.6, 0), tx = s.dpx(l.x * 2.4, 0, 0);
        p = at + switch (e.key) { 'B1' => by + tx, 'B2' => by + tx + s.dpx(0, 0, l.z * 1.4), 'B3' || 'B4' => by, _ => Offset.zero };
      }
      if (s.kind == 'hpress' && e.key == 'B1') p = at;
      if (s.kind == 'carwash' && e.key.startsWith('Y')) p = at + s.dpx(l.x * 3.4, 0, 0);
      if (s.kind == 'drill' && e.key == 'M1') p = at + s.dpx(0, 0, -l.z * 0.25);
      final col = switch (e.key) {
        'R1' || 'R2' || 'P1' => const Color(0xFFFF4040),
        'G1' || 'G2' => const Color(0xFF3DFF8A),
        _ when e.key.startsWith('Y') || e.key == 'RUN' || e.key == 'M1' || e.key == 'E1' => const Color(0xFFFFB13D),
        _ => const Color(0xFF3DFF8A),
      };
      c.drawCircle(p, 22, Paint()
        ..color = col.withValues(alpha: 0.45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14));
      c.drawCircle(p, 7, Paint()..color = col);
    }
    // the local control station: a ring shows each button can be pressed, lit while held
    final lb = kLocalButtons[s.kind] ?? const [];
    for (var i = 0; i < local.length && i < lb.length; i++) {
      final b = lb[i], p = s.px(b.x, b.y, b.z);
      final col = b.green ? const Color(0xFF3DFF8A) : const Color(0xFFFF5A64);
      if (local[i]) {
        c.drawCircle(p, 52, Paint()
          ..color = col.withValues(alpha: 0.6)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22));
      }
      c.drawCircle(p, 34, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = local[i] ? 10 : 6
        ..color = (local[i] ? col : Colors.white).withValues(alpha: local[i] ? 1 : 0.75));
    }
    c.restore();
  }

  @override
  bool shouldRepaint(covariant MachineSpritePainter old) => old.frame != frame || old.s != s || old.look != look || old.local.toString() != local.toString();
}

/// the flat view of a machine: its Blender sprites when they have loaded, otherwise
/// the drawn isometric scene
CustomPainter machineFlatPainter(Plant p, PlantIo? io, int frame) {
  final s = MachineSprites.of(p.key);
  if (s == null) {
    MachineSprites.load(p.key);
    return PlantPainter(p, io, frame);
  }
  return MachineSpritePainter(s, MachineLook.ofPlant(p, io), frame, background: true);
}
