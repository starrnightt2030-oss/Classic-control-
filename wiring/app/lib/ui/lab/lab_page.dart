import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../services/progress.dart';
import '../../services/sound.dart';
import '../../sim/diagnose.dart';
import '../../sim/model.dart';
import '../../sim/sizing.dart';
import '../../sim/solver.dart';
import '../../theme.dart';
import 'fx.dart';
import 'meter.dart';
import 'painters.dart';

enum Tool { hand, meter }

/// Text shown for a protection event.
String eventText(SimEvent e) => switch (e) {
      SimEvent.shortCircuit => 'قصر (شورت): القاطع فصل فورًا',
      SimEvent.overload => 'حمل زائد: القاطع سخن وفصل',
      SimEvent.leakage => 'تسريب أرضي: مفتاح التسريب فصل',
      SimEvent.fuse => 'قصر قبل القواطع: الفيوز الرئيسي اتحرق',
      SimEvent.noBallast => 'الأنبوبة متوصلة من غير بلاست',
      SimEvent.none => '',
    };

/// Component groups of the drawer.
const partGroups = {
  'التغذية والحماية': [Kind.supply, Kind.meter, Kind.mcb, Kind.mcb2, Kind.rcd, Kind.nbar, Kind.ebar],
  'علب التجميع': [Kind.jbox, Kind.jbox6, Kind.jbox8, Kind.jbox10],
  'المفاتيح والتحكم': [Kind.sw1, Kind.sw2, Kind.swi, Kind.swd, Kind.pb, Kind.dimmer, Kind.dpsw, Kind.fanreg, Kind.stair, Kind.pir, Kind.photocell],
  'الإنارة': [Kind.lamp, Kind.tube, Kind.ballast, Kind.starter, Kind.driver, Kind.ledpanel],
  'البرايز والأجهزة': [Kind.socket, Kind.heater, Kind.fan, Kind.exhaust, Kind.bell, Kind.lock],
};

const _prefix = {
  Kind.supply: 'G', Kind.mcb: 'Q', Kind.mcb2: 'Q', Kind.rcd: 'F', Kind.meter: 'M', Kind.nbar: 'NB', Kind.ebar: 'EB',
  Kind.jbox: 'J', Kind.jbox6: 'J', Kind.jbox8: 'J', Kind.jbox10: 'J',
  Kind.sw1: 'S', Kind.sw2: 'S', Kind.swi: 'S', Kind.swd: 'S', Kind.pb: 'P', Kind.dimmer: 'D', Kind.dpsw: 'S', Kind.fanreg: 'R',
  Kind.lamp: 'E', Kind.socket: 'X', Kind.bell: 'H', Kind.lock: 'Y', Kind.tube: 'T', Kind.ballast: 'BL', Kind.starter: 'ST',
  Kind.stair: 'K', Kind.driver: 'DR', Kind.ledpanel: 'LP', Kind.heater: 'WH', Kind.fan: 'FN', Kind.exhaust: 'EX', Kind.pir: 'B', Kind.photocell: 'B',
};

/// The open lab: one full-screen drawing area where the student places the parts,
/// wires them, shapes the wires, tests the circuit and saves it as a project.
class LabPage extends StatefulWidget {
  const LabPage({super.key});
  @override
  State<LabPage> createState() => _LabPageState();
}

class _LabPageState extends State<LabPage> with SingleTickerProviderStateMixin {
  Sim sim = Sim();
  SimResult res = SimResult();
  Skin skin = Skin.schematic;
  final fx = Fx();
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double t = 0;
  final _tc = TransformationController();
  Size _viewSize = const Size(800, 500);
  Size? _fitFor;
  double _minScale = .2;

  Tool tool = Tool.hand;
  MeterMode meterMode = MeterMode.volt;
  final List<String> probes = [];
  WireColor color = WireColor.brown;
  double section = 1.5;
  String? selTerm;
  int? selWire;
  String? selPart;
  final List<String> _undo = [];
  final List<String> _redo = [];
  String project = '';
  bool dirty = false;
  List<Issue> issues = const [];
  List<CircuitSize> sizes = const [];
  _Drag? _drag;
  Offset? _dragTo;
  Timer? _saveTimer;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
    final j = Progress.i.autosaved();
    if (j != null) {
      try {
        sim = Sim.fromJson(jsonDecode(j));
        project = Progress.i.autosavedName();
      } catch (_) {
        sim = Sim();
      }
    }
    _run(quiet: true);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _saveTimer?.cancel();
    Sound.loop(null);
    super.dispose();
  }

  void _onTick(Duration d) {
    final dt = math.min(.05, (d - _last).inMicroseconds / 1e6);
    _last = d;
    t += dt;
    fx.step(dt);
    if (sim.stairLeft.isNotEmpty) {
      final before = sim.stairLeft.values.map((v) => v.ceil()).join();
      sim.tick(dt);
      final after = sim.stairLeft.values.map((v) => v.ceil()).join();
      if (before != after || sim.stairLeft.isEmpty) _run(quiet: true);
    }
    setState(() {});
  }

  // ------------------------------------------------------------- simulation
  void _run({bool quiet = false}) {
    res = simulate(sim);
    issues = diagnose(sim);
    sizes = sizeCircuits(sim);
    if (res.event != SimEvent.none && !quiet) {
      final p = res.eventAt == null ? null : sim.part(res.eventAt!);
      final at = p == null ? boardSize.center(Offset.zero) : p.center;
      switch (res.event) {
        case SimEvent.shortCircuit:
        case SimEvent.fuse:
          fx.sparks(at, n: 55);
          fx.smoke(at, seconds: 2.5);
          Sound.play(Sfx.zap);
          Future.delayed(const Duration(milliseconds: 180), () => Sound.play(Sfx.trip));
        case SimEvent.overload:
          fx.smoke(at, seconds: 3.5);
          Sound.play(Sfx.sizzle);
          Future.delayed(const Duration(milliseconds: 700), () => Sound.play(Sfx.trip));
        case SimEvent.leakage:
          fx.sparks(at, n: 12);
          Sound.play(Sfx.trip);
        case SimEvent.noBallast:
          fx.sparks(at, n: 30);
          fx.smoke(at, seconds: 2);
          Sound.play(Sfx.zap);
        case SimEvent.none:
          break;
      }
      _snack(eventText(res.event), reset: res.event != SimEvent.noBallast);
    } else if (res.newlyTripped.isNotEmpty && !quiet) {
      Sound.play(Sfx.trip);
    }
    if (!quiet) {
      for (final n in res.notes) {
        _snack(n);
      }
    }
    if (res.bells.isNotEmpty) {
      Sound.loop(Sfx.bell, volume: .6);
    } else if (res.tubes.isNotEmpty || res.run.isNotEmpty) {
      Sound.loop(Sfx.hum, volume: .12);
    } else {
      Sound.loop(null);
    }
    if (mounted) setState(() {});
  }

  /// remember the design (undo + autosave)
  void _snapshot() {
    _undo.add(jsonEncode(sim.toJson()));
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
    dirty = true;
  }

  void _changed() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), () => Progress.i.autosave(jsonEncode(sim.toJson()), project));
    _run(quiet: true);
  }

  void _restore(String j) {
    final power = sim.power;
    sim = Sim.fromJson(jsonDecode(j))..power = power;
    selWire = null;
    selPart = null;
    selTerm = null;
    _changed();
  }

  void _undoAct() {
    if (_undo.isEmpty) return;
    _redo.add(jsonEncode(sim.toJson()));
    _restore(_undo.removeLast());
    Sound.play(Sfx.tap, volume: .5);
  }

  void _redoAct() {
    if (_redo.isEmpty) return;
    _undo.add(jsonEncode(sim.toJson()));
    _restore(_redo.removeLast());
    Sound.play(Sfx.tap, volume: .5);
  }

  void _snack(String msg, {bool reset = false}) {
    if (!mounted || msg.isEmpty) return;
    final m = ScaffoldMessenger.of(context);
    m.hideCurrentSnackBar();
    m.showSnackBar(SnackBar(
      content: Text(msg),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
      action: reset ? SnackBarAction(label: 'ارفع القواطع', textColor: C.goldHi, onPressed: _resetProtection) : null,
    ));
  }

  void _resetProtection() {
    sim.resetProtection();
    Sound.play(Sfx.click);
    _run();
  }

  void _power(bool v) {
    if (v && !sim.parts.any((p) => p.kind == Kind.supply)) {
      _snack('ضيف «مصدر التغذية» من المكونات الأول');
      return;
    }
    sim.power = v;
    Sound.play(Sfx.click);
    if (!v) sim.stairLeft.clear();
    _run();
  }

  // ------------------------------------------------------------------ input
  void _tapDown(Offset p) {
    if (tool != Tool.hand || hitTerm(sim, p) != null) return;
    final part = hitPart(sim, p);
    if (part != null && part.kind == Kind.pb) {
      part.on = true;
      Sound.play(Sfx.click, volume: .6);
      _run();
    }
  }

  void _releaseButtons() {
    var any = false;
    for (final q in sim.parts.where((q) => q.kind == Kind.pb && q.on)) {
      q.on = false;
      any = true;
    }
    if (any) _run(quiet: true);
  }

  void _tapUp(Offset p) {
    _releaseButtons();
    final term = hitTerm(sim, p);
    if (tool == Tool.meter) {
      if (term != null) _probe(term);
      return;
    }
    if (term != null) {
      _wireTap(term);
      return;
    }
    final part = hitPart(sim, p);
    final w = hitWire(sim, p, tol: 3);
    if (part != null && (w == null || _isControl(part))) {
      _partTap(part, p);
      return;
    }
    if (w != null) {
      setState(() {
        selWire = selWire == w ? null : w;
        selPart = null;
      });
      Sound.play(Sfx.tap, volume: .5);
      return;
    }
    // empty canvas: clear the part/wire selection; a marked terminal stays marked
    setState(() {
      selWire = null;
      selPart = null;
    });
  }

  bool _isControl(Part p) => const {
        Kind.sw1, Kind.sw2, Kind.swi, Kind.swd, Kind.pb, Kind.dimmer, Kind.mcb, Kind.mcb2, Kind.rcd, Kind.socket, Kind.supply,
        Kind.dpsw, Kind.fanreg, Kind.pir, Kind.photocell,
      }.contains(p.kind);

  void _partTap(Part part, Offset at) {
    switch (part.kind) {
      case Kind.sw1:
      case Kind.sw2:
      case Kind.swi:
      case Kind.dpsw:
        part.on = !part.on;
        Sound.play(Sfx.click);
      case Kind.pir:
      case Kind.photocell:
        part.on = !part.on;
        Sound.play(Sfx.tap);
      case Kind.swd:
        if (part.toLocal(at).dx < part.type.size.width / 2) {
          part.on = !part.on;
        } else {
          part.on2 = !part.on2;
        }
        Sound.play(Sfx.click);
      case Kind.dimmer:
        part.level = part.level >= .99 ? 0 : math.min(1, part.level + .25);
        Sound.play(Sfx.tap);
      case Kind.fanreg:
        part.level = part.level >= .99 ? 0 : math.min(1, part.level + .2);
        Sound.play(Sfx.tap);
      case Kind.mcb:
      case Kind.mcb2:
      case Kind.rcd:
        if (sim.tripped.contains(part.id)) {
          sim.tripped.remove(part.id);
        } else {
          sim.tripped.add(part.id);
        }
        Sound.play(Sfx.trip, volume: .7);
      case Kind.socket:
        part.plug = !part.plug;
        Sound.play(Sfx.tap);
      case Kind.supply:
        if (sim.fuseBlown) {
          sim.fuseBlown = false;
          _snack('اتغيّر الفيوز الرئيسي');
        } else {
          _power(!sim.power);
        }
      default:
        Sound.play(Sfx.tap, volume: .5);
    }
    selPart = part.id;
    selWire = null;
    _run();
  }

  /// A terminal stays marked until it is tapped again (cancel) or another
  /// terminal is tapped (a wire is drawn between the two).
  void _wireTap(String term) {
    if (selTerm == null) {
      setState(() {
        selTerm = term;
        selWire = null;
      });
      Sound.play(Sfx.tap, volume: .6);
      return;
    }
    if (selTerm == term) {
      setState(() => selTerm = null);
      Sound.play(Sfx.tap, volume: .4);
      return;
    }
    final a = selTerm!;
    selTerm = null;
    if (sim.wires.any((w) => w.joins(a, term))) {
      _snack('السلك ده موجود بالفعل');
      setState(() {});
      return;
    }
    final pa = sim.part(a.split('.').first);
    if (pa != null && a.split('.').first == term.split('.').first && !jboxKinds.contains(pa.kind) && pa.kind != Kind.nbar && pa.kind != Kind.ebar) {
      _snack('الطرفين في نفس الجهاز: انتبه، ده ممكن يعمل قصر');
    }
    _addWire(a, term);
    Sound.play(Sfx.wire);
  }

  void _addWire(String a, String b) {
    _snapshot();
    sim.wires.add(Wire(a, b, color, sec: section));
    tidyWires(sim, only: {sim.wires.length - 1});
    _changed();
  }

  void _deleteWire(int i) {
    _snapshot();
    sim.wires.removeAt(i);
    selWire = null;
    Sound.play(Sfx.tap);
    _changed();
  }

  // ---------------------------------------------------------------- meter
  void _probe(String term) {
    Sound.play(Sfx.tap, volume: .5);
    setState(() {
      if (meterMode == MeterMode.neon) {
        probes
          ..clear()
          ..add(term);
      } else {
        if (probes.length >= 2) probes.clear();
        probes.add(term);
      }
    });
    if (readMeter(sim, res, meterMode, probes).beep) Sound.play(Sfx.beep, volume: .6);
  }

  // ------------------------------------------------------------- parts
  void _addPart(Kind k) {
    _snapshot();
    final pre = _prefix[k]!;
    var n = 1;
    while (sim.part('$pre$n') != null) {
      n++;
    }
    final id = '$pre$n';
    final m = _tc.value.clone()..invert();
    final center = MatrixUtils.transformPoint(m, Offset(_viewSize.width / 2, _viewSize.height / 2));
    final sz = partTypes[k]!.size;
    // don't drop a new part right on top of the last one
    var pos = center - Offset(sz.width / 2, sz.height / 2);
    for (var i = 0; i < 12 && sim.parts.any((p) => (p.rect.overlaps(pos & sz))); i++) {
      pos += const Offset(18, 18);
    }
    _ensureRoom(pos & sz);
    sim.parts.add(Part(id, k, _snap(pos, 5), watts: defaultWatts(k), rating: k == Kind.mcb2 ? 20 : (k == Kind.mcb ? 10 : 10)));
    selPart = id;
    selWire = null;
    Sound.play(Sfx.tap);
    _changed();
  }

  void _deletePart(String id) {
    _snapshot();
    sim.parts.removeWhere((p) => p.id == id);
    sim.wires.removeWhere((w) => w.a.startsWith('$id.') || w.b.startsWith('$id.'));
    sim.tripped.remove(id);
    selPart = null;
    if (selTerm?.startsWith('$id.') ?? false) selTerm = null;
    probes.removeWhere((p) => p.startsWith('$id.'));
    _changed();
  }

  void _duplicate(Part p) {
    _snapshot();
    final pre = _prefix[p.kind]!;
    var n = 1;
    while (sim.part('$pre$n') != null) {
      n++;
    }
    final q = p.copy();
    final c = Part('$pre$n', p.kind, p.pos + Offset(p.box.width + 15, 0),
        on: q.on, on2: q.on2, level: q.level, watts: q.watts, led: q.led, plug: q.plug, rating: q.rating, rot: q.rot, len: q.len);
    _ensureRoom(c.rect);
    sim.parts.add(c);
    selPart = c.id;
    _changed();
  }

  void _rotate(Part p, int dir) {
    _snapshot();
    final c0 = p.center;
    p.rot = (p.rot + dir) & 3;
    p.pos = c0 - Offset(p.box.width / 2, p.box.height / 2);
    _ensureRoom(p.rect);
    tidyWires(sim, only: _wiresOf(p.id));
    Sound.play(Sfx.tap);
    _changed();
  }

  Set<int> _wiresOf(String id) => {
        for (var i = 0; i < sim.wires.length; i++)
          if (sim.wires[i].a.startsWith('$id.') || sim.wires[i].b.startsWith('$id.')) i
      };

  /// grow the drawing area when a part is placed near its edge
  void _ensureRoom(Rect r) {
    final w = math.max(boardSize.width, r.right + 40), h = math.max(boardSize.height, r.bottom + 40);
    if (w != boardSize.width || h != boardSize.height) boardSize = Size(w, h);
  }

  Offset _snap(Offset o, [double g = 2.5]) => Offset((o.dx / g).round() * g, (o.dy / g).round() * g);

  // ---------------------------------------------------------------- wires
  /// long press on the selected wire: add a bend there, or remove the bend under the finger
  void _bendAt(int i, Offset p) {
    final w = sim.wires[i];
    _snapshot();
    for (var k = 0; k < w.pts.length; k++) {
      if ((w.pts[k] - p).distance < 5) {
        w.pts.removeAt(k);
        if (w.pts.isEmpty) w.pts = _straight(i);
        Sound.play(Sfx.tap);
        _changed();
        return;
      }
    }
    final full = wirePoints(sim, i)!;
    var best = 0;
    var bd = double.infinity;
    for (var k = 0; k + 1 < full.length; k++) {
      final d = _segDist(p, full[k], full[k + 1]);
      if (d < bd) {
        bd = d;
        best = k;
      }
    }
    full.insert(best + 1, _snap(p));
    w.pts = full.sublist(1, full.length - 1);
    Sound.play(Sfx.wire, volume: .5);
    _changed();
  }

  /// a straight wire from screw to screw (one point in the middle keeps it straight)
  List<Offset> _straight(int i) {
    final w = sim.wires[i];
    final a = termPos(sim, w.a)!, b = termPos(sim, w.b)!;
    return [Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2)];
  }

  double _segDist(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final l2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (l2 == 0) return (p - a).distance;
    final tt = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / l2).clamp(0.0, 1.0);
    return (p - (a + ab * tt)).distance;
  }

  void _tidyAll() {
    _snapshot();
    final n = tidyWires(sim);
    Sound.play(Sfx.wire, volume: .6);
    _snack('اتنظّم $n سلك بزوايا قايمة');
    _changed();
  }

  void _tidyOne(int i) {
    _snapshot();
    sim.wires[i].pts = [];
    tidyWires(sim, only: {i});
    Sound.play(Sfx.wire, volume: .6);
    _changed();
  }

  // ---------------------------------------------------------------- board drags
  void _down(Offset p) {
    if (tool == Tool.meter) return;
    _Drag? d;
    final sw = selWire;
    if (sw != null && sw < sim.wires.length) {
      final w = sim.wires[sw];
      for (var k = 0; k < w.pts.length; k++) {
        if ((w.pts[k] - p).distance < 5) d = _Drag(_DK.bend, p, wire: sw, idx: k);
      }
      if (d == null) {
        final leg = hitLeg(sim, sw, p, tol: 4);
        if (leg != null) d = _Drag(_DK.leg, p, wire: sw, idx: leg);
      }
    }
    if (d == null) {
      final tm = hitTerm(sim, p);
      if (tm != null) d = _Drag(_DK.term, p, term: tm);
    }
    if (d != null) setState(() => _drag = d);
  }

  void _move(Offset p) {
    final d = _drag;
    if (d == null || d.kind == _DK.part) return;
    if (!d.moved && (p - d.start).distance < 3) return;
    if (!d.moved && (d.kind == _DK.bend || d.kind == _DK.leg)) _snapshot();
    d.moved = true;
    switch (d.kind) {
      case _DK.bend:
        sim.wires[d.wire!].pts[d.idx!] = _snap(p);
      case _DK.leg:
        _dragLeg(d, p);
      case _DK.term:
        _dragTo = p;
      case _DK.part:
        break;
    }
    setState(() {});
  }

  /// slide one leg of a wire sideways, keeping its corners square
  void _dragLeg(_Drag d, Offset p) {
    final w = sim.wires[d.wire!];
    if (!d.prepared) {
      final full = wirePoints(sim, d.wire!)!;
      var k = d.idx!;
      if (k == full.length - 2) full.insert(full.length - 1, full.last);
      if (k == 0) {
        full.insert(1, full.first);
        k = 1;
      }
      d.idx = k;
      d.base = List.of(full);
      d.prepared = true;
    }
    final base = d.base!;
    final k = d.idx!;
    final a = base[k], b = base[k + 1];
    final delta = p - d.start;
    final horiz = (a.dy - b.dy).abs() < (a.dx - b.dx).abs();
    final mv = horiz ? Offset(0, delta.dy) : Offset(delta.dx, 0);
    final out = List.of(base);
    out[k] = _snap(a + mv);
    out[k + 1] = _snap(b + mv);
    w.pts = out.sublist(1, out.length - 1);
  }

  void _up(Offset p) {
    final d = _drag;
    if (d == null || d.kind == _DK.part) return;
    _drag = null;
    _dragTo = null;
    if (d.moved) {
      switch (d.kind) {
        case _DK.bend:
        case _DK.leg:
          final w = sim.wires[d.wire!];
          w.pts = _clean([termPos(sim, w.a)!, ...w.pts, termPos(sim, w.b)!]);
          _changed();
        case _DK.term:
          final tm = hitTerm(sim, p);
          if (tm != null && tm != d.term) {
            selTerm = d.term;
            _wireTap(tm);
          }
        case _DK.part:
          break;
      }
    }
    setState(() {});
  }

  void _cancel() => setState(() {
        if (_drag?.kind != _DK.part) _drag = null;
        _dragTo = null;
      });

  // long press: move a part (only this way, so a tap never shifts a part by mistake)
  void _longStart(Offset p) {
    if (tool == Tool.meter) return;
    final sw = selWire;
    final part = hitPart(sim, p);
    if (sw != null && sw < sim.wires.length && hitLeg(sim, sw, p, tol: 4) != null && hitTerm(sim, p) == null) {
      _drag = null;
      _dragTo = null;
      _bendAt(sw, p);
      return;
    }
    if (part == null) {
      // long press on a wire selects it for shaping
      final w = hitWire(sim, p, tol: 3);
      if (w != null) {
        setState(() {
          selWire = w;
          selPart = null;
          _drag = null;
        });
        HapticFeedback.selectionClick();
      }
      return;
    }
    _snapshot();
    HapticFeedback.mediumImpact();
    Sound.play(Sfx.tap);
    setState(() {
      _drag = _Drag(_DK.part, p, part: part.id, orig: part.pos);
      _dragTo = null;
      selPart = part.id;
      selWire = null;
    });
  }

  void _longMove(Offset p) {
    final d = _drag;
    if (d == null || d.kind != _DK.part) return;
    final part = sim.part(d.part!);
    if (part == null) return;
    d.moved = true;
    final n = _snap(d.orig! + p - d.start, 5);
    part.pos = Offset(math.max(0, n.dx), math.max(0, n.dy));
    _ensureRoom(part.rect);
    for (final i in _wiresOf(part.id)) {
      sim.wires[i].pts = [];
    }
    setState(() {});
  }

  void _longEnd() {
    final d = _drag;
    if (d == null || d.kind != _DK.part) return;
    _drag = null;
    if (d.moved) {
      tidyWires(sim, only: _wiresOf(d.part!));
      _changed();
    } else {
      _undo.removeLast();
      final p = sim.part(d.part!);
      if (p != null) _props(p);
    }
    setState(() {});
  }

  /// drop repeated and in-line points
  List<Offset> _clean(List<Offset> f) {
    final o = <Offset>[f.first];
    for (var i = 1; i < f.length; i++) {
      if ((f[i] - o.last).distance > .5) o.add(f[i]);
    }
    if (o.length < 2) return const [];
    var changed = true;
    while (changed) {
      changed = false;
      for (var i = 1; i + 1 < o.length; i++) {
        final a = o[i - 1], b = o[i], c = o[i + 1];
        final cross = (b - a).dx * (c - b).dy - (b - a).dy * (c - b).dx;
        if (cross.abs() < .5) {
          o.removeAt(i);
          changed = true;
          break;
        }
      }
    }
    return o.length <= 2 ? [Offset((o.first.dx + o.last.dx) / 2, (o.first.dy + o.last.dy) / 2)] : o.sublist(1, o.length - 1);
  }

  // ---------------------------------------------------------------- view
  void _fit(Size view) {
    _viewSize = view;
    // ~0.65 px per mm on a phone, a bit more on tablets: the drawing area is the screen
    final k = (math.min(view.width, view.height) / 600).clamp(.35, 1.2);
    var w = view.width / k, h = view.height / k;
    if (sim.parts.isNotEmpty) {
      final bb = sim.parts.map((p) => p.rect).reduce((a, b) => a.expandToInclude(b));
      w = math.max(w, bb.right + 40);
      h = math.max(h, bb.bottom + 40);
    }
    boardSize = Size(w, h);
    final s = math.min(view.width / w, view.height / h);
    _minScale = s * .999;
    _tc.value = Matrix4.identity()
      ..translateByDouble((view.width - w * s) / 2, (view.height - h * s) / 2, 0, 1)
      ..scaleByDouble(s, s, 1, 1);
  }

  void _zoom(double k) {
    final cx = _viewSize.width / 2, cy = _viewSize.height / 2;
    final cur = _tc.value.getMaxScaleOnAxis();
    k = (cur * k).clamp(_minScale, 8) / cur;
    final m = Matrix4.identity()
      ..translateByDouble(cx, cy, 0, 1)
      ..scaleByDouble(k, k, 1, 1)
      ..translateByDouble(-cx, -cy, 0, 1);
    setState(() => _tc.value = m * _tc.value);
  }

  // ---------------------------------------------------------------- projects
  String _json() => jsonEncode(sim.toJson());

  Future<String?> _ask(String title, String initial, {String ok = 'حفظ'}) {
    final ctl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: ctl, autofocus: true, textInputAction: TextInputAction.done, onSubmitted: (v) => Navigator.pop(ctx, v.trim())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: Text(ok)),
        ],
      ),
    );
  }

  Future<void> _save({bool asNew = false}) async {
    var name = project;
    if (name.isEmpty || asNew) {
      final n = await _ask(asNew ? 'حفظ باسم جديد' : 'حفظ المشروع', name.isEmpty ? 'مشروع ${Progress.i.boards().length + 1}' : '$name (2)');
      if (n == null || n.isEmpty) return;
      if (Progress.i.boards().contains(n) && n != project && mounted) {
        final over = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('الاسم موجود'),
            content: Text('فيه مشروع اسمه «$n». تستبدله؟'),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('لا')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('استبدال'))],
          ),
        );
        if (over != true) return;
      }
      name = n;
    }
    await Progress.i.saveBoard(name, _json());
    project = name;
    dirty = false;
    await Progress.i.autosave(_json(), project);
    Sound.play(Sfx.success, volume: .5);
    _snack('اتحفظ: $name');
    setState(() {});
  }

  Future<bool> _confirmDiscard() async {
    if (!dirty || sim.parts.isEmpty) return true;
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('التعديلات مش محفوظة'),
        content: const Text('تحب تحفظ التصميم الحالي الأول؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'no'), child: const Text('من غير حفظ')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('حفظ')),
        ],
      ),
    );
    if (r == 'save') await _save();
    return r != null;
  }

  Future<void> _newDesign() async {
    if (!await _confirmDiscard()) return;
    setState(() {
      sim = Sim();
      project = '';
      dirty = false;
      _undo.clear();
      _redo.clear();
      selPart = null;
      selWire = null;
      selTerm = null;
      probes.clear();
      _fitFor = null;
    });
    _changed();
  }

  void _load(String name, String j) {
    try {
      final s = Sim.fromJson(jsonDecode(j));
      setState(() {
        sim = s;
        project = name;
        dirty = false;
        _undo.clear();
        _redo.clear();
        selPart = null;
      selWire = null;
        selTerm = null;
        probes.clear();
        _fitFor = null;
      });
      _changed();
    } catch (_) {
      _snack('الملف ده مش تصميم صالح');
    }
  }

  Future<void> _projects() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: C.navy1,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final names = Progress.i.boards();
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * .8),
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), shrinkWrap: true, children: [
              Text(project.isEmpty ? 'تصميم جديد (غير محفوظ)' : 'المشروع الحالي: $project', style: const TextStyle(fontWeight: FontWeight.w700, color: C.goldHi)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(onPressed: () { Navigator.pop(ctx); _save(); }, icon: const Icon(Icons.save_outlined), label: const Text('حفظ')),
                OutlinedButton.icon(onPressed: () { Navigator.pop(ctx); _save(asNew: true); }, icon: const Icon(Icons.save_as_outlined), label: const Text('حفظ باسم')),
                OutlinedButton.icon(onPressed: () { Navigator.pop(ctx); _newDesign(); }, icon: const Icon(Icons.note_add_outlined), label: const Text('تصميم جديد')),
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _json()));
                    if (ctx.mounted) Navigator.pop(ctx);
                    _snack('اتنسخ التصميم كنص: ابعته لأي حد وهو يستورده');
                  },
                  icon: const Icon(Icons.ios_share),
                  label: const Text('تصدير'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final d = await Clipboard.getData(Clipboard.kTextPlain);
                    if (ctx.mounted) Navigator.pop(ctx);
                    final txt = d?.text?.trim() ?? '';
                    if (txt.isEmpty) {
                      _snack('انسخ نص التصميم الأول وبعدين اضغط استيراد');
                      return;
                    }
                    if (!await _confirmDiscard()) return;
                    _load('', txt);
                  },
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('استيراد'),
                ),
              ]),
              const Divider(height: 24),
              Text('المشاريع المحفوظة (${names.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
              if (names.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('لسه مفيش مشاريع محفوظة', style: TextStyle(color: C.dim))),
              for (final n in names)
                Card(
                  color: n == project ? C.cardHi : C.card,
                  child: ListTile(
                    leading: const Icon(Icons.electrical_services, color: C.gold),
                    title: Text(n),
                    subtitle: Text(_summary(Progress.i.board(n)), style: const TextStyle(fontSize: 11, color: C.dim)),
                    onTap: () async {
                      Navigator.pop(ctx);
                      if (!await _confirmDiscard()) return;
                      _load(n, Progress.i.board(n)!);
                    },
                    trailing: PopupMenuButton<String>(
                      onSelected: (a) async {
                        if (a == 'rename') {
                          final nn = await _ask('إعادة تسمية', n, ok: 'تغيير');
                          if (nn != null && nn.isNotEmpty && !names.contains(nn)) {
                            await Progress.i.renameBoard(n, nn);
                            if (project == n) project = nn;
                          }
                        } else if (a == 'delete') {
                          await Progress.i.deleteBoard(n);
                          if (project == n) project = '';
                        } else if (a == 'copy') {
                          await Clipboard.setData(ClipboardData(text: Progress.i.board(n)!));
                          _snack('اتنسخ «$n»');
                        }
                        setSheet(() {});
                        setState(() {});
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'rename', child: Text('إعادة تسمية')),
                        PopupMenuItem(value: 'copy', child: Text('تصدير (نسخ)')),
                        PopupMenuItem(value: 'delete', child: Text('حذف', style: TextStyle(color: C.bad))),
                      ],
                    ),
                  ),
                ),
            ]),
          ),
        );
      }),
    );
  }

  String _summary(String? j) {
    if (j == null) return '';
    try {
      final m = jsonDecode(j) as Map<String, dynamic>;
      return '${(m['parts'] as List).length} مكون • ${(m['wires'] as List).length} سلك';
    } catch (_) {
      return '';
    }
  }

  // ------------------------------------------------------------------ build
  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final sp = selPart == null ? null : sim.part(selPart!);
    final sw = selWire != null && selWire! < sim.wires.length ? selWire : null;
    final warn = sizes.where((c) => !c.ok).length + issues.where((i) => i.error).length;
    return Scaffold(
      backgroundColor: skin == Skin.board ? const Color(0xFFC9D0D8) : const Color(0xFFFDFDFB),
      body: Stack(children: [
        Positioned.fill(child: _viewer()),
        // top bar
        Positioned(
          top: pad.top + 6,
          left: 6,
          right: 6,
          child: _bar([
            _ib(Icons.menu_rounded, 'المشاريع', _projects),
            Expanded(
              child: InkWell(
                onTap: _projects,
                child: Text(project.isEmpty ? 'تصميم جديد' : '$project${dirty ? ' •' : ''}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              ),
            ),
            _ib(Icons.undo_rounded, 'تراجع', _undo.isEmpty ? null : _undoAct),
            _ib(Icons.redo_rounded, 'إعادة', _redo.isEmpty ? null : _redoAct),
            _ib(skin == Skin.board ? Icons.schema_outlined : Icons.view_in_ar_outlined, skin == Skin.board ? 'رموز (مخطط)' : 'مجسمات', () {
              Sound.play(Sfx.tap);
              setState(() => skin = skin == Skin.board ? Skin.schematic : Skin.board);
            }),
            _PowerSwitch(on: sim.power, onChanged: _power),
          ]),
        ),
        if (tool == Tool.meter)
          Positioned(
            top: pad.top + 60,
            left: 8,
            child: MeterWidget(
              mode: meterMode,
              reading: readMeter(sim, res, meterMode, probes),
              onMode: (m) => setState(() {
                meterMode = m;
                probes.clear();
                Sound.play(Sfx.click, volume: .5);
              }),
              onClose: () => setState(() {
                tool = Tool.hand;
                probes.clear();
              }),
            ),
          ),
        if (sim.parts.isEmpty)
          Center(
            child: IgnorePointer(
              child: Container(
                margin: const EdgeInsets.all(32),
                padding: const EdgeInsets.all(16),
                decoration: glowCard(r: 16),
                child: const Text(
                  'معمل مفتوح لتصميم دوائر التمديدات\n\n• اضغط ＋ وضيف المكونات\n• المس طرف وبعدين طرف تاني عشان توصّل سلك (الطرف يفضل متعلّم لحد ما توصله أو تلمسه تاني)\n• اضغط ضغطة طويلة على المكون عشان تحركه\n• المس السلك وبعدين اسحب أي جزء أو ركن منه، والضغطة الطويلة عليه تضيف أو تشيل ركن\n• ⚡ احسب المقطع والقاطع المناسب',
                  style: TextStyle(height: 1.6, fontSize: 13),
                ),
              ),
            ),
          ),
        // selection bar
        if (sp != null || sw != null)
          Positioned(left: 6, right: 6, bottom: pad.bottom + 70, child: sw != null ? _wireBar(sw) : _partBar(sp!)),
        // bottom tools
        Positioned(
          left: 6,
          right: 6,
          bottom: pad.bottom + 6,
          child: _bar([
            _ib(Icons.add_circle_rounded, 'مكون', _drawer, big: true, color: C.gold),
            _colorBtn(),
            _secBtn(),
            _ib(Icons.speed, 'آفوميتر', () => setState(() {
                  tool = tool == Tool.meter ? Tool.hand : Tool.meter;
                  probes.clear();
                  selTerm = null;
                  Sound.play(Sfx.click, volume: .5);
                }), color: tool == Tool.meter ? C.gold : null),
            _ib(Icons.auto_awesome_mosaic_outlined, 'نظّم الأسلاك', sim.wires.isEmpty ? null : _tidyAll),
            Badge(
              isLabelVisible: warn > 0,
              label: Text('$warn'),
              child: _ib(Icons.calculate_outlined, 'حساب المقاطع والقواطع', _calc),
            ),
            const Spacer(),
            _ib(Icons.zoom_out, 'تصغير', () => _zoom(.8)),
            _ib(Icons.fit_screen_outlined, 'ملء الشاشة', () => setState(() => _fitFor = null)),
            _ib(Icons.zoom_in, 'تكبير', () => _zoom(1.25)),
          ]),
        ),
      ]),
    );
  }

  Widget _viewer() => LayoutBuilder(builder: (context, box) {
        if (_fitFor != box.biggest) {
          _fitFor = box.biggest;
          _fit(box.biggest);
        }
        final st = BoardState(
          sim: sim, res: res, skin: skin, t: t, selTerm: selTerm, selWire: selWire, selPart: selPart, fx: fx,
          probes: tool == Tool.meter ? probes : const [], issues: issues,
          dragFrom: _drag?.kind == _DK.term && _drag!.moved ? termPos(sim, _drag!.term!) : null, dragTo: _dragTo,
        );
        final free = _drag == null;
        return InteractiveViewer(
          transformationController: _tc,
          constrained: false,
          minScale: _minScale,
          maxScale: 8,
          panEnabled: free,
          scaleEnabled: free,
          boundaryMargin: EdgeInsets.zero,
          child: Listener(
            onPointerDown: (e) => _down(e.localPosition),
            onPointerMove: (e) => _move(e.localPosition),
            onPointerUp: (e) => _up(e.localPosition),
            onPointerCancel: (_) => _cancel(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _tapDown(d.localPosition),
              onTapUp: (d) => _tapUp(d.localPosition),
              onTapCancel: _releaseButtons,
              onLongPressStart: (d) => _longStart(d.localPosition),
              onLongPressMoveUpdate: (d) => _longMove(d.localPosition),
              onLongPressEnd: (_) => _longEnd(),
              child: SizedBox.fromSize(size: boardSize, child: CustomPaint(painter: BoardPainter(st))),
            ),
          ),
        );
      });

  // ------------------------------------------------------------- widgets
  Widget _bar(List<Widget> children) => Material(
        color: C.navy1.withValues(alpha: .92),
        elevation: 4,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: MediaQuery.sizeOf(context).width - 20),
              child: IntrinsicHeight(child: Row(children: [for (final c in children) c is Expanded ? SizedBox(width: 130, child: c.child) : (c is Spacer ? const SizedBox(width: 8) : c)])),
            ),
          ),
        ),
      );

  Widget _ib(IconData i, String tip, VoidCallback? f, {bool big = false, Color? color}) => IconButton(
        tooltip: tip,
        onPressed: f,
        visualDensity: VisualDensity.compact,
        iconSize: big ? 32 : 22,
        icon: Icon(i, color: f == null ? Colors.white24 : (color ?? C.text)),
      );

  Widget _colorDot(WireColor col, double size, {bool sel = false}) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: col == WireColor.earth ? const SweepGradient(colors: [Color(0xFF2FA84F), Color(0xFFF3D21F), Color(0xFF2FA84F), Color(0xFFF3D21F), Color(0xFF2FA84F)]) : null,
          color: col == WireColor.earth ? null : wireColor(col),
          border: Border.all(color: sel ? C.goldHi : Colors.white54, width: sel ? 3 : 1.2),
        ),
      );

  Widget _colorBtn() => PopupMenuButton<WireColor>(
        tooltip: 'لون السلك الجديد',
        initialValue: color,
        onSelected: (c) => setState(() => color = c),
        itemBuilder: (_) => [
          for (final c in WireColor.values) PopupMenuItem(value: c, child: Row(children: [_colorDot(c, 20), const SizedBox(width: 10), Text(wireColorNames[c]!)])),
        ],
        child: Padding(padding: const EdgeInsets.all(8), child: _colorDot(color, 24, sel: true)),
      );

  Widget _secBtn() => PopupMenuButton<double>(
        tooltip: 'مقطع السلك الجديد',
        initialValue: section,
        onSelected: (v) => setState(() => section = v),
        itemBuilder: (_) => [for (final c in cableSections) PopupMenuItem(value: c, child: Text('${fmtSec(c)} مم²  (أقصى قاطع ${maxBreakerFor[c]}A)'))],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Text('${fmtSec(section)}مم²', style: const TextStyle(fontWeight: FontWeight.w700, color: C.goldHi, fontSize: 13)),
        ),
      );

  Widget _partBar(Part p) => _bar([
        Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: PartIcon(p.kind, size: 30, skin: skin)),
        Expanded(child: Text('${p.id} • ${p.type.name}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
        _ib(Icons.tune_rounded, 'الخصائص', () => _props(p)),
        _ib(Icons.rotate_left, 'لف', () => _rotate(p, -1)),
        _ib(Icons.rotate_right, 'لف', () => _rotate(p, 1)),
        _ib(Icons.copy_rounded, 'نسخة', () => _duplicate(p)),
        _ib(Icons.delete_outline, 'حذف', () => _deletePart(p.id), color: C.bad),
        _ib(Icons.close, 'إلغاء التحديد', () => setState(() => selPart = null)),
      ]);

  Widget _wireBar(int i) {
    final w = sim.wires[i];
    return _bar([
      for (final c in WireColor.values)
        InkWell(
          onTap: () {
            _snapshot();
            w.color = c;
            _changed();
          },
          child: Padding(padding: const EdgeInsets.all(5), child: _colorDot(c, 22, sel: w.color == c)),
        ),
      PopupMenuButton<double>(
        tooltip: 'مقطع السلك',
        onSelected: (v) {
          _snapshot();
          w.sec = v;
          _changed();
        },
        itemBuilder: (_) => [for (final c in cableSections) PopupMenuItem(value: c, child: Text('${fmtSec(c)} مم²'))],
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8), child: Text('${fmtSec(w.sec)}مم²', style: const TextStyle(fontWeight: FontWeight.w700, color: C.goldHi))),
      ),
      _ib(Icons.straight, 'سلك مستقيم', () {
        _snapshot();
        w.pts = _straight(i);
        _changed();
      }),
      _ib(Icons.turn_right, 'مسار بزوايا قايمة', () => _tidyOne(i)),
      _ib(Icons.content_cut, 'شيل السلك', () => _deleteWire(i), color: C.bad),
      _ib(Icons.close, 'إلغاء التحديد', () => setState(() => selWire = null)),
    ]);
  }

  // ------------------------------------------------------------- sheets
  Future<void> _drawer() async {
    final k = await showModalBottomSheet<Kind>(
      context: context,
      backgroundColor: C.navy1,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * .75),
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
            for (final g in partGroups.entries) ...[
              SectionTitle(g.key),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final kind in g.value)
                  InkWell(
                    onTap: () => Navigator.pop(ctx, kind),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 92,
                      padding: const EdgeInsets.all(6),
                      decoration: glowCard(r: 12),
                      child: Column(children: [
                        Container(
                          decoration: BoxDecoration(color: skin == Skin.board ? const Color(0xFFDDE2E8) : Colors.white, borderRadius: BorderRadius.circular(8)),
                          padding: const EdgeInsets.all(4),
                          child: PartIcon(kind, size: 58, skin: skin),
                        ),
                        const SizedBox(height: 4),
                        Text(partTypes[kind]!.name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, height: 1.2)),
                      ]),
                    ),
                  ),
              ]),
            ],
          ]),
        ),
      ),
    );
    if (k != null) _addPart(k);
  }

  Future<void> _props(Part p) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: C.navy1,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        void upd(VoidCallback f) {
          _snapshot();
          f();
          _changed();
          set(() {});
        }

        Widget chips<T>(String label, List<T> vals, T cur, String Function(T) txt, void Function(T) on) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(label),
                for (final v in vals) ChoiceChip(label: Text(txt(v)), selected: v == cur, onSelected: (_) => upd(() => on(v))),
              ]),
            );
        final wattsList = switch (p.kind) {
          Kind.lamp => [5, 9, 12, 15, 25, 40, 60, 100, 200],
          Kind.tube || Kind.ballast => [18, 20, 36, 40, 58],
          Kind.socket => [100, 500, 1000, 1500, 2000, 3000],
          Kind.heater => [1200, 1500, 2000, 2500, 3000],
          Kind.fan => [50, 75, 100],
          Kind.exhaust => [25, 40, 60, 100],
          Kind.driver => [12, 18, 20, 24, 36],
          _ => <int>[],
        };
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                PartIcon(p.kind, size: 44, skin: skin),
                const SizedBox(width: 10),
                Expanded(child: Text('${p.id} • ${p.type.name}\n${p.type.en}', style: const TextStyle(fontWeight: FontWeight.w700))),
              ]),
              const SizedBox(height: 12),
              if (wattsList.isNotEmpty) chips<int>(p.kind == Kind.socket ? 'الحمل المتوقع (W): ' : 'القدرة (W): ', wattsList, p.watts, (v) => '$v', (v) => p.watts = v),
              if (p.kind == Kind.lamp)
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('لمبة LED'), value: p.led, onChanged: (v) => upd(() => p.led = v)),
              if (breakerKinds.contains(p.kind)) ...[
                chips<int>('تيار القاطع: ', mcbRatings, p.rating, (v) => '${v}A', (v) => p.rating = v),
                Row(children: [
                  Text('طول كابل الدائرة: ${p.len.round()} م'),
                  Expanded(child: Slider(value: p.len.clamp(1, 100), min: 1, max: 100, divisions: 99, onChanged: (v) => upd(() => p.len = v.roundToDouble()))),
                ]),
              ],
              if (p.kind == Kind.dimmer || p.kind == Kind.fanreg)
                Row(children: [
                  Text(p.kind == Kind.fanreg ? 'السرعة' : 'الإضاءة'),
                  Expanded(child: Slider(value: p.level, divisions: p.kind == Kind.fanreg ? 5 : 20, onChanged: (v) => upd(() => p.level = v))),
                ]),
              if (p.kind == Kind.pir || p.kind == Kind.photocell)
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(p.kind == Kind.pir ? 'فيه حركة قدام الحساس' : 'الدنيا ليل (ضلمة)'),
                  value: p.on,
                  onChanged: (v) => upd(() => p.on = v),
                ),
              if (p.kind == Kind.socket)
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('فيه جهاز متوصل في البريزة'), value: p.plug, onChanged: (v) => upd(() => p.plug = v)),
              Wrap(spacing: 8, children: [
                OutlinedButton.icon(onPressed: () => _rotate(p, 1), icon: const Icon(Icons.rotate_right), label: const Text('لف')),
                OutlinedButton.icon(onPressed: () { Navigator.pop(ctx); _duplicate(p); }, icon: const Icon(Icons.copy_rounded), label: const Text('نسخة')),
                TextButton.icon(onPressed: () { Navigator.pop(ctx); _deletePart(p.id); }, icon: const Icon(Icons.delete_outline, color: C.bad), label: const Text('حذف')),
              ]),
            ]),
          ),
        );
      }),
    );
  }

  Future<void> _calc() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: C.navy1,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final list = sizeCircuits(sim);
        final errs = issues.where((i) => i.error).toList();
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * .8),
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 16), shrinkWrap: true, children: [
              const Text('حساب مقطع الموصلات والقاطع المناسب', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: C.goldHi)),
              const Text('I = P ÷ (220 × PF) • هبوط الجهد = 2 × L × I × 0.0175 ÷ S (المسموح 3% إنارة و5% قوى)', style: TextStyle(fontSize: 11, color: C.dim, height: 1.5)),
              const SizedBox(height: 8),
              if (list.isEmpty)
                const Padding(padding: EdgeInsets.all(12), child: Text('ضيف قاطع آلي (MCB) ووصّل الأحمال بعده عشان يتحسب مقطع الدائرة.', style: TextStyle(color: C.dim))),
              for (final cs in list)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: glowCard(r: 14, border: cs.ok ? C.ok.withValues(alpha: .6) : C.warn),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(cs.ok ? Icons.check_circle : Icons.warning_amber_rounded, color: cs.ok ? C.ok : C.warn),
                      const SizedBox(width: 6),
                      Expanded(child: Text('الدائرة ${cs.breaker.id} (قاطع ${cs.breaker.rating}A)', style: const TextStyle(fontWeight: FontWeight.w700))),
                    ]),
                    const SizedBox(height: 6),
                    Text('الأحمال: ${cs.loads.isEmpty ? '—' : cs.loads.map((l) => l.id).join('، ')}', style: const TextStyle(fontSize: 12.5)),
                    Text('القدرة ${cs.watts.round()} W • التيار ${cs.amps.toStringAsFixed(2)} A • طول الكابل ${cs.breaker.len.round()} م', style: const TextStyle(fontSize: 12.5)),
                    const SizedBox(height: 6),
                    Row(children: [
                      _res('القاطع المناسب', '${cs.breakerA} A'),
                      _res('مقطع السلك', '${fmtSec(cs.section)} مم²'),
                      _res('هبوط الجهد', '${cs.dropPct.toStringAsFixed(2)}%'),
                    ]),
                    for (final w in cs.warnings) Padding(padding: const EdgeInsets.only(top: 4), child: Text('• $w', style: const TextStyle(color: C.warn, fontSize: 12.5))),
                    if (cs.loads.isNotEmpty && (cs.breaker.rating != cs.breakerA || cs.wires.any((i) => sim.wires[i].sec != cs.section)))
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton.icon(
                          onPressed: () {
                            _snapshot();
                            cs.breaker.rating = cs.breakerA;
                            for (final i in cs.wires) {
                              sim.wires[i].sec = cs.section;
                            }
                            // the neutral and earth wires of the same circuit follow the phase section
                            _matchReturnWires(cs);
                            _changed();
                            set(() {});
                          },
                          icon: const Icon(Icons.auto_fix_high),
                          label: const Text('طبّق المقترح'),
                        ),
                      ),
                  ]),
                ),
              if (errs.isNotEmpty) ...[
                const Divider(),
                Text('أخطاء في التوصيل (${errs.length})', style: const TextStyle(fontWeight: FontWeight.w700, color: C.bad)),
                for (final i in errs.take(8))
                  ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: const Icon(Icons.close_rounded, color: C.bad), title: Text(i.title), subtitle: Text(i.why, style: const TextStyle(fontSize: 11.5, color: C.dim))),
              ],
              const Divider(),
              const Text('جدول الاختيار (نحاس، عزل PVC، داخل مواسير)', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Table(
                border: TableBorder.all(color: Colors.white24),
                children: [
                  const TableRow(children: [_Cell('المقطع مم²', head: true), _Cell('أقصى قاطع', head: true), _Cell('الاستخدام', head: true)]),
                  for (final c in cableSections)
                    TableRow(children: [
                      _Cell(fmtSec(c)),
                      _Cell('${maxBreakerFor[c]} A'),
                      _Cell(switch (c) { 1.5 => 'إنارة', 2.5 => 'برايز', 4.0 => 'سخان / تكييف 1.5 حصان', 6.0 => 'تكييف كبير / مطبخ', 10.0 => 'تغذية شقة', _ => 'تغذية رئيسية' }),
                    ]),
                ],
              ),
            ]),
          ),
        );
      }),
    );
  }

  /// give the neutral/earth wires of a circuit's loads the same section as its phase wires
  void _matchReturnWires(CircuitSize cs) {
    final ids = cs.loads.map((l) => l.id).toSet();
    for (final w in sim.wires) {
      final pa = w.a.split('.').first, pb = w.b.split('.').first;
      if ((ids.contains(pa) || ids.contains(pb)) && w.sec < cs.section) w.sec = cs.section;
    }
  }

  Widget _res(String k, String v) => Expanded(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: .06), borderRadius: BorderRadius.circular(10)),
          child: Column(children: [
            Text(k, style: const TextStyle(fontSize: 10.5, color: C.dim)),
            Text(v, style: const TextStyle(fontWeight: FontWeight.w700, color: C.goldHi)),
          ]),
        ),
      );
}

class _Cell extends StatelessWidget {
  final String s;
  final bool head;
  const _Cell(this.s, {this.head = false});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(6),
        child: Text(s, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, fontWeight: head ? FontWeight.w700 : FontWeight.w400, color: head ? C.goldHi : C.text)),
      );
}

class _PowerSwitch extends StatelessWidget {
  final bool on;
  final ValueChanged<bool> onChanged;
  const _PowerSwitch({required this.on, required this.onChanged});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: InkWell(
          onTap: () => onChanged(!on),
          borderRadius: BorderRadius.circular(20),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: on ? const Color(0xFFD32F2F) : Colors.white10,
              border: Border.all(color: on ? const Color(0xFFFF8A80) : Colors.white24),
              boxShadow: on ? [const BoxShadow(color: Color(0x88FF1744), blurRadius: 12)] : null,
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.power_settings_new_rounded, size: 18, color: on ? Colors.white : C.dim),
              const SizedBox(width: 4),
              Text(on ? 'شغّال' : 'مفصول', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: on ? Colors.white : C.dim)),
            ]),
          ),
        ),
      );
}

enum _DK { part, bend, leg, term }

class _Drag {
  final _DK kind;
  final Offset start;
  final int? wire;
  int? idx;
  final String? term;
  final String? part;
  final Offset? orig;
  bool moved = false;
  bool prepared = false;
  List<Offset>? base;
  _Drag(this.kind, this.start, {this.wire, this.idx, this.term, this.part, this.orig});
}
