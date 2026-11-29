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
      if (b.s >= endAt) b.dwell += dt;
    }
    // a worker takes a box off the roller table
    final taken = boxes.where((b) => b.dwell > 2.0).toList();
    for (final b in taken) {
      boxes.remove(b);
      bump('كراتين اتنقلت');
    }
    put(io, 'B1', boxes.any((b) => b.s >= endAt - 0.04));
  }

  @override
  void tap(double x, double y) {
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
      _ => plantByKey(k)?.make(),
    };

PlantDef? plantByKey(String? k) {
  for (final p in kPlants) {
    if (p.key == k) return p;
  }
  return null;
}
