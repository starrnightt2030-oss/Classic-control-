// Panel Lab parts: which sprite, which engine device, how its printed terminals map to
// engine terminals, and how it mounts.
import 'dart:convert';

import 'dart:math' as math;
import 'dart:ui' show Size;

import 'package:flutter/services.dart';

import '../sim/engine.dart' show machCoils, machSwitches;

class SpriteInfo {
  final String name;
  final double wMm, hMm; // physical size
  final double ppm;
  final Map<String, (double, double)> terms; // sprite terminal → mm from top-left
  const SpriteInfo(this.name, this.wMm, this.hMm, this.ppm, this.terms);
  String get asset => 'assets/panel/$name.webp';
}

class Sprites {
  static final Map<String, SpriteInfo> _m = {};
  static bool loaded = false;

  static Future<void> load() async {
    if (loaded) return;
    final raw = jsonDecode(await rootBundle.loadString('assets/panel/panel_sprites.json')) as Map<String, dynamic>;
    final ppm = (raw['_ppm'] as num).toDouble();
    raw.forEach((k, v) {
      if (k.startsWith('_')) return;
      final m = v as Map<String, dynamic>;
      final t = <String, (double, double)>{};
      (m['terms'] as Map<String, dynamic>).forEach((n, p) {
        final l = p as List;
        t[n] = ((l[0] as num) / ppm, (l[1] as num) / ppm);
      });
      _m[k] = SpriteInfo(k, (m['w'] as num) / ppm, (m['h'] as num) / ppm, ppm, t);
    });
    // the stand-alone overload on its own DIN base: the overload's sprite with an input
    // terminal row (1/L1 3/L2 5/L3) where its copper fingers were (drawn by the lab)
    final ol = _m['overload'];
    if (ol != null) {
      const top = OverloadBase.rowH, cut = OverloadBase.body; // px of the source sprite
      final dy = (top - cut) / ppm;
      final t = {for (final e in ol.terms.entries) e.key: (e.value.$1, e.value.$2 + dy)};
      final rowY = (OverloadBase.rowTermY) / ppm;
      for (final (k, src) in const [('1_L1', '2_T1'), ('3_L2', '4_T2'), ('5_L3', '6_T3')]) {
        final s = ol.terms[src];
        if (s != null) t[k] = (s.$1, rowY);
      }
      _m['overload_base'] = SpriteInfo('overload', ol.wMm, ol.hMm + dy, ppm, t);
    }
    loaded = true;
  }

  static SpriteInfo? of(String name) => _m[name];
}

/// how the stand-alone overload is cut from the overload sprite (source pixels): the
/// output terminal row y0..y1 is drawn again on top as the input row, and the body from
/// [body] down (under the copper fingers) follows it
class OverloadBase {
  static const y0 = 424.0, y1 = 587.0, body = 180.0, srcW = 384.0, srcH = 632.0;
  static const rowH = y1 - y0;
  static const rowTermY = 500.0 - y0;
}

enum Mount { din, free }

class LabPartDef {
  final String key, nameAr, category, sprite, engine, prefix;
  final Map<String, String> terms; // sprite terminal → engine terminal (others are hidden)
  final Map<String, Object?> params;
  final Mount mount;
  final String? attachTo; // engine type it clips onto (aux block / overload on a contactor)
  /// extra terminals not in the sprite: engine terminal → mm (motor plate)
  final Map<String, (double, double)> extraTerms;

  /// door device seen face-on: [left terminal, right terminal] on lugs beside it
  final List<String> side;
  const LabPartDef({
    required this.key,
    required this.nameAr,
    required this.category,
    required this.sprite,
    required this.engine,
    required this.prefix,
    this.terms = const {},
    this.params = const {},
    this.mount = Mount.din,
    this.attachTo,
    this.extraTerms = const {},
    this.side = const [],
  });

  String? get machine => engine == 'mach' ? params['kind'] as String? : null;

  /// part frame in mm
  Size get frame {
    final m = machine;
    if (m != null) return MachineGeo.size(m);
    final i = info;
    if (i == null) return const Size(40, 60);
    if (side.isNotEmpty) return Size(i.wMm + 2 * kLug, math.max(i.hMm, 24));
    return Size(i.wMm, i.hMm);
  }

  SpriteInfo? get info => Sprites.of(sprite);

  /// engine terminal → position in mm relative to the part's top-left
  Map<String, (double, double)> termPos() {
    final i = info;
    final out = <String, (double, double)>{};
    final m = machine;
    if (m != null) return MachineGeo.terms(m);
    if (side.isNotEmpty) {
      final f = frame;
      return {side[0]: (kLug * 0.48, f.height / 2), side[1]: (f.width - kLug * 0.48, f.height / 2)};
    }
    if (i != null) {
      terms.forEach((s, e) {
        final p = i.terms[s];
        if (p != null) out[e] = p;
      });
    }
    out.addAll(extraTerms);
    return out;
  }

  /// the label printed next to a terminal (the sprite name, without model suffixes)
  String printed(String engineTerm) {
    for (final e in terms.entries) {
      if (e.value == engineTerm) return e.key.split('_').first.replaceAll('NO', '').replaceAll('NC', '');
    }
    return engineTerm;
  }
}

class LabCategory {
  final String nameAr;
  final int color;
  final List<String> parts;
  const LabCategory(this.nameAr, this.color, this.parts);
}

const kLabCategories = [
  LabCategory('التغذية', 0xFF35E08A, ['supply', 'supply_iso', 'supply1', 'trafo', 'psu']),
  LabCategory('الحماية', 0xFFFF5A64, ['mcb1', 'mcb2', 'mcb3', 'mcb4', 'mpcb', 'rccb', 'fuse']),
  LabCategory('الكونتاكتورات', 0xFF4FD8FF, ['kc', 'kc_rev', 'aux', 'ptimer', 'ol', 'ol_free']),
  LabCategory('المرحلات والمؤقتات', 0xFF3D8BFF, ['relay', 'timer', 'counter', 'tsd', 'phr']),
  LabCategory('الضواغط والإشارة', 0xFFB07CFF, ['pb_green', 'pb_red', 'pb_black', 'estop', 'selector', 'lamp_green', 'lamp_red', 'lamp_amber', 'siren']),
  LabCategory('القياس والبيان', 0xFF35E08A, ['voltmeter', 'ammeter', 'kwh', 'tower']),
  LabCategory('المحركات', 0xFFC9A27E, ['motor', 'motor_d', 'motor_s', 'motor1']),
  LabCategory('الآلات والحساسات', 0xFF4FD8FF, ['mach_belt', 'mach_fan', 'mach_gate', 'mach_crusher', 'mach_crane', 'mach_oven', 'mach_mixer', 'mach_tank2', 'mach_washer', 'mach_hpress', 'mach_line3', 'mach_sort3', 'mach_pack2', 'mach_cutter', 'mach_punch', 'mach_shutter', 'mach_traffic', 'mach_chem', 'mach_comp', 'mach_parking', 'mach_tunnel', 'mach_bottle3', 'mach_incline', 'mach_drill', 'mach_paint', 'mach_carwash', 'mach_silo', 'mach_seal', 'mach_cart', 'mach_hoist', 'mach_lift', 'mach_tank', 'mach_sort', 'mach_press', 'mach_fill', 'limit']),
  LabCategory('التمديدات', 0xFFF5B83D, ['tb', 'din_rail', 'duct']),
];

const _contactorTerms = {
  '1_L1': '1', '2_T1': '2', '3_L2': '3', '4_T2': '4', '5_L3': '5', '6_T3': '6', '13NO': '13', '14NO': '14', 'A1': 'A1', 'A2': 'A2'
};

final Map<String, LabPartDef> kLabParts = {
  for (final d in <LabPartDef>[
    const LabPartDef(
        key: 'supply', nameAr: 'تغذية الشبكة 400/230 فولت', category: 'التغذية', sprite: 'terminal_strip', engine: 'sup', prefix: 'X0',
        terms: {'L1_2': 'L1', 'L2_2': 'L2', 'L3_2': 'L3', 'N_2': 'N', 'PE_2': 'PE'}),
    const LabPartDef(
        key: 'supply_iso', nameAr: 'تغذية بمفتاح عزل رئيسي (يُدار باليد)', category: 'التغذية', sprite: 'main_isolator', engine: 'sup', prefix: 'X0',
        params: {'sw': true}, mount: Mount.free,
        extraTerms: {'L1': (8.0, 63.0), 'L2': (21.0, 63.0), 'L3': (34.0, 63.0), 'N': (48.0, 63.0), 'PE': (61.0, 63.0)}),
    const LabPartDef(
        key: 'supply1', nameAr: 'تغذية أحادية الطور 230 فولت (L N PE)', category: 'التغذية', sprite: 'terminal_strip', engine: 'sup', prefix: 'X0',
        terms: {'L1_2': 'L1', 'N_2': 'N', 'PE_2': 'PE'}, params: {'ph': 1}),
    const LabPartDef(
        key: 'trafo', nameAr: 'محوّل تحكم', category: 'التغذية', sprite: 'control_transformer', engine: 'trafo', prefix: 'T',
        terms: {'P0': 'P0', 'P220': 'P220', 'P380': 'P380', 'S0': 'S0', 'S24': 'S24', 'S48': 'S48'}, mount: Mount.free),
    const LabPartDef(
        key: 'psu', nameAr: 'مزوّد قدرة 24 فولت مستمر', category: 'التغذية', sprite: 'power_supply_24v', engine: 'psu', prefix: 'G',
        terms: {'L': 'L', 'N': 'N', 'PE': 'PE', '+V': 'P', '+V.001': 'P2', '-V': 'M', '-V.001': 'M2'}),
    const LabPartDef(key: 'mcb1', nameAr: 'قاطع MCB قطب واحد', category: 'الحماية', sprite: 'mcb_1p', engine: 'mcb1', prefix: 'F', terms: {'1': '1', '2': '2'}),
    const LabPartDef(
        key: 'mcb2', nameAr: 'قاطع MCB قطبان', category: 'الحماية', sprite: 'mcb_2p', engine: 'mcb2', prefix: 'F', terms: {'1': '1', '2': '2', '3': '3', '4': '4'}),
    const LabPartDef(
        key: 'mcb3', nameAr: 'قاطع MCB ثلاثة أقطاب', category: 'الحماية', sprite: 'mcb_3p', engine: 'mcb3', prefix: 'Q',
        terms: {'1': '1', '2': '2', '3': '3', '4': '4', '5': '5', '6': '6'}),
    const LabPartDef(
        key: 'mcb4', nameAr: 'قاطع MCB أربعة أقطاب', category: 'الحماية', sprite: 'mcb_4p', engine: 'mcb4', prefix: 'Q',
        terms: {'1': '1', '2': '2', '3': '3', '4': '4', '5': '5', '6': '6', '7': '7', '8': '8'}),
    const LabPartDef(
        key: 'mpcb', nameAr: 'قاطع حماية المحرك MPCB', category: 'الحماية', sprite: 'mpcb', engine: 'mpcb', prefix: 'Q',
        terms: {'1_L1': '1', '2_T1': '2', '3_L2': '3', '4_T2': '4', '5_L3': '5', '6_T3': '6'}, params: {'set': 8.5}),
    const LabPartDef(
        key: 'rccb', nameAr: 'قاطع التسرب الأرضي RCCB', category: 'الحماية', sprite: 'rccb', engine: 'rccb', prefix: 'Q',
        terms: {'1': '1', '2': '2', 'N': 'N', 'N2': 'N2'}),
    const LabPartDef(key: 'fuse', nameAr: 'حامل مصهر', category: 'الحماية', sprite: 'fuse_holder', engine: 'fuse', prefix: 'F', terms: {'1': '1', '2': '2'}),
    const LabPartDef(
        key: 'kc', nameAr: 'كونتاكتور', category: 'الكونتاكتورات', sprite: 'contactor', engine: 'kc', prefix: 'K', terms: _contactorTerms, params: {'coilV': 220.0}),
    const LabPartDef(
        key: 'kc_rev', nameAr: 'كونتاكتور عاكس: كونتاكتوران بينهما منع تداخل ميكانيكي', category: 'الكونتاكتورات', sprite: 'contactor', engine: 'kc', prefix: 'K',
        terms: _contactorTerms, params: {'coilV': 220.0}),
    const LabPartDef(
        key: 'aux', nameAr: 'بلوك نقاط مساعدة', category: 'الكونتاكتورات', sprite: 'aux_block', engine: 'aux', prefix: 'K',
        terms: {'53': '53', '54': '54', '61': '61', '62': '62', '71': '71', '72': '72', '83': '83', '84': '84'}, attachTo: 'kc'),
    const LabPartDef(
        key: 'ol', nameAr: 'أوفرلود يُركَّب على الكونتاكتور (خرج فقط)', category: 'الكونتاكتورات', sprite: 'overload', engine: 'ol', prefix: 'F',
        terms: {'2_T1': '2', '4_T2': '4', '6_T3': '6', '95': '95', '96': '96', '97': '97', '98': '98'}, params: {'set': 8.5}, attachTo: 'kc'),
    const LabPartDef(
        key: 'ol_free', nameAr: 'أوفرلود مستقل بقاعدة (دخل 1-3-5 وخرج 2-4-6)', category: 'الكونتاكتورات', sprite: 'overload_base', engine: 'ol', prefix: 'F',
        terms: {'1_L1': '1', '3_L2': '3', '5_L3': '5', '2_T1': '2', '4_T2': '4', '6_T3': '6', '95': '95', '96': '96', '97': '97', '98': '98'},
        params: {'set': 8.5}),
    const LabPartDef(
        key: 'relay', nameAr: 'مرحّل مساعد بقاعدته', category: 'المرحلات والمؤقتات', sprite: 'relay_my4', engine: 'relay', prefix: 'KA',
        terms: {'13': 'A1', '14': 'A2', '9': '11', '1': '12', '5': '14', '10': '21', '2': '22', '6': '24'}, params: {'coilV': 220.0}),
    const LabPartDef(
        key: 'timer', nameAr: 'مؤقت إلكتروني', category: 'المرحلات والمؤقتات', sprite: 'timer_din', engine: 'timer', prefix: 'KT',
        terms: {'A1': 'A1', 'A2': 'A2', '15': '15', '16': '16', '18': '18'}, params: {'mode': 'on', 'T': 5.0}),
    const LabPartDef(
        key: 'counter', nameAr: 'عداد نبضات (عدّ A1، تنازلي D، تصفير R)', category: 'المرحلات والمؤقتات', sprite: 'timer_din', engine: 'counter', prefix: 'KC',
        terms: {'A1': 'A1', 'A3': 'R', 'A2': 'A2', '15': '15', '16': '16', '18': '18'}, params: {'N': 6}, extraTerms: {'D': (10.2, 4.5)}),
    const LabPartDef(
        key: 'tsd', nameAr: 'مؤقت ستار دلتا', category: 'المرحلات والمؤقتات', sprite: 'timer_star_delta', engine: 'tsd', prefix: 'KT',
        terms: {'A1': 'A1', 'A2': 'A2', '17': '17', '18': '18', '28': '28'}, params: {'T': 5.0}),
    const LabPartDef(
        key: 'phr', nameAr: 'مرحّل مراقبة الأطوار', category: 'المرحلات والمؤقتات', sprite: 'phase_relay', engine: 'phr', prefix: 'KF',
        terms: {'L1': 'L1', 'L2': 'L2', 'L3': 'L3', '11': '11', '12': '12', '14': '14'}),
    const LabPartDef(
        key: 'pb_green', nameAr: 'ضاغط تشغيل NO', category: 'الضواغط والإشارة', sprite: 'pb_green_metal_face', engine: 'pb_no', prefix: 'S',
        side: ['13', '14'], params: {'col': 'g'}, mount: Mount.free),
    const LabPartDef(
        key: 'pb_black', nameAr: 'ضاغط NO (أمر إضافي)', category: 'الضواغط والإشارة', sprite: 'pb_green_metal_face', engine: 'pb_no', prefix: 'S',
        side: ['13', '14'], params: {'col': 'k'}, mount: Mount.free),
    const LabPartDef(
        key: 'pb_red', nameAr: 'ضاغط إيقاف NC', category: 'الضواغط والإشارة', sprite: 'pb_red_plastic_face', engine: 'pb_nc', prefix: 'S',
        side: ['11', '12'], params: {'col': 'r'}, mount: Mount.free),
    const LabPartDef(
        key: 'estop', nameAr: 'مفتاح طوارئ', category: 'الضواغط والإشارة', sprite: 'estop_face', engine: 'estop', prefix: 'S',
        side: ['11', '12'], mount: Mount.free),
    const LabPartDef(
        key: 'selector', nameAr: 'مفتاح اختيار 0-1', category: 'الضواغط والإشارة', sprite: 'selector_face', engine: 'sel', prefix: 'S',
        side: ['13', '14'], mount: Mount.free),
    const LabPartDef(
        key: 'lamp_green', nameAr: 'لمبة بيان خضراء', category: 'الضواغط والإشارة', sprite: 'lamp_green_face', engine: 'lamp', prefix: 'H',
        side: ['X1', 'X2'], params: {'col': 'g', 'V': 220.0}, mount: Mount.free),
    const LabPartDef(
        key: 'lamp_red', nameAr: 'لمبة بيان حمراء', category: 'الضواغط والإشارة', sprite: 'lamp_red_face', engine: 'lamp', prefix: 'H',
        side: ['X1', 'X2'], params: {'col': 'r', 'V': 220.0}, mount: Mount.free),
    const LabPartDef(
        key: 'lamp_amber', nameAr: 'لمبة بيان صفراء', category: 'الضواغط والإشارة', sprite: 'lamp_amber_face', engine: 'lamp', prefix: 'H',
        side: ['X1', 'X2'], params: {'col': 'y', 'V': 220.0}, mount: Mount.free),
    const LabPartDef(
        key: 'siren', nameAr: 'سرينة إنذار 230 فولت', category: 'الضواغط والإشارة', sprite: 'siren', engine: 'lamp', prefix: 'H',
        side: ['X1', 'X2'], params: {'V': 220.0, 'snd': 'siren', 'col': 'r'}, mount: Mount.free),
    LabPartDef(
        key: 'motor', nameAr: 'محرك 3 أطوار بستة أطراف (اربط نجمة أو دلتا بنفسك)', category: 'المحركات', sprite: 'motor', engine: 'motor', prefix: 'M',
        params: const {'links': 'none', 'In': 8.5}, mount: Mount.free, extraTerms: MotorPlate.terms()),
    LabPartDef(
        key: 'motor_d', nameAr: 'محرك 3 أطوار بقناطر دلتا جاهزة', category: 'المحركات', sprite: 'motor', engine: 'motor', prefix: 'M',
        params: const {'links': 'delta', 'In': 8.5}, mount: Mount.free, extraTerms: MotorPlate.terms()),
    LabPartDef(
        key: 'motor_s', nameAr: 'محرك 3 أطوار بقناطر نجمة جاهزة', category: 'المحركات', sprite: 'motor', engine: 'motor', prefix: 'M',
        params: const {'links': 'star', 'In': 5.0}, mount: Mount.free, extraTerms: MotorPlate.terms()),
    LabPartDef(
        key: 'motor1', nameAr: 'محرك أحادي الطور بمكثف', category: 'المحركات', sprite: 'motor', engine: 'motor1', prefix: 'M',
        params: const {'In': 4.0}, mount: Mount.free, extraTerms: MotorPlate.terms1()),
    const LabPartDef(
        key: 'mach_cart', nameAr: 'عربة على قضيب بمفتاحي نهاية شوط', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'cart'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_hoist', nameAr: 'ونش كهربائي (رفع وإنزال)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'hoist'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_lift', nameAr: 'مصعد بثلاثة أدوار', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'lift'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_tank', nameAr: 'خزان بطلمبة وعوّامتين', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'tank'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_sort', nameAr: 'سير فرز المعادن (4 حساسات وصمام بستم)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'sort'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_press', nameAr: 'مكبس نيوماتيك (3 حساسات وصمام)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'press'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_fill', nameAr: 'خط تعبئة زجاجات (حساسين وصمام تعبئة)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'fill'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_belt', nameAr: 'سير نقل كراتين (فوتوسل في الآخر)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'belt'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_fan', nameAr: 'مروحة شفط في حيطة المصنع', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'fan'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_gate', nameAr: 'بوابة مصنع منزلقة بمفتاحي نهاية شوط', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'gate'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_crusher', nameAr: 'كسارة حجارة بحدّافة (نجمة دلتا)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'crusher'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_crane', nameAr: 'ونش علوي: رفع وعربة وكوبري (6 نهايات شوط)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'crane'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_oven', nameAr: 'فرن تجفيف بسخانات وثرموستات ومروحة', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'oven'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_mixer', nameAr: 'خلاط عجين بحساس غطا', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'mixer'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_tank2', nameAr: 'خزان بطلمبتين (عوّامة واطية وعالية)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'tank2'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_washer', nameAr: 'غسالة صناعية (غسيل وشطف وتنشيف)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'washer'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_hpress', nameAr: 'مكبس هيدروليك بطلمبة وصمامين', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'hpress'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_line3', nameAr: 'خط 3 سيور متتالية (فوتوسل في الآخر)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'line3'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_sort3', nameAr: 'سير فرز 3 مقاسات (3 فوتوسل وبستمين)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'sort3'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_pack2', nameAr: 'سيرا تعبئة وتغليف (فوتوسل عدّ وفوتوسل كرتونة)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'pack2'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_cutter', nameAr: 'ماكينة قص أطوال ثابتة (مصد طول وسكين نيوماتيك)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'cutter'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_punch', nameAr: 'مكبس تخريم ببستم مزدوج الفعل', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'punch'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_shutter', nameAr: 'باب رول بمفتاحي حد وخلية أمان', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'shutter'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_traffic', nameAr: 'تقاطع بإشارتي مرور (6 لمبات)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'traffic'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_chem', nameAr: 'خزان خلط كيماويات (ملء وخلط وتفريغ)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'chem'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_comp', nameAr: 'ضاغط هواء بمفتاح ضغط وصمام تفريغ', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'comp'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_parking', nameAr: 'مدخل جراج بذراع وخليتين', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'parking'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_tunnel', nameAr: 'فرن نفقي بسير وترموستات ومروحة', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'tunnel'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_bottle3', nameAr: 'خط زجاجات 3 محطات (تعبئة وغطاء وملصق)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'bottle3'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_incline', nameAr: 'سير مائل بحساس حركة وسارينة', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'incline'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_drill', nameAr: 'ماكينة تخريم أوتوماتيك (ملزمة وراس بتنزل)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'drill'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_paint', nameAr: 'كابينة دهان على سير (مسدس رش ومروحة شفط)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'paint'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_carwash', nameAr: 'غسيل عربيات بجسر متحرك (فرش ومية وهوا)', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'carwash'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_silo', nameAr: 'صومعة غلال بسير وكوز رافع', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'silo'}, mount: Mount.free),
    const LabPartDef(
        key: 'mach_seal', nameAr: 'ماكينة لحام أكياس على سير', category: 'الآلات والحساسات', sprite: '', engine: 'mach', prefix: 'W',
        params: {'kind': 'seal'}, mount: Mount.free),
    const LabPartDef(
        key: 'limit', nameAr: 'مفتاح نهاية الشوط', category: 'المحركات والحساسات', sprite: 'limit_roller', engine: 'ls', prefix: 'B',
        terms: {'21': '11', '22': '12', '13': '23', '14': '24'}, mount: Mount.free),
    const LabPartDef(key: 'tb', nameAr: 'طرف توصيل', category: 'التمديدات', sprite: 'terminal_block', engine: 'tb', prefix: 'X', terms: {'X1_1': '1', 'X1_2': '2'}),
    const LabPartDef(key: 'din_rail', nameAr: 'قضيب أوميجا 35 ملم', category: 'التمديدات', sprite: 'din_rail', engine: '', prefix: 'R', mount: Mount.free),
    const LabPartDef(key: 'duct', nameAr: 'مجرى أسلاك 40×60 (ترانكينج)', category: 'التمديدات', sprite: 'wire_duct', engine: '', prefix: 'D', mount: Mount.free),
    const LabPartDef(
        key: 'ptimer', nameAr: 'بلوك مؤقت هوائي (تأخير توصيل) يُركَّب على الكونتاكتور', category: 'الكونتاكتورات', sprite: 'pneumatic_timer', engine: 'ptimer', prefix: 'KT',
        terms: {'55': '55', '56': '56', '67': '67', '68': '68'}, params: {'T': 5.0}, attachTo: 'kc'),
    const LabPartDef(
        key: 'voltmeter', nameAr: 'فولتميتر لوحة 0-500 فولت', category: 'القياس والبيان', sprite: 'voltmeter', engine: 'vm', prefix: 'P',
        params: {'max': 500.0}, mount: Mount.free, extraTerms: {'X1': (26.0, 73.0), 'X2': (49.0, 73.0)}),
    const LabPartDef(
        key: 'ammeter', nameAr: 'أميتر لوحة 0-60 أمبير (على التوالي)', category: 'القياس والبيان', sprite: 'ammeter', engine: 'am', prefix: 'P',
        params: {'max': 60.0}, mount: Mount.free, extraTerms: {'X1': (26.0, 73.0), 'X2': (49.0, 73.0)}),
    const LabPartDef(
        key: 'kwh', nameAr: 'عداد كيلووات ساعة وجه واحد', category: 'القياس والبيان', sprite: 'kwh_meter', engine: 'kwh', prefix: 'P',
        terms: {'1': '1', '3': '3', '4': '4', '6': '6'}),
    const LabPartDef(
        key: 'tower', nameAr: 'عمود إشارة ضوئي (أحمر، أصفر، أخضر)', category: 'القياس والبيان', sprite: 'signal_tower', engine: 'tower', prefix: 'H',
        mount: Mount.free, extraTerms: {'R': (11.0, 186.0), 'Y': (23.0, 186.0), 'G': (35.0, 186.0), 'N': (48.0, 186.0)}),
  ])
    d.key: d
};

/// The motor sprite has no terminal empties: its terminal plate is drawn by the lab
/// (six studs U1 V1 W1 / W2 U2 V2 and PE) at a fixed place under the motor body.
class MotorPlate {
  static const w = 220.0, h = 182.0; // mm, the motor part frame
  static const plateX = 79.0, plateY = 4.0, plateW = 70.0, plateH = 42.0;
  static Map<String, (double, double)> terms() => {
        'U1': (plateX + 12, plateY + 13),
        'V1': (plateX + 35, plateY + 13),
        'W1': (plateX + 58, plateY + 13),
        'W2': (plateX + 12, plateY + 31),
        'U2': (plateX + 35, plateY + 31),
        'V2': (plateX + 58, plateY + 31),
        'PE': (plateX + plateW + 12, plateY + 21),
      };

  /// single-phase motor: main winding U1-U2 (left), capacitor winding Z1-Z2 (right)
  static Map<String, (double, double)> terms1() => {
        'U1': (plateX + 12, plateY + 13),
        'Z1': (plateX + 58, plateY + 13),
        'U2': (plateX + 12, plateY + 31),
        'Z2': (plateX + 58, plateY + 31),
        'PE': (plateX + plateW + 12, plateY + 21),
      };
}

/// width of the terminal lug beside a face-on door device (mm)
const double kLug = 13;

/// Machines are drawn by the lab; their switch terminals sit on a strip along the bottom:
/// switch n → Sn1 Sn2 (NC) · Sn3 Sn4 (NO).
class MachineGeo {
  static Size size(String kind) => switch (kind) {
        // the machines' frames follow their Blender sprites (assets/panel/machine_sprites.json)
        'cart' => const Size(360, 210),
        'hoist' => const Size(260, 280),
        'lift' => const Size(240, 480),
        'tank' => const Size(240, 320),
        'sort' => const Size(420, 300),
        'press' => const Size(300, 400),
        'fill' => const Size(400, 300),
        'belt' => const Size(440, 300),
        'fan' => const Size(280, 340),
        'gate' => const Size(400, 300),
        'crusher' => const Size(360, 300),
        'crane' => const Size(400, 330),
        'oven' => const Size(330, 330),
        'mixer' => const Size(300, 330),
        'tank2' => const Size(300, 360),
        'washer' => const Size(430, 300),
        'hpress' => const Size(300, 420),
        'line3' => const Size(440, 280),
        'sort3' => const Size(440, 320),
        'pack2' => const Size(440, 320),
        'cutter' => const Size(440, 300),
        'punch' => const Size(320, 400),
        'shutter' => const Size(420, 320),
        'traffic' => const Size(440, 400),
        'chem' => const Size(320, 400),
        'comp' => const Size(420, 300),
        'parking' => const Size(440, 340),
        'tunnel' => const Size(440, 300),
        'bottle3' => const Size(440, 320),
        'incline' => const Size(440, 320),
        'drill' => const Size(340, 438),
        'paint' => const Size(440, 379),
        'carwash' => const Size(440, 358),
        'silo' => const Size(340, 391),
        'seal' => const Size(440, 366),
        _ => const Size(300, 200),
      };

  static Map<String, (double, double)> terms(String kind) {
    final n = machSwitches(kind);
    final coils = machCoils(kind);
    final sz = size(kind);
    const pitch = 9.0, gap = 13.0;
    final total = n * 4 * pitch + math.max(0, n - 1) * gap + coils.length * (gap + 2 * pitch) - (n == 0 && coils.isNotEmpty ? gap : 0);
    var x0 = (sz.width - total) / 2 + pitch / 2;
    final out = <String, (double, double)>{};
    for (var i = 1; i <= n; i++) {
      for (var j = 1; j <= 4; j++) {
        out['S$i$j'] = (x0 + (j - 1) * pitch, sz.height - 9);
      }
      x0 += 4 * pitch + gap;
    }
    for (final (_, a, b) in coils) {
      out[a] = (x0, sz.height - 9);
      out[b] = (x0 + pitch, sz.height - 9);
      x0 += 2 * pitch + gap;
    }
    return out;
  }
}

const kStructural = {'din_rail', 'duct'};
