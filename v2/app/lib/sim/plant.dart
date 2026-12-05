// Machines the schematic drives: a cart, a hoist, a three-floor lift, a sorting
// conveyor, a pneumatic press and a bottle-filling line. Each machine is bound to
// the drawing by device tags (M1, B1, Y1…): it reads the motors and valve coils of
// the running simulation and moves its own sensors and limit switches.
import 'dart:math' as math;

/// what a machine needs from the running circuit, by device tag
abstract class PlantIo {
  /// signed speed of the motor (−1…1), 0 when it is not running
  double motor(String tag);

  /// is the load (valve coil, lamp) with this tag energised
  bool on(String tag);

  /// set a sensor / limit switch
  void sense(String tag, bool active);

  /// is there a device with this tag in the drawing
  bool has(String tag);
}

class PlantTag {
  final String tag, role, nameAr; // role: motor · valve · sensor
  /// not used by the ready-made solution (for the student's own improvements)
  final bool extra;
  const PlantTag(this.tag, this.role, this.nameAr, {this.extra = false});
}

class PlantDef {
  final String key, title, desc, task, ready;
  final List<PlantTag> tags;
  final Plant Function() make;
  const PlantDef(this.key, this.title, this.desc, this.task, this.ready, this.tags, this.make);
}

class Box {
  static int _ids = 0;

  /// stays the same while the box is on the machine (the 3D scene follows it by id)
  final int id = ++_ids;
  double s; // position along the belt 0…1 (1 = end stop)
  final bool metal;
  final int size; // 0 small · 1 medium · 2 large (3-size sorter)
  double dwell = 0, fill = 0;
  double y = 0; // pushed across the belt 0…1 (1 = in the bin)
  int items = 0; // products packed in a carton
  bool pressed = false;
  Box(this.s, {this.metal = false, this.size = 0});
}

abstract class Plant {
  String get key;
  double t = 0;
  final Map<String, bool> _last = {};

  /// counters shown under the scene
  final Map<String, int> count = {};
  void step(double dt, PlantIo io);

  void tick(double dt, PlantIo io) {
    t += dt;
    step(dt, io);
  }

  /// report a sensor only when it changes, so a student can still press it by hand
  void put(PlantIo io, String tag, bool v) {
    if (_last[tag] == v) return;
    _last[tag] = v;
    io.sense(tag, v);
  }

  void bump(String k) => count[k] = (count[k] ?? 0) + 1;

  /// sensor states as the machine last reported them (for the scene's lamps)
  bool sensor(String tag) => _last[tag] ?? false;

  /// a new simulation started: report every sensor again on the next step
  void resync() => _last.clear();

  /// a tap on the scene (0–1 across, 0–1 down): place or take a part
  void tap(double x, double y) {}
}

/// cart on a track between LS1 (left) and LS2 (right); M1 forward drives right
class CartPlant extends Plant {
  @override
  String get key => 'cart';
  double x = 0.5;
  @override
  void step(double dt, PlantIo io) {
    final was = x;
    x = (x + io.motor('M1') * 0.16 * dt).clamp(0.0, 1.0).toDouble();
    if (was > 0.02 && x <= 0.02 || was < 0.98 && x >= 0.98) bump('رحلات');
    put(io, 'LS1', x <= 0.02);
    put(io, 'LS2', x >= 0.98);
  }
}

/// hoist: M1 forward lifts the hook; B1 bottom limit, B2 top limit
class HoistPlant extends Plant {
  @override
  String get key => 'hoist';
  double z = 0;
  @override
  void step(double dt, PlantIo io) {
    final was = z;
    z = (z + io.motor('M1') * 0.12 * dt).clamp(0.0, 1.0).toDouble();
    if (was < 0.98 && z >= 0.98) bump('رفعات');
    put(io, 'B1', z <= 0.02);
    put(io, 'B2', z >= 0.98);
  }
}

/// three-floor lift: M1 forward goes up; floor switches B1 B2 B3
class LiftPlant extends Plant {
  @override
  String get key => 'lift';
  static const floors = [0.0, 0.5, 1.0];
  double z = 0, door = 1; // door 1 = open
  @override
  void step(double dt, PlantIo io) {
    final v = io.motor('M1');
    z = (z + v * 0.09 * dt).clamp(0.0, 1.0).toDouble();
    var at = -1;
    for (var i = 0; i < 3; i++) {
      final a = (z - floors[i]).abs() <= 0.015;
      put(io, 'B${i + 1}', a);
      if (a) at = i;
    }
    final open = v.abs() < 0.01 && at >= 0;
    final was = door;
    door = (door + (open ? 1.5 : -3) * dt).clamp(0.0, 1.0).toDouble();
    if (was < 1 && door >= 1) bump('وقفات');
  }

  int get floor {
    var best = 0;
    for (var i = 1; i < 3; i++) {
      if ((z - floors[i]).abs() < (z - floors[best]).abs()) best = i;
    }
    return best;
  }
}

/// belt sorting: M1 drives the belt, B2 (inductive) sees metal in front of the
/// pusher, Y1 pushes it into the bin; B1 (photo) sees a box at the end stop
class SortPlant extends Plant {
  @override
  String get key => 'sort';
  final boxes = <Box>[];
  double ext = 0; // pusher 0 retracted … 1 out
  double _feed = 1.2;
  final _r = math.Random(3);
  double belt = 0; // belt travel, for the moving slats
  static const sensorAt = 0.6, endAt = 1.0;
  @override
  void step(double dt, PlantIo io) {
    final v = math.max(0.0, io.motor('M1'));
    belt += v * 0.11 * dt;
    // feeder puts a box on the belt while it runs
    _feed -= dt * (v > 0.05 ? 1 : 0);
    if (_feed <= 0 && boxes.where((b) => b.s < 0.15).isEmpty && boxes.length < 7) {
      boxes.add(Box(0, metal: _r.nextDouble() < 0.5));
      _feed = 2.2;
    }
    for (final b in boxes) {
      b.s = math.min(endAt, b.s + v * 0.11 * dt);
      if (b.s >= endAt) b.dwell += dt;
    }
    // a worker takes the box at the end after a moment
    final taken = boxes.where((b) => b.dwell > 1.6).toList();
    for (final b in taken) {
      boxes.remove(b);
      bump(b.metal ? 'معدن فات' : 'بلاستيك');
    }
    final y1 = io.on('Y1');
    ext = (ext + (y1 ? 3.0 : -2.2) * dt).clamp(0.0, 1.0).toDouble();
    if (ext > 0.55) {
      final hit = boxes.where((b) => (b.s - sensorAt).abs() < 0.06).toList();
      for (final b in hit) {
        boxes.remove(b);
        bump(b.metal ? 'معدن اتفرز' : 'بلاستيك اتفرز غلط');
      }
    }
    put(io, 'B1', boxes.any((b) => b.s >= endAt - 0.03));
    put(io, 'B2', boxes.any((b) => b.metal && (b.s - sensorAt).abs() < 0.05));
    put(io, 'B3', ext < 0.05);
    put(io, 'B4', ext > 0.95);
  }

  @override
  void tap(double x, double y) {
    if (boxes.where((b) => b.s < 0.15).isEmpty) boxes.add(Box(0, metal: x > 0.5));
  }
}

/// pneumatic press: Y1 drives the ram down (spring return), B1 ram up, B2 ram down,
/// B3 (photo) a part in the die
class PressPlant extends Plant {
  @override
  String get key => 'press';
  double ext = 0;
  Box? part = Box(0.5);
  double _wait = 0;
  @override
  void step(double dt, PlantIo io) {
    final y1 = io.on('Y1');
    ext = (ext + (y1 ? 1.6 : -1.3) * dt).clamp(0.0, 1.0).toDouble();
    final p = part;
    if (p != null && ext > 0.95 && !p.pressed) {
      p.pressed = true;
      bump('قطع اتكبست');
    }
    if (p != null && p.pressed && ext < 0.05) {
      _wait += dt;
      if (_wait > 1.0) {
        part = null; // ejected
        _wait = 0;
      }
    } else if (p == null) {
      _wait += dt;
      if (_wait > 1.2) {
        part = Box(0.5);
        _wait = 0;
      }
    }
    put(io, 'B1', ext < 0.05);
    put(io, 'B2', ext > 0.95);
    put(io, 'B3', part != null && !(part!.pressed));
  }

  @override
  void tap(double x, double y) {
    part ??= Box(0.5);
  }
}

/// bottle filling: M1 belt, B1 (photo) bottle under the nozzle, Y1 filling valve,
/// B2 level probe: the bottle under the nozzle is full
class FillPlant extends Plant {
  @override
  String get key => 'fill';
  final bottles = <Box>[];
  double _feed = 0.5, belt = 0;
  static const nozzle = 0.5;
  @override
  void step(double dt, PlantIo io) {
    final v = math.max(0.0, io.motor('M1'));
    belt += v * 0.1 * dt;
    _feed -= dt * (v > 0.05 ? 1 : 0);
    if (_feed <= 0 && bottles.where((b) => b.s < 0.2).isEmpty) {
      bottles.add(Box(0));
      _feed = 3.0;
    }
    for (final b in bottles) {
      b.s += v * 0.1 * dt;
    }
    final under = bottles.where((b) => (b.s - nozzle).abs() < 0.03).toList();
    final y1 = io.on('Y1');
    for (final b in under) {
      if (y1) b.fill = math.min(1.0, b.fill + 0.32 * dt);
    }
    if (y1 && under.isEmpty) bump('مية وقعت على السير');
    final out = bottles.where((b) => b.s > 1.05).toList();
    for (final b in out) {
      bottles.remove(b);
      bump(b.fill >= 0.95 ? 'زجاجات مليانة' : 'زجاجات ناقصة');
    }
    put(io, 'B1', under.isNotEmpty);
    put(io, 'B2', under.any((b) => b.fill >= 0.95));
  }
}

const kPlants = <PlantDef>[
  PlantDef('cart', 'عربة نقل رايح جاي', 'عربة على قضبان بيحركها الموتور M1 بين مفتاحين نهاية شوط LS1 (شمال) وLS2 (يمين).',
      'ارسم دايرة عكس حركة: K1 يودّي العربة يمين وK2 يرجّعها. خلّي العربة ترجع لوحدها لما تلمس LS2، وتقف أو ترجع تاني عند LS1.', 'c_rev_auto', [
    PlantTag('M1', 'motor', 'موتور العربة (أمام = يمين)'),
    PlantTag('LS1', 'sensor', 'نهاية الشوط الشمال'),
    PlantTag('LS2', 'sensor', 'نهاية الشوط اليمين'),
  ], CartPlant.new),
  PlantDef('hoist', 'ونش رفع', 'ونش بيرفع حمل بالموتور M1، ومعاه مفتاح حد سفلي B1 وعلوي B2.',
      'S1 يرفع وS2 ينزّل طول ما إنت ضاغط. مفتاح الحد العلوي B2 يوقف الرفع، والسفلي B1 يوقف التنزيل، ولازم يبقى فيه منع تداخل بين K1 وK2.', 'x_hoist', [
    PlantTag('M1', 'motor', 'موتور الونش (أمام = رفع)'),
    PlantTag('B1', 'sensor', 'حد سفلي'),
    PlantTag('B2', 'sensor', 'حد علوي'),
  ], HoistPlant.new),
  PlantDef('lift', 'أسانسير 3 أدوار', 'كابينة أسانسير بيحركها الموتور M1، وفي كل دور حساس: B1 للأرضي، وB2 للأول، وB3 للتاني.',
      'زراير الطلب S1 وS2 وS3. الطلب لازم يتحفظ في ريليه لحد ما الكابينة توصل الدور. الكابينة تطلع لو الدور المطلوب فوقها وتنزل لو تحتها، وتقف عند حساس الدور.', 'x_lift', [
    PlantTag('M1', 'motor', 'موتور الأسانسير (أمام = طلوع)'),
    PlantTag('B1', 'sensor', 'حساس الدور الأرضي'),
    PlantTag('B2', 'sensor', 'حساس الدور الأول'),
    PlantTag('B3', 'sensor', 'حساس الدور التاني'),
  ], LiftPlant.new),
  PlantDef('sort', 'سير فرز المعادن', 'سير بيحركه M1 وعليه كراتين معدن وبلاستيك. الحساس الحثي B2 بيشوف المعدن قدام البستم Y1، والفوتوسل B1 بيشوف الكرتونة في آخر السير، والحساسين B3 وB4 بيبينوا البستم راجع ولا طالع.',
      'شغّل السير بضاغط تشغيل وإيقاف. أي كرتونة معدن توصل قدام البستم، البستم يزقها في صندوق المعادن. البلاستيك يكمّل لآخر السير.', 'x_sort', [
    PlantTag('M1', 'motor', 'موتور السير'),
    PlantTag('Y1', 'valve', 'ملف صمام البستم'),
    PlantTag('B1', 'sensor', 'فوتوسل آخر السير', extra: true),
    PlantTag('B2', 'sensor', 'حساس حثي للمعدن'),
    PlantTag('B3', 'sensor', 'ريد: البستم راجع', extra: true),
    PlantTag('B4', 'sensor', 'ريد: البستم طالع', extra: true),
  ], SortPlant.new),
  PlantDef('press', 'مكبس نيوماتيك', 'مكبس بيشتغل بالهوا: ملف الصمام Y1 بينزّل الذراع، ولما يتفصل الياي بيرجّعها. B1 بيبين إن الذراع فوق، وB2 إنها تحت، وB3 فوتوسل بيشوف القطعة.',
      'ضغطة على S1 تعمل دورة كبس واحدة، بشرط تكون القطعة موجودة (B3). الذراع تنزل لحد B2 وبعدين ترجع لوحدها.', 'x_press', [
    PlantTag('Y1', 'valve', 'ملف صمام المكبس'),
    PlantTag('B1', 'sensor', 'ريد: الذراع فوق', extra: true),
    PlantTag('B2', 'sensor', 'ريد: الذراع تحت'),
    PlantTag('B3', 'sensor', 'فوتوسل: القطعة موجودة'),
  ], PressPlant.new),
  PlantDef('fill', 'خط تعبئة زجاجات', 'سير بيحركه M1 وعليه زجاجات فاضية. الفوتوسل B1 بيشوف الزجاجة تحت البزبوز، وصمام التعبئة Y1، وحساس المستوى B2 بيبين إن الزجاجة اتملت.',
      'السير يمشي لحد ما زجاجة توصل تحت البزبوز، فيقف ويفتح Y1. لما B2 يحس إنها اتملت يقفل Y1 والسير يكمّل.', 'x_fill', [
    PlantTag('M1', 'motor', 'موتور السير'),
    PlantTag('Y1', 'valve', 'صمام التعبئة'),
    PlantTag('B1', 'sensor', 'فوتوسل تحت البزبوز'),
    PlantTag('B2', 'sensor', 'حساس مستوى الزجاجة'),
  ], FillPlant.new),
];

/// conveyor of the production lines: M1 moves boxes from the feeder table to the
/// roller table at the end; B1 (photo) sees a box waiting at the end
class BeltPlant extends Plant {
  @override
  String get key => 'belt';
  final boxes = <Box>[];
  double _feed = 0.4, belt = 0;
  static const endAt = 1.0;

  /// the worker who takes the boxes off the end (a tap at the end sends him away / back)
  bool worker = true;
  @override
  void step(double dt, PlantIo io) {
    final v = math.max(0.0, io.motor('M1'));
    belt += v * 0.12 * dt;
    _feed -= dt * (v > 0.05 ? 1 : 0);
    if (_feed <= 0 && boxes.where((b) => b.s < 0.18).isEmpty && boxes.length < 6) {
      boxes.add(Box(0));
      _feed = 2.6;
    }
    // boxes queue: each keeps a gap behind the one in front
    boxes.sort((a, b) => b.s.compareTo(a.s));
    double front = endAt + 0.12;
    for (final b in boxes) {
      b.s = math.min(math.min(endAt, front - 0.12), b.s + v * 0.12 * dt);
      front = b.s;
      if (b.s >= endAt - 0.04) b.dwell += dt;
    }
    // a worker takes a box off the roller table
    final taken = worker ? boxes.where((b) => b.dwell > 2.0).toList() : const <Box>[];
    for (final b in taken) {
      boxes.remove(b);
      bump('كراتين اتنقلت');
    }
    put(io, 'B1', boxes.any((b) => b.s >= endAt - 0.04));
  }

  @override
  void tap(double x, double y) {
    if (x > 0.7) {
      worker = !worker;
      if (worker) {
        for (final b in boxes) {
          b.dwell = math.min(b.dwell, 1.0); // he takes the waiting box a moment later
        }
      }
      return;
    }
    if (boxes.where((b) => b.s < 0.18).isEmpty) boxes.add(Box(0));
  }
}

/// exhaust fan: M1 turns the blades (angle in degrees)
class FanPlant extends Plant {
  @override
  String get key => 'fan';
  double angle = 0, spd = 0;
  double _on = 0;
  @override
  void step(double dt, PlantIo io) {
    final v = io.motor('M1');
    spd = v;
    // the drawn blades turn slower than the real 1400 rpm: at 30 frames a second a
    // faster turn aliases into blades that seem to stand still or jump
    angle = (angle + v * 200 * dt) % 360;
    if (v.abs() > 0.5) {
      _on += dt;
      if (_on >= 60) {
        _on = 0;
        bump('دقايق شفط');
      }
    }
  }
}

/// jaw crusher: M1 turns the flywheel (degrees); gravel counted while it runs at speed
class CrusherPlant extends Plant {
  @override
  String get key => 'crusher';
  double angle = 0, _t = 0;
  @override
  void step(double dt, PlantIo io) {
    final v = io.motor('M1');
    angle = (angle + v * 260 * dt) % 360;
    if (v.abs() > 0.8) {
      _t += dt;
      if (_t >= 12) {
        _t = 0;
        bump('طن زلط');
      }
    }
  }
}

/// overhead crane: M1 hook up (+), M2 trolley right (+), M3 bridge forward (+);
/// B1 hook top, B2 hook bottom, B3/B4 trolley left / right, B5/B6 bridge back / front
class CranePlant extends Plant {
  @override
  String get key => 'crane';
  double x = 0.5, y = 0.5, z = 0.6;
  @override
  void step(double dt, PlantIo io) {
    final wz = z;
    z = (z + io.motor('M1') * 0.12 * dt).clamp(0.0, 1.0).toDouble();
    x = (x + io.motor('M2') * 0.12 * dt).clamp(0.0, 1.0).toDouble();
    y = (y + io.motor('M3') * 0.09 * dt).clamp(0.0, 1.0).toDouble();
    if (wz < 0.98 && z >= 0.98) bump('رفعات');
    put(io, 'B1', z >= 0.98);
    put(io, 'B2', z <= 0.02);
    put(io, 'B3', x <= 0.02);
    put(io, 'B4', x >= 0.98);
    put(io, 'B5', y <= 0.02);
    put(io, 'B6', y >= 0.98);
  }
}

/// drying oven: heaters E1 warm it, the fan M1 cools it; thermostat B1 trips at 80 %
/// and resets at 70 %. Heaters on with the fan stopped overheat the elements.
class OvenPlant extends Plant {
  @override
  String get key => 'oven';
  double temp = 0.1, angle = 0, _dry = 0, _hot = 0;
  bool _stat = false;
  @override
  void step(double dt, PlantIo io) {
    final fan = io.motor('M1').abs();
    final heat = io.on('E1');
    angle = (angle + fan * 200 * dt) % 360; // drawn slower than real, see FanPlant
    temp += ((heat ? 0.06 : 0) - fan * 0.012 - (temp - 0.1) * 0.012) * dt;
    temp = temp.clamp(0.0, 1.0).toDouble();
    if (_stat ? temp < 0.7 : temp >= 0.8) _stat = !_stat;
    put(io, 'B1', _stat);
    if (temp >= 0.6) {
      _dry += dt;
      if (_dry >= 10) {
        _dry = 0;
        bump('ألواح نشفت');
      }
    }
    _hot = heat && fan < 0.3 ? _hot + dt : 0;
    if (_hot > 6) {
      _hot = 0;
      bump('سخونية من غير مروحة');
    }
  }
}

/// dough mixer: M1 turns the hook either way; B1 the guard is down (a tap lifts it)
class MixerPlant extends Plant {
  @override
  String get key => 'mixer';
  double angle = 0, _t = 0;
  bool guard = true;
  @override
  void step(double dt, PlantIo io) {
    final v = io.motor('M1');
    angle = (angle + v * 240 * dt) % 360;
    if (v.abs() > 0.5) {
      _t += dt;
      if (_t >= 15) {
        _t = 0;
        bump('عجنات');
      }
    }
    put(io, 'B1', guard);
  }

  @override
  void tap(double x, double y) => guard = !guard;
}

/// water tank with two pumps M1, M2 and a steady draw; floats B1 (25 %) and B2 (85 %)
class Tank2Plant extends Plant {
  @override
  String get key => 'tank2';
  double level = 0.5;
  @override
  void step(double dt, PlantIo io) {
    final fill = (io.motor('M1').abs() + io.motor('M2').abs()) * 0.07;
    final was = level;
    level = (level + (fill - 0.025) * dt).clamp(0.0, 1.0).toDouble();
    if (was < 0.85 && level >= 0.85) bump('مرات اتملا');
    put(io, 'B1', level >= 0.25);
    put(io, 'B2', level >= 0.85);
  }
}

/// bottle washer: wash Y1, rinse Y2, dry Y3; B1 the doors are shut (a tap opens them).
/// A full cycle is the three in order.
class WasherPlant extends Plant {
  @override
  String get key => 'washer';
  bool door = true;
  int _stage = 0;
  @override
  void step(double dt, PlantIo io) {
    final on = [io.on('Y1'), io.on('Y2'), io.on('Y3')];
    if (_stage < 3 && on[_stage]) _stage++;
    if (_stage == 3 && !on.any((x) => x)) {
      _stage = 0;
      bump('دورات غسيل');
    }
    if (on[0] && _stage > 1) _stage = 1; // started over
    put(io, 'B1', door);
  }

  @override
  void tap(double x, double y) => door = !door;
}

/// hydraulic press: the pump M1 gives pressure, Y1 drives the ram down, Y2 up;
/// B1 ram at the top, B2 pressure switch (ram down on the part, still pushed)
class HPressPlant extends Plant {
  @override
  String get key => 'hpress';
  double z = 0;
  @override
  void step(double dt, PlantIo io) {
    final p = io.motor('M1').abs() > 0.3;
    final dn = io.on('Y1'), up = io.on('Y2');
    final was = z;
    if (p && dn && !up) z += 0.28 * dt;
    if (p && up && !dn) z -= 0.4 * dt;
    z = z.clamp(0.0, 1.0).toDouble();
    if (was < 0.98 && z >= 0.98) bump('قطع اتكبست');
    put(io, 'B1', z <= 0.02);
    put(io, 'B2', z >= 0.98 && dn && p);
  }
}

/// packing line: three belts in a row (M1 → M2 → M3, each 1 unit long); a box waits at
/// the end of a belt while the next one stands, and piles up; B1 sees boxes leaving
class Line3Plant extends Plant {
  @override
  String get key => 'line3';
  final boxes = <Box>[];
  double _feed = 0.3;
  static const end = 3.25;
  @override
  void step(double dt, PlantIo io) {
    final v = [for (final m in const ['M1', 'M2', 'M3']) math.max(0.0, io.motor(m))];
    _feed -= dt * (v[0] > 0.05 ? 1 : 0);
    if (_feed <= 0 && boxes.where((b) => b.s < 0.25).isEmpty) {
      boxes.add(Box(0));
      _feed = 2.4;
    }
    boxes.sort((a, b) => b.s.compareTo(a.s));
    double front = 99;
    for (final b in boxes) {
      final seg = math.min(2, b.s.floor());
      var ns = b.s + v[seg] * 0.14 * dt;
      // the next belt stands: wait at the end of this one
      if (seg < 2 && ns >= seg + 1 - 0.1 && v[seg + 1] < 0.05) ns = math.min(ns, seg + 1 - 0.1);
      ns = math.min(ns, front - 0.22);
      b.dwell = ns - b.s < 0.0005 && v[seg] > 0.05 ? b.dwell + dt : 0;
      if (b.dwell > 2.5 && !b.pressed) {
        b.pressed = true; // counted once
        bump('كراتين اتكومت');
      }
      b.s = math.max(b.s, ns);
      front = b.s;
    }
    final out = boxes.where((b) => b.s >= end).toList();
    for (final b in out) {
      boxes.remove(b);
      bump('كراتين اتغلفت');
    }
    put(io, 'B1', boxes.any((b) => b.s >= 3.0));
  }
}

/// 3-size sorter: M1 drives a belt with small, medium and large parts. A high photo
/// eye B1 at pusher Y1 sees only large parts, a middle one B2 at pusher Y2 sees medium
/// and large ones, a low one B3 at the end sees every part that reaches the small bin.
/// A pusher drives a part across the belt; the part leaves the eye's beam as soon as
/// it is pushed a little, so the pusher must be held out (off-delay timer) to finish
/// the stroke, or the part is left half-pushed on the belt.
class Sort3Plant extends Plant {
  @override
  String get key => 'sort3';
  final parts = <Box>[];
  double ext1 = 0, ext2 = 0;
  double _feed = 0.8, belt = 0;
  final _r = math.Random(7);
  int _next = 0;
  static const at1 = 0.38, at2 = 0.66, endAt = 1.0;
  static const _seq = [2, 0, 1, 1, 2, 0, 0, 2, 1, 0, 2, 1];
  @override
  void step(double dt, PlantIo io) {
    final v = math.max(0.0, io.motor('M1'));
    belt += v * 0.1 * dt;
    _feed -= dt * (v > 0.05 ? 1 : 0);
    if (_feed <= 0 && parts.where((b) => b.s < 0.14).isEmpty && parts.length < 8) {
      parts.add(Box(0, size: _seq[_next++ % _seq.length]));
      _feed = 2.8 + _r.nextDouble() * 0.6;
    }
    ext1 = (ext1 + (io.on('Y1') ? 2.6 : -2.2) * dt).clamp(0.0, 1.0).toDouble();
    ext2 = (ext2 + (io.on('Y2') ? 2.6 : -2.2) * dt).clamp(0.0, 1.0).toDouble();
    for (final b in [...parts]) {
      // a pusher plate takes the part in front of it across the belt
      for (final (at, ext) in [(at1, ext1), (at2, ext2)]) {
        if ((b.s - at).abs() < 0.05 && ext > b.y) b.y = ext;
      }
      if (b.y >= 0.97) {
        parts.remove(b);
        final into = (b.s - at1).abs() < 0.06 ? 2 : 1;
        bump(b.size == into ? (into == 2 ? 'كبيرة فُرزت' : 'متوسطة فُرزت') : 'فُرزت خطأ');
        continue;
      }
      // a part being pushed or stuck half-way does not ride on
      final pushing = b.y > 0.02 && ((b.s - at1).abs() < 0.05 && ext1 > 0.02 || (b.s - at2).abs() < 0.05 && ext2 > 0.02);
      if (!pushing) b.s = math.min(endAt + 0.1, b.s + v * 0.1 * dt);
      if (b.y > 0.02 && !b.pressed && !pushing) {
        b.pressed = true;
        bump('دُفعت نصف دفعة');
      }
    }
    final out = parts.where((b) => b.s >= endAt + 0.1).toList();
    for (final b in out) {
      parts.remove(b);
      bump(b.size == 0 && b.y < 0.02 ? 'صغيرة وصلت' : 'وصلت النهاية خطأ');
    }
    bool beam(double at, int minSize) => parts.any((b) => b.size >= minSize && b.y < 0.3 && (b.s - at).abs() < 0.035);
    put(io, 'B1', beam(at1, 2));
    put(io, 'B2', beam(at2, 1));
    put(io, 'B3', parts.any((b) => (b.s - endAt).abs() < 0.035));
  }

  @override
  void tap(double x, double y) {
    if (parts.where((b) => b.s < 0.14).isEmpty) parts.add(Box(0, size: (x * 3).floor().clamp(0, 2)));
  }
}

/// filling and packing: M1 carries products to the end of the upper belt, where they
/// fall into a carton on the lower belt (M2). B1 is a photo eye in the fall (one pulse a
/// product), B2 sees a carton in the filling place. A carton holds six products.
class Pack2Plant extends Plant {
  @override
  String get key => 'pack2';
  final items = <Box>[]; // on the upper belt; s ≥ 1 = falling (s − 1 = fall time)
  final cartons = <Box>[];
  double _feed = 0.3, belt1 = 0, belt2 = 0;
  static const fillAt = 0.28, fall = 0.45, perCarton = 6;
  @override
  void step(double dt, PlantIo io) {
    final v1 = math.max(0.0, io.motor('M1')), v2 = math.max(0.0, io.motor('M2'));
    belt1 += v1 * 0.16 * dt;
    belt2 += v2 * 0.12 * dt;
    _feed -= dt * (v1 > 0.05 ? 1 : 0);
    if (_feed <= 0 && items.where((b) => b.s < 0.16).isEmpty) {
      items.add(Box(0));
      _feed = 1.5;
    }
    // the carton magazine puts an empty carton at the start of the lower belt
    if (cartons.where((c) => c.s < 0.17).isEmpty && cartons.length < 5) cartons.add(Box(0));
    for (final b in [...items]) {
      if (b.s < 1) {
        b.s = math.min(1.0, b.s + v1 * 0.16 * dt);
        if (b.s >= 1) b.dwell = 0;
      } else {
        b.dwell += dt; // falls on its own, the belt does not hold it
        if (b.dwell >= fall) {
          items.remove(b);
          final c = cartons.where((c) => (c.s - fillAt).abs() < 0.04).firstOrNull;
          if (c == null) {
            bump('منتج سقط خارج الكرتونة');
          } else {
            c.items++;
            if (c.items > perCarton) bump('منتج زائد في الكرتونة');
          }
        }
      }
    }
    cartons.sort((a, b) => b.s.compareTo(a.s));
    double front = 99;
    for (final c in cartons) {
      c.s = math.min(front - 0.16, c.s + v2 * 0.12 * dt);
      front = c.s;
    }
    final out = cartons.where((c) => c.s >= 1.0).toList();
    for (final c in out) {
      cartons.remove(c);
      bump(c.items == perCarton ? 'كرتونة كاملة' : 'كرتونة غير مضبوطة');
    }
    // the beam crosses the fall just above the carton: the pulse comes as the product lands
    put(io, 'B1', items.any((b) => b.s >= 1 && b.dwell > fall * 0.55));
    put(io, 'B2', cartons.any((c) => (c.s - fillAt).abs() < 0.03));
  }

  @override
  void tap(double x, double y) {
    if (items.where((b) => b.s < 0.16).isEmpty) items.add(Box(0));
  }
}

/// fixed-length cutter: feed rollers (M1) push a strip under a guillotine. B1 is the
/// length stop (the strip end reached the set length), Y1 drives the knife down (spring
/// return), B2 the knife at the bottom. A cut at the stop makes a good piece.
class CutterPlant extends Plant {
  @override
  String get key => 'cutter';
  double x = 0, knife = 0; // strip out past the knife 0…1 (1 = set length) · knife 0 up … 1 down
  int pieces = 0; // pieces in the tray (for the scene)
  bool _cut = false;
  @override
  void step(double dt, PlantIo io) {
    final v = math.max(0.0, io.motor('M1'));
    final blocked = knife > 0.3; // the knife in the strip holds it
    if (!blocked) x += v * 0.22 * dt;
    if (x > 1.12) {
      x = 1.12;
      if (!_cut) {
        _cut = true;
        bump('الشريط تجاوز المصد');
      }
    }
    knife = (knife + (io.on('Y1') ? 2.2 : -1.6) * dt).clamp(0.0, 1.0).toDouble();
    if (knife >= 0.93 && x > 0.02) {
      bump(x >= 0.97 ? 'قطع بطول صحيح' : 'قطع قصيرة');
      if (x >= 0.97) pieces = (pieces + 1) % 9;
      x = 0;
      _cut = false;
    }
    put(io, 'B1', x >= 0.98);
    put(io, 'B2', knife >= 0.95);
  }
}

/// punching press with a double-acting cylinder: Y1 drives the ram down, Y2 up (both or
/// neither: it stays); B1 ram at the top, B2 at the bottom. Each bottom is one hole.
class PunchPlant extends Plant {
  @override
  String get key => 'punch';
  double z = 0;
  int holes = 0;
  @override
  void step(double dt, PlantIo io) {
    final dn = io.on('Y1'), up = io.on('Y2');
    final was = z;
    if (dn && !up) z += 1.3 * dt;
    if (up && !dn) z -= 1.6 * dt;
    z = z.clamp(0.0, 1.0).toDouble();
    if (was < 0.98 && z >= 0.98) {
      holes++;
      bump('ثقوب');
    }
    put(io, 'B1', z <= 0.02);
    put(io, 'B2', z >= 0.98);
  }

  @override
  void tap(double x, double y) => holes = 0; // a new sheet
}

/// roller shutter: M1 forward opens (up), reverse closes; B1 fully open, B2 closed,
/// B3 the safety light barrier in the doorway (a tap puts or takes a car).
class ShutterPlant extends Plant {
  @override
  String get key => 'shutter';
  double z = 0; // 0 closed … 1 open
  bool car = false;
  @override
  void step(double dt, PlantIo io) {
    final v = io.motor('M1');
    final was = z;
    z = (z + v * 0.14 * dt).clamp(0.0, 1.0).toDouble();
    if (car && z < 0.35 && was >= 0.35 && v < 0) bump('الباب نزل على السيارة');
    if (was < 0.99 && z >= 0.99) bump('مرات فتح');
    put(io, 'B1', z >= 0.99);
    put(io, 'B2', z <= 0.01);
    put(io, 'B3', car);
  }

  @override
  void tap(double x, double y) => car = !car;
}

/// a crossroads: road A lamps R1 red, Y1 yellow, G1 green; road B R2, Y2, G2 (coils on
/// the machine). Cars wait at red and cross on green.
class TrafficPlant extends Plant {
  @override
  String get key => 'traffic';
  final a = <Box>[], b = <Box>[];
  double _fa = 0.5, _fb = 1.6;
  static const stopAt = 0.38, cross = 0.62;
  @override
  void step(double dt, PlantIo io) {
    final ga = io.on('G1'), ya = io.on('Y1'), ra = io.on('R1');
    final gb = io.on('G2'), yb = io.on('Y2'), rb = io.on('R2');
    if ((ga || ya) && (gb || yb)) {
      if (t - (_danger ?? -9) > 2) bump('خطر تصادم');
      _danger = t;
    }
    if ((ga && ra) || (gb && rb)) bump('لمبتان معًا في إشارة واحدة');
    for (final (cars, go, fd) in [(a, ga, 0), (b, gb, 1)]) {
      if (fd == 0) {
        _fa -= dt;
        if (_fa <= 0 && cars.where((c) => c.s < 0.12).isEmpty) {
          cars.add(Box(0));
          _fa = 3.2;
        }
      } else {
        _fb -= dt;
        if (_fb <= 0 && cars.where((c) => c.s < 0.12).isEmpty) {
          cars.add(Box(0));
          _fb = 3.7;
        }
      }
      cars.sort((p, q) => q.s.compareTo(p.s));
      double front = 99;
      for (final c in cars) {
        var ns = c.s + 0.16 * dt;
        // red (or yellow): stop at the line, unless already in the junction
        if (!go && c.s <= stopAt && ns > stopAt) ns = stopAt;
        ns = math.min(ns, front - 0.12);
        c.s = math.max(c.s, ns);
        front = c.s;
      }
      final out = cars.where((c) => c.s >= 1).toList();
      for (final c in out) {
        cars.remove(c);
        bump('سيارات عبرت');
      }
    }
  }

  double? _danger;
}

/// chemical mixer: Y1 fills the vessel until the high level B1, M1 turns the agitator,
/// Y2 drains it down to the low level B2 (B2 = level above the low mark).
class ChemPlant extends Plant {
  @override
  String get key => 'chem';
  double level = 0, angle = 0, mixed = 0;
  @override
  void step(double dt, PlantIo io) {
    final f = io.on('Y1'), d = io.on('Y2');
    final m = io.motor('M1').abs();
    angle = (angle + m * 300 * dt) % 360;
    if (f) level += 0.09 * dt;
    if (d) level -= 0.12 * dt;
    if (level > 1.0) bump('الخزان فاض');
    level = level.clamp(0.0, 1.0).toDouble();
    if (m > 0.3 && level > 0.5) mixed += dt;
    if (d && level < 0.1 && mixed > 0) {
      bump(mixed >= 4 ? 'دفعات مخلوطة' : 'دفعات غير مخلوطة');
      mixed = 0;
    }
    if (m > 0.3 && level < 0.2) bump('الخلاط دار والخزان فارغ');
    put(io, 'B1', level >= 0.9);
    put(io, 'B2', level >= 0.08);
  }
}

/// air compressor: M1 (star-delta) drives the pump; it builds pressure only when the
/// unloader valve Y1 is off. B1 is the pressure switch: its contact opens at the cut-out
/// pressure (p ≥ 0.9) and closes again at the cut-in pressure (p ≤ 0.6).
class CompressorPlant extends Plant {
  @override
  String get key => 'comp';
  double p = 0.3, angle = 0;
  bool _cut = false;
  @override
  void step(double dt, PlantIo io) {
    final m = io.motor('M1').abs();
    angle = (angle + m * 420 * dt) % 360;
    final loaded = m > 0.6 && !io.on('Y1');
    p += ((loaded ? 0.07 : 0) - 0.018) * dt;
    if (p > 1.05) {
      p = 1.05;
      bump('صمام الأمان نفّس');
    }
    p = math.max(0.0, p);
    if (!_cut && p >= 0.9) _cut = true;
    if (_cut && p <= 0.6) _cut = false;
    if (m > 0.05 && m < 0.6 && !io.on('Y1')) bump('بدء بحمل');
    put(io, 'B1', _cut);
  }
}

/// car park: the entry barrier Y1 lifts while energised (spring down); B1 a car at the
/// entry, B2 a car leaving at the exit, B3 the barrier is up. Cars arrive by themselves
/// (a tap sends one more); one leaves now and then.
class ParkingPlant extends Plant {
  @override
  String get key => 'parking';
  double arm = 0;
  int inside = 0;
  static const places = 5;
  double _arrive = 1.0, _leave = 14;
  double entry = -1, exit = -1; // car on the entry / exit lane: 0 … 1, −1 none
  @override
  void step(double dt, PlantIo io) {
    arm = (arm + (io.on('Y1') ? 1.4 : -1.2) * dt).clamp(0.0, 1.0).toDouble();
    _arrive -= dt;
    if (_arrive <= 0 && entry < 0) {
      entry = 0;
      _arrive = 4.5;
    }
    if (entry >= 0) {
      final waitAt = 0.45;
      var ne = entry + 0.3 * dt;
      if (entry <= waitAt && ne > waitAt && arm < 0.9) ne = waitAt; // waits at the barrier
      if (entry < waitAt + 0.15 && entry > waitAt && arm < 0.3) bump('الذراع نزل على السيارة');
      entry = ne;
      if (entry >= 1) {
        entry = -1;
        if (inside >= places) {
          bump('دخلت والجراج كامل');
        } else {
          inside++;
        }
      }
    }
    _leave -= dt;
    if (_leave <= 0 && exit < 0 && inside > 0) {
      exit = 0;
      inside--;
      _leave = 11;
    }
    if (exit >= 0) {
      exit += 0.3 * dt;
      if (exit >= 1) {
        exit = -1;
        bump('سيارات خرجت');
      }
    }
    put(io, 'B1', entry >= 0.3 && entry <= 0.6);
    put(io, 'B2', exit >= 0.4 && exit <= 0.55);
    put(io, 'B3', arm >= 0.95);
  }

  @override
  void tap(double x, double y) {
    if (entry < 0) entry = 0;
  }
}

/// tunnel oven: the belt (M1) carries trays through the heated tunnel; E1 the heaters
/// (temperature rises with E1, falls without), M2 the circulation fan. B1 is the
/// thermostat: closed while the tunnel is at baking temperature.
class TunnelPlant extends Plant {
  @override
  String get key => 'tunnel';
  final trays = <Box>[];
  double temp = 0, angle = 0, _feed = 0.5;
  bool _ok = false;
  @override
  void step(double dt, PlantIo io) {
    final v = math.max(0.0, io.motor('M1')), fan = io.motor('M2').abs();
    angle = (angle + fan * 400 * dt) % 360;
    final e = io.on('E1');
    temp += ((e ? (fan > 0.3 ? 0.11 : 0.06) : 0) - 0.025 * temp) * dt;
    if (e && fan < 0.3 && temp > 0.75) bump('سخانات بلا مروحة');
    temp = temp.clamp(0.0, 1.2).toDouble();
    if (!_ok && temp >= 0.8) _ok = true;
    if (_ok && temp < 0.7) _ok = false;
    _feed -= dt * (v > 0.05 ? 1 : 0);
    if (_feed <= 0 && trays.where((b) => b.s < 0.14).isEmpty) {
      trays.add(Box(0));
      _feed = 3.4;
    }
    for (final b in trays) {
      b.s += v * 0.06 * dt;
      if (b.s > 0.25 && b.s < 0.8) b.fill += (temp >= 0.7 ? 1 : 0) * dt; // time baked hot
    }
    final out = trays.where((b) => b.s >= 1).toList();
    for (final b in out) {
      trays.remove(b);
      bump(b.fill >= 6 ? 'صواني ناضجة' : 'صواني غير ناضجة');
    }
    put(io, 'B1', _ok);
  }
}

/// three-station bottle line: the belt (M1) moves the bottles one pitch at a time;
/// B1 sees a bottle lined up at the stations. Y1 fills, Y2 presses the cap, Y3 labels:
/// each station works on the bottle in front of it while the belt stands.
class Bottle3Plant extends Plant {
  @override
  String get key => 'bottle3';
  final bottles = <Box>[]; // s in pitches: stations at 1, 2, 3; out at 4.5
  double head = 0;
  final done = <int, int>{}; // bottle id → stations done (bit 1 fill · 2 cap · 4 label)
  static const pitch = 1.0;
  @override
  void step(double dt, PlantIo io) {
    final v = math.max(0.0, io.motor('M1'));
    // the infeed star puts the next bottle exactly one pitch behind the last one
    if (bottles.isEmpty) {
      bottles.add(Box(0));
    } else {
      final last = bottles.map((b) => b.s).reduce(math.min);
      if (last >= pitch) bottles.add(Box(last - pitch));
    }
    for (final b in bottles) {
      b.s += v * 0.35 * dt;
    }
    final y = [io.on('Y1'), io.on('Y2'), io.on('Y3')];
    head = (head + ((y[1]) ? 3 : -3) * dt).clamp(0.0, 1.0).toDouble();
    for (var k = 0; k < 3; k++) {
      final at = bottles.where((b) => (b.s - (k + 1)).abs() < 0.06).firstOrNull;
      if (!y[k]) continue;
      if (at == null) {
        if (k == 0) bump('محطة التعبئة عملت بلا زجاجة');
        continue;
      }
      if (v > 0.05) bump('محطة عملت والسير يتحرك');
      if (k == 0) {
        at.fill = math.min(1.0, at.fill + 0.6 * dt);
        if (at.fill >= 1) done[at.id] = (done[at.id] ?? 0) | 1;
      } else {
        at.dwell += dt;
        if (at.dwell > 0.5) done[at.id] = (done[at.id] ?? 0) | (k == 1 ? 2 : 4);
      }
    }
    for (final b in bottles) {
      if (!y[1] && !y[2]) b.dwell = 0;
    }
    final out = bottles.where((b) => b.s >= 4.5).toList();
    for (final b in out) {
      bottles.remove(b);
      bump((done.remove(b.id) ?? 0) == 7 ? 'زجاجات جاهزة' : 'زجاجات ناقصة');
    }
    // the eye looks at station 1: a bottle there means every station has one lined up
    put(io, 'B1', bottles.any((b) => (b.s - 1).abs() < 0.04));
  }
}

/// inclined belt with a jam watch: M1 drives the belt; B1 is a sensor on the tail
/// pulley that pulses as it turns. A tap jams (or frees) the belt: the motor runs but
/// the pulley stands. P1 is the siren on the machine.
class InclinePlant extends Plant {
  @override
  String get key => 'incline';
  final sacks = <Box>[];
  double angle = 0, _feed = 0.5;
  bool jam = false;
  double _stuck = 0;
  @override
  void step(double dt, PlantIo io) {
    final v = math.max(0.0, io.motor('M1'));
    final moving = jam ? 0.0 : v;
    angle = (angle + moving * 240 * dt) % 360;
    if (jam && v > 0.3) {
      _stuck += dt;
      if (_stuck > 6) {
        bump('الموتور احترق من الانحشار');
        _stuck = -999;
      }
    }
    _feed -= dt * (moving > 0.05 ? 1 : 0);
    if (_feed <= 0 && sacks.where((b) => b.s < 0.15).isEmpty) {
      sacks.add(Box(0));
      _feed = 2.6;
    }
    for (final b in sacks) {
      b.s += moving * 0.12 * dt;
    }
    final out = sacks.where((b) => b.s >= 1).toList();
    for (final b in out) {
      sacks.remove(b);
      bump('أجولة صعدت');
    }
    // a cam with two lobes on the pulley: on for half a turn in every half turn
    put(io, 'B1', (angle % 180) < 90);
  }

  @override
  void tap(double x, double y) {
    jam = !jam;
    if (!jam) _stuck = 0;
  }
}

// ----------------------------------------------------------------- lines 28–34
// Positions of these machines are in metres along their Blender model (v2/models/machines.py).

/// a part on one of the newer lines: position x (m), size 0 small · 1 medium · 2 large
class LinePart {
  static int _ids = 0;
  final int id = ++_ids;
  double x;
  final int size;
  double done = 0; // painted / heated / sealed 0…1
  int n = 0; // items in a carton
  double dwell = 0;
  LinePart(this.x, {this.size = 0});
}

/// drilling station: Y1 clamps the part (B1 clamped), Y2 feeds the head down (B2 down,
/// B3 up) with the spindle M1 turning; B4 sees the part
class DrillPlant extends Plant {
  @override
  String get key => 'drill';
  double clamp = 0, z = 0, angle = 0, _wait = 0;
  bool part = true, drilled = false;
  @override
  void step(double dt, PlantIo io) {
    final spin = io.motor('M1').abs();
    angle = (angle + spin * 300 * dt) % 360;
    clamp = (clamp + (io.on('Y1') && part ? 3.0 : -3.0) * dt).clamp(0.0, 1.0).toDouble();
    final wz = z;
    z = (z + (io.on('Y2') ? 0.5 : -0.8) * dt).clamp(0.0, 1.0).toDouble();
    if (part && !drilled && z >= 0.97 && wz < 0.97) {
      if (spin < 0.5) {
        bump('نزول من غير لف');
      } else if (clamp < 0.95) {
        bump('القطعة اتحركت');
      } else {
        drilled = true;
        bump('قطع اتخرمت');
      }
    }
    // the drilled part is taken out once the head is up and the vise open; a new one comes
    if (part && drilled && z <= 0.03 && clamp <= 0.05 || !part) {
      _wait += dt;
      if (_wait > 1.5) {
        _wait = 0;
        if (part) {
          part = false;
        } else {
          part = true;
          drilled = false;
        }
      }
    } else {
      _wait = 0;
    }
    put(io, 'B1', clamp >= 0.95);
    put(io, 'B2', z >= 0.97);
    put(io, 'B3', z <= 0.03);
    put(io, 'B4', part);
  }

  @override
  void tap(double x, double y) {
    if (!part) {
      part = true;
      drilled = false;
    }
  }
}

/// paint booth on a belt: M1 belt, M2 exhaust fan, Y1 spray gun, B1 the part at the gun
class PaintPlant extends Plant {
  @override
  String get key => 'paint';
  final parts = <LinePart>[];
  double angle = 0, _feed = 0.3, _gunIdle = 0;
  static const x0 = 0.4, gun = 1.8, end = 3.5, speed = 0.3;
  @override
  void step(double dt, PlantIo io) {
    final v = math.max(0.0, io.motor('M1')), fan = io.motor('M2').abs();
    angle = (angle + fan * 200 * dt) % 360;
    _feed -= dt * (v > 0.05 ? 1 : 0);
    if (_feed <= 0 && parts.where((p) => p.x < x0 + 0.6).isEmpty) {
      parts.add(LinePart(x0));
      _feed = 3.0;
    }
    for (final p in parts) {
      p.x += v * speed * dt;
    }
    final spray = io.on('Y1');
    final at = parts.where((p) => (p.x - gun).abs() < 0.06).toList();
    if (spray) {
      for (final p in at) {
        p.done = math.min(1.0, p.done + dt / 2.0);
      }
      _gunIdle = at.isEmpty ? _gunIdle + dt : 0;
      if (_gunIdle > 1.5) {
        _gunIdle = 0;
        bump('دهان ضايع');
      }
      if (fan < 0.3) bump('رش من غير شفط');
    }
    final out = parts.where((p) => p.x >= end).toList();
    for (final p in out) {
      parts.remove(p);
      bump(p.done >= 0.95 ? 'قطع اتدهنت' : 'قطع ناقصة دهان');
    }
    put(io, 'B1', at.isNotEmpty);
  }

  @override
  void tap(double x, double y) {
    if (parts.where((p) => p.x < x0 + 0.5).isEmpty) parts.add(LinePart(x0));
  }
}

/// car wash gantry: M1 drives it forward (+) over the car and back, M2 turns the
/// brushes, Y1 water, Y2 air; B1 home, B2 end of the rails
class CarWashPlant extends Plant {
  @override
  String get key => 'carwash';
  double x = 0, angle = 0;
  bool _washed = false;
  @override
  void step(double dt, PlantIo io) {
    final v = io.motor('M1');
    angle = (angle + io.motor('M2').abs() * 240 * dt) % 360;
    x = (x + v * 0.1 * dt).clamp(0.0, 1.0).toDouble();
    if (x >= 0.98 && io.on('Y1')) _washed = true;
    if (x <= 0.02 && _washed && v < 0) {
      _washed = false;
      bump('عربيات اتغسلت');
    }
    put(io, 'B1', x <= 0.02);
    put(io, 'B2', x >= 0.98);
  }
}

/// grain intake: belt M1 brings grain to the bucket elevator M2 that fills the silo;
/// B1 silo full (on at 90 %, off again under 85 %); the factory draws from the silo
class SiloPlant extends Plant {
  @override
  String get key => 'silo';
  double level = 0.5, belt = 0, chain = 0, _ton = 0, _choke = 0;
  bool _full = false;
  @override
  void step(double dt, PlantIo io) {
    final m1 = math.max(0.0, io.motor('M1')), m2 = io.motor('M2').abs();
    belt += m1 * 0.3 * dt;
    chain += m2 * 0.6 * dt;
    final into = m1 > 0.5 && m2 > 0.5 ? 0.04 : 0.0;
    level = (level + (into - 0.01) * dt).clamp(0.0, 1.0).toDouble();
    _ton += into * dt;
    if (_ton >= 0.1) {
      _ton = 0;
      bump('طن غلة');
    }
    _choke = m1 > 0.5 && m2 < 0.3 ? _choke + dt : 0;
    if (_choke > 1.5) {
      _choke = 0;
      bump('الغلة اتكومت عند الكوز');
    }
    if (_full ? level < 0.85 : level >= 0.9) _full = !_full;
    put(io, 'B1', _full);
  }
}

/// bag sealer on a belt: M1 belt, B1 bag under the jaws, Y1 closes the jaws (B2 closed),
/// Y2 heats the sealing bar
class SealPlant extends Plant {
  @override
  String get key => 'seal';
  final bags = <LinePart>[];
  double z = 0, heat = 0, _feed = 0.3;
  static const x0 = 0.4, jaw = 1.8, end = 3.3, speed = 0.3;
  @override
  void step(double dt, PlantIo io) {
    final v = math.max(0.0, io.motor('M1'));
    _feed -= dt * (v > 0.05 ? 1 : 0);
    if (_feed <= 0 && bags.where((p) => p.x < x0 + 0.6).isEmpty) {
      bags.add(LinePart(x0));
      _feed = 3.0;
    }
    if (z < 0.1) {
      for (final p in bags) {
        p.x += v * speed * dt;
      }
    } else if (v > 0.05) {
      bump('السير شد الكيس والفك مقفول');
    }
    z = (z + (io.on('Y1') ? 2.0 : -2.0) * dt).clamp(0.0, 1.0).toDouble();
    final hot = io.on('Y2');
    heat = (heat + (hot ? 2.0 : -1.0) * dt).clamp(0.0, 1.0).toDouble();
    final at = bags.where((p) => (p.x - jaw).abs() < 0.05).toList();
    if (hot && z >= 0.97) {
      for (final p in at) {
        p.done += dt / 1.5;
        if (p.done > 2.5) {
          p.done = -99; // burnt, counted once
          bump('كيس اتحرق');
        }
      }
    }
    final out = bags.where((p) => p.x >= end).toList();
    for (final p in out) {
      bags.remove(p);
      bump(p.done >= 1 ? 'أكياس اتقفلت' : 'أكياس مفتوحة');
    }
    put(io, 'B1', at.isNotEmpty);
    put(io, 'B2', z >= 0.97);
  }

  @override
  void tap(double x, double y) {
    if (bags.where((p) => p.x < x0 + 0.5).isEmpty) bags.add(LinePart(x0));
  }
}

/// a machine of lib/sim/plant.dart for the panel lab (the schematic machines and the
/// production-line machines that only run in the lab)
Plant? makeLabPlant(String? k) => switch (k) {
      'belt' => BeltPlant(),
      'fan' => FanPlant(),
      'crusher' => CrusherPlant(),
      'crane' => CranePlant(),
      'oven' => OvenPlant(),
      'mixer' => MixerPlant(),
      'tank2' => Tank2Plant(),
      'washer' => WasherPlant(),
      'hpress' => HPressPlant(),
      'line3' => Line3Plant(),
      'sort3' => Sort3Plant(),
      'pack2' => Pack2Plant(),
      'cutter' => CutterPlant(),
      'punch' => PunchPlant(),
      'shutter' => ShutterPlant(),
      'traffic' => TrafficPlant(),
      'chem' => ChemPlant(),
      'comp' => CompressorPlant(),
      'parking' => ParkingPlant(),
      'tunnel' => TunnelPlant(),
      'bottle3' => Bottle3Plant(),
      'incline' => InclinePlant(),
      'drill' => DrillPlant(),
      'paint' => PaintPlant(),
      'carwash' => CarWashPlant(),
      'silo' => SiloPlant(),
      'seal' => SealPlant(),
      _ => plantByKey(k)?.make(),
    };

PlantDef? plantByKey(String? k) {
  for (final p in kPlants) {
    if (p.key == k) return p;
  }
  return null;
}
