// The 17 classic control circuits as data: parts, reference wiring, interlocks, tasks.
// Ported from the v1 catalogue; texts in Modern Standard Arabic.
//
// Wire line: "from to color [p]"  (p = power wire)
// colors: br L1 brown · bk L2 black · gr L3 grey · bu neutral · gy earth · rd control
import 'engine.dart';
import 'plant.dart';

List<Wire> W(String s) => [
      for (final l in s.trim().split(RegExp(r'\n|\|')).map((e) => e.trim()).where((e) => e.isNotEmpty))
        () {
          final f = l.split(RegExp(r'\s+'));
          return Wire(f[0], f[1], col: f.length > 2 ? f[2] : 'rd', power: f.length > 3 && f[3] == 'p');
        }()
    ];

class _PW {
  static List<Wire> feed() => W('SUP.L1 Q1.1 br p|SUP.L2 Q1.3 bk p|SUP.L3 Q1.5 gr p');
  static List<Wire> qk(String k) => W('Q1.2 $k.1 br p|Q1.4 $k.3 bk p|Q1.6 $k.5 gr p');
  static List<Wire> kk(String a, String b) => W('$a.1 $b.1 br p|$a.3 $b.3 bk p|$a.5 $b.5 gr p');
  static List<Wire> om(String o, String m) => W('$o.2 $m.U1 br p|$o.4 $m.V1 bk p|$o.6 $m.W1 gr p|SUP.PE $m.PE gy p');
  static List<Wire> rev(String k1, String k2) => W('$k2.2 $k1.6 br p|$k2.4 $k1.4 bk p|$k2.6 $k1.2 gr p');
  static List<Wire> ctl() => W('SUP.L1 F1.1 rd');
  static List<Wire> sd(String o, String kd, String ks, String m) => W(
      '$o.2 $kd.1 br p|$o.4 $kd.3 bk p|$o.6 $kd.5 gr p|$kd.2 $m.W2 gr p|$kd.4 $m.U2 br p|$kd.6 $m.V2 bk p|'
      '$kd.2 $ks.1 gr p|$kd.4 $ks.3 br p|$kd.6 $ks.5 bk p|$ks.2 $ks.4 bk p|$ks.4 $ks.6 bk p');
}

List<Wire> _n(List<String> ids) => W(ids.map((i) => '$i SUP.N bu').join('|'));

typedef PartSpec = Comp Function();

class _P {
  static List<PartSpec> base() => [() => Comp('SUP', 'sup'), () => Comp('Q1', 'mcb3'), () => Comp('F1', 'mcb1')];
  static PartSpec k(String id, [bool aux = false]) => () => Comp(id, 'kc', p: {'aux': aux});
  static PartSpec ol(String id, String k) => () => Comp(id, 'ol', attach: k);
  static PartSpec m(String id, [String links = 'delta']) => () => Comp(id, 'motor', p: {'links': links});
  static PartSpec start(String id, String lb) => () => Comp(id, 'pb_no', p: {'col': 'g', 'lb': lb});
  static PartSpec stop(String id, String lb) => () => Comp(id, 'pb_nc', p: {'col': 'r', 'lb': lb});
  static PartSpec lamp(String id, String col, String lb) => () => Comp(id, 'lamp', p: {'col': col, 'lb': lb});
  static PartSpec kt(String id, String mode, double t) => () => Comp(id, 'timer', p: {'mode': mode, 'T': t});
  static PartSpec ka(String id) => () => Comp(id, 'relay');
  static PartSpec kc(String id, int n) => () => Comp(id, 'counter', p: {'N': n});
  static PartSpec ls(String id, String lb) => () => Comp(id, 'ls', p: {'lb': lb});
}

class SimTask {
  final String text;
  final bool Function(Lab l) done;
  const SimTask(this.text, this.done);
}

class Circuit {
  final String id, group, title, short, desc, tip;
  final List<PartSpec> parts;
  final List<Wire> wires;
  final List<List<String>> mech;
  final (String, String, String)? track; // motor, left LS, right LS
  final double trackStart; // cart position at load (0 = left end … 1 = right end)
  final List<SimTask> tasks;
  const Circuit({
    required this.id,
    required this.group,
    required this.title,
    required this.short,
    required this.desc,
    required this.tip,
    required this.parts,
    required this.wires,
    this.mech = const [],
    this.track,
    this.trackStart = 0,
    required this.tasks,
  });

  /// A lab with this circuit's parts; wired with the reference solution unless [wired] is false.
  Lab build({bool wired = true}) {
    final l = Lab();
    for (final p in parts) {
      l.comps.add(p());
    }
    if (wired) l.wires.addAll(wires);
    l.mech.addAll(mech);
    final tr = track;
    if (tr != null) l.track = Track(tr.$1, tr.$2, tr.$3)..x = trackStart;
    l.solve();
    return l;
  }

  /// components the trainee operates (buttons, switches) in display order
  List<String> get controls => [
        for (final p in parts)
          () {
            final c = p();
            return const {'pb_no', 'pb_nc', 'estop', 'sel', 'mcb1', 'mcb3', 'ls'}.contains(c.type) ? c.id : null;
          }()
      ].whereType<String>().toList();
}

final _tPower = SimTask('ارفع قاطع التغذية الرئيسي', (l) => l.power);
SimTask _run(String txt, String m) => SimTask(txt, (l) => motorRunning(l, m));
SimTask _stop(String txt, String m) => SimTask(txt, (l) => motorStopped(l, m));
bool _pressed(Lab l, String id) => l[id].s.pr;

final List<Circuit> kCircuits = [
  // 1
  Circuit(
    id: 'c_dol', group: 'دوائر أساسية', title: 'تشغيل محرك وإيقافه بالضواغط مع لمبات البيان', short: 'التشغيل المباشر DOL',
    desc: 'الضاغط S1 الأخضر يشغّل الكونتاكتور K1، والنقطة المساعدة 13-14 للكونتاكتور تُمسك التشغيل بعد أن ترفع إصبعك، وهذه هي دائرة الإمساك الذاتي. '
        'والضاغط S0 الأحمر يفصل الدائرة. واللمبة الخضراء للتشغيل، والحمراء للإيقاف، والصفراء لعطل الأوفرلود.',
    tip: 'نقطة الأوفرلود 95-96 يجب أن تكون أول ما يلي قاطع التحكم F1، حتى يفصل أي حمل زائد الكونتاكتور فورًا.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'تشغيل'), _P.lamp('H2', 'r', 'إيقاف'), _P.lamp('H3', 'y', 'عطل'), _P.m('M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F1.2 F2.97|F2.95 K1.53|F2.96 S0.11|F2.96 K1.21|F2.98 H3.X1|S0.12 S1.13|S1.13 K1.13|S1.14 K1.14|K1.14 K1.A1|K1.54 H1.X1|K1.22 H2.X1'),
      ..._n(['K1.A2', 'H1.X2', 'H2.X2', 'H3.X2'])],
    tasks: [_tPower, _run('شغّل المحرك بالضاغط الأخضر S1', 'M1'), _stop('أوقف المحرك بالضاغط الأحمر S0', 'M1'),
      SimTask('اضغط زر الاختبار في الأوفرلود ولاحظ لمبة العطل', (l) => l['F2'].s.trip),
      SimTask('أعد ضبط الأوفرلود ثم شغّل مرة أخرى', (l) => motorRunning(l, 'M1') && !l['F2'].s.trip)],
  ),
  // 2
  Circuit(
    id: 'c_2loc', group: 'دوائر أساسية', title: 'تشغيل محرك من مكانين بضواغط تشغيل وإيقاف', short: 'التحكم من مكانين',
    desc: 'ضاغطا الإيقاف S01 و S02 موصّلان على التوالي، فأيهما يفصل. وضاغطا التشغيل S11 و S12 موصّلان على التوازي مع نقطة الإمساك، فأيهما يشغّل.',
    tip: 'القاعدة: الإيقاف على التوالي، والتشغيل على التوازي.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.stop('S01', 'إيقاف 1'), _P.stop('S02', 'إيقاف 2'), _P.start('S11', 'تشغيل 1'), _P.start('S12', 'تشغيل 2'), _P.lamp('H1', 'g', 'تشغيل'), _P.m('M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S01.11|S01.12 S02.11|S02.12 S11.13|S11.13 S12.13|S12.13 K1.13|S11.14 S12.14|S12.14 K1.14|K1.14 K1.A1|K1.A1 H1.X1'),
      ..._n(['K1.A2', 'H1.X2'])],
    tasks: [_tPower, _run('شغّل من المكان الأول بالضاغط S11', 'M1'), _stop('أوقف من المكان الثاني بالضاغط S02', 'M1'),
      _run('شغّل من المكان الثاني بالضاغط S12', 'M1'), _stop('أوقف من المكان الأول بالضاغط S01', 'M1')],
  ),
  // 3
  Circuit(
    id: 'c_2start', group: 'دوائر أساسية', title: 'تشغيل محرك بضاغطي تشغيل وضاغط إيقاف واحد', short: 'تشغيلان وإيقاف',
    desc: 'ضاغطا التشغيل S1 و S2 على التوازي، وضاغط إيقاف واحد S0. وأي ضاغط تشغيل يشغّل المحرك.',
    tip: 'يتم التوصيل على التوازي بقنطرة بين الطرفين 13 للضاغطين، وأخرى بين الطرفين 14.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل 1'), _P.start('S2', 'تشغيل 2'), _P.lamp('H1', 'g', 'تشغيل'), _P.m('M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 S2.13|S2.13 K1.13|S1.14 S2.14|S2.14 K1.14|K1.14 K1.A1|K1.A1 H1.X1'),
      ..._n(['K1.A2', 'H1.X2'])],
    tasks: [_tPower, _run('شغّل بالضاغط S1', 'M1'), _stop('أوقف بالضاغط S0', 'M1'), _run('شغّل بالضاغط S2', 'M1'), _stop('أوقف بالضاغط S0', 'M1')],
  ),
  // 4
  Circuit(
    id: 'c_2hand', group: 'دوائر أساسية', title: 'تشغيل محرك بالضغط على ضاغطين معًا (أمان اليدين)', short: 'التشغيل باليدين',
    desc: 'ضاغطا التشغيل S1 و S2 على التوالي، فلا يعمل المحرك إلا إذا ضغطتهما معًا. ويُستخدم هذا في المكابس لتبقى يدا العامل بعيدتين عن الخطر.',
    tip: 'اضغط S1 مطوّلًا ثم اضغط S2 وأنت ما زلت ضاغطًا عليه، وعلى الهاتف استخدم إصبعين.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'اليد اليمنى'), _P.start('S2', 'اليد اليسرى'), _P.lamp('H1', 'g', 'تشغيل'), _P.m('M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 K1.13|S1.14 S2.13|S2.14 K1.14|K1.14 K1.A1|K1.A1 H1.X1'),
      ..._n(['K1.A2', 'H1.X2'])],
    tasks: [_tPower, SimTask('اضغط S1 وحده، ولن يعمل المحرك', (l) => _pressed(l, 'S1') && !isOn(l, 'K1')),
      _run('اضغط S1 و S2 معًا', 'M1'), _stop('أوقف بالضاغط S0', 'M1')],
  ),
  // 5
  Circuit(
    id: 'c_ondelay', group: 'دوائر المؤقت', title: 'تشغيل محرك بعد مدة بمؤقت تأخير التوصيل', short: 'التشغيل المتأخر',
    desc: 'الضاغط S1 يشغّل المرحّل KA1 ويُمسك عليه. والمرحّل يشغّل المؤقت KT1، وبعد الزمن المضبوط تُغلق نقطة المؤقت 15-18 فتشغّل الكونتاكتور K1.',
    tip: 'مؤقت تأخير التوصيل يؤخر التوصيل فقط، فبمجرد أن ينفصل ملفه تعود نقاطه فورًا.',
    parts: [..._P.base(), _P.ka('KA1'), _P.kt('KT1', 'on', 4), _P.k('K1'), _P.ol('F2', 'K1'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'تشغيل'), _P.m('M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KA1.A1|KA1.A1 KT1.A1|KA1.11 KT1.15|KT1.18 K1.A1|K1.A1 H1.X1'),
      ..._n(['KA1.A2', 'KT1.A2', 'K1.A2', 'H1.X2'])],
    tasks: [_tPower, _run('اضغط S1 وانتظر المؤقت', 'M1'), _stop('أوقف بالضاغط S0', 'M1'),
      SimTask('غيّر زمن المؤقت ثم جرّب مرة أخرى', (l) => l['KT1'].num_('T') != 4 && motorRunning(l, 'M1'))],
  ),
  // 6
  Circuit(
    id: 'c_offdelay', group: 'دوائر المؤقت', title: 'إيقاف محرك بعد مدة بمؤقت تأخير الفصل', short: 'الإيقاف المتأخر',
    desc: 'الضاغط S1 يشغّل المرحّل KA1 فيشغّل مؤقت تأخير الفصل، الذي تُغلق نقطته 15-18 فورًا وتشغّل K1. وعند الضغط على S0 ينفصل المرحّل، لكن المؤقت يُبقي المحرك يعمل حتى ينقضي الزمن.',
    tip: 'تفيد هذه الدائرة في مراوح التبريد التي يجب أن تستمر قليلًا بعد توقف الآلة.',
    parts: [..._P.base(), _P.ka('KA1'), _P.kt('KT1', 'off', 5), _P.k('K1'), _P.ol('F2', 'K1'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'تشغيل'), _P.m('M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|F2.96 KT1.15|S0.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KA1.A1|KA1.11 KA1.21|KA1.24 KT1.A1|KT1.18 K1.A1|K1.A1 H1.X1'),
      ..._n(['KA1.A2', 'KT1.A2', 'K1.A2', 'H1.X2'])],
    tasks: [_tPower, _run('شغّل المحرك بالضاغط S1', 'M1'),
      SimTask('اضغط S0، وستجد المحرك ما زال يعمل', (l) => !isOn(l, 'KA1') && motorRunning(l, 'M1')),
      _stop('انتظر حتى يتوقف من تلقاء نفسه', 'M1')],
  ),
  // 6b
  Circuit(
    id: 'c_stair', group: 'دوائر المؤقت', title: 'إنارة السلم: ضغطة واحدة تضيء اللمبات مدة ثم تطفئها', short: 'إنارة السلم',
    desc: 'الضاغط S1 يغذي ملف مؤقت تأخير الفصل KT1 ما دام مضغوطًا، فتُغلق نقطته 15-18 فورًا وتضيء اللمبتان. وعند ترك الضاغط يبدأ العد، وبعد انقضاء الزمن تُفتح النقطة وتنطفئ الإنارة.',
    tip: 'لا تحتاج هذه الدائرة إلى إمساك ذاتي، لأن مؤقت تأخير الفصل نفسه هو الذي «يتذكر» الضغطة.',
    parts: [() => Comp('SUP', 'sup'), () => Comp('F1', 'mcb1'), _P.kt('KT1', 'off', 6), _P.start('S1', 'إنارة'), _P.lamp('H1', 'y', 'الدور 1'), _P.lamp('H2', 'y', 'الدور 2')],
    wires: [..._PW.ctl(), ...W('F1.2 S1.13|S1.14 KT1.A1|F1.2 KT1.15|KT1.18 H1.X1|H1.X1 H2.X1'), ..._n(['KT1.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, SimTask('اضغط S1 واتركه، وستضيء اللمبات', (l) => (l['H1'].s.v) > 150 && !_pressed(l, 'S1')),
      SimTask('انتظر حتى تنطفئ الإنارة وحدها', (l) => l['H1'].s.v < 50 && !_pressed(l, 'S1')),
      SimTask('غيّر زمن المؤقت وجرّب مرة أخرى', (l) => l['KT1'].num_('T') != 6 && (l['H1'].s.v) > 150)],
  ),
  // 6c
  Circuit(
    id: 'c_fan_after', group: 'دوائر المؤقت', title: 'محرك ومروحة تبريد تستمر بعد توقفه بمؤقت تأخير الفصل', short: 'مروحة بعد الإيقاف',
    desc: 'الضاغط S1 يشغّل K1 ويُمسك عليه. ونقطة K1 53-54 تغذي مؤقت تأخير الفصل KT1، فتُغلق نقطته 15-18 فورًا وتشغّل K2 مروحة التبريد. وعند إيقاف المحرك تبقى المروحة تعمل حتى ينقضي زمن المؤقت.',
    tip: 'هذا ما يحدث في الأفران والمحولات والضواغط: التبريد يستمر بعد توقف الحِمل حتى لا تتلف العوازل من الحرارة المتبقية.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.kt('KT1', 'off', 10), _P.k('K2'), _P.ol('F3', 'K2'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'المحرك'), _P.lamp('H2', 'b', 'المروحة'), _P.m('M1'), _P.m('M2')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.om('F3', 'M2'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 F3.95|F3.96 S0.11|S0.12 S1.13|S1.13 K1.13|S1.14 K1.14|K1.14 K1.A1|K1.A1 H1.X1|F3.96 K1.53|K1.54 KT1.A1|F3.96 KT1.15|KT1.18 K2.A1|K2.A1 H2.X1'),
      ..._n(['K1.A2', 'KT1.A2', 'K2.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, _run('شغّل المحرك بالضاغط S1، وستعمل المروحة معه', 'M2'),
      SimTask('أوقف المحرك بالضاغط S0، والمروحة ما زالت تعمل', (l) => motorStopped(l, 'M1') && isOn(l, 'K2')),
      _stop('انتظر حتى تتوقف المروحة وحدها', 'M2')],
  ),
  // 6d
  Circuit(
    id: 'c_restart_lock', group: 'دوائر المؤقت', title: 'منع إعادة تشغيل محرك قبل مرور زمن من إيقافه', short: 'منع إعادة التشغيل',
    desc: 'نقطة K1 53-54 تغذي مؤقت تأخير الفصل KT1، فتُفتح نقطته المغلقة 15-16 فورًا. والنقطة 15-16 على التوالي مع الضاغط S1 فقط، فبعد الإيقاف تبقى مفتوحة مدة الزمن، ولا يستجيب المحرك لضاغط التشغيل حتى تنقضي. واللمبة H2 من النقطة 15-18 مع نقطة K1 المغلقة 61-62 تضيء مدة الانتظار فقط.',
    tip: 'تُستعمل في طلمبات الأعماق والضواغط والتكييف حتى يهدأ الضغط أو يرجع الماء في المواسير قبل التشغيل من جديد. لاحظ أن نقطة الإمساك 13-14 ليست على التوالي مع المؤقت.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.kt('KT1', 'off', 6), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'يعمل'), _P.lamp('H2', 'y', 'انتظر'), _P.m('M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 KT1.15|KT1.16 S1.13|S1.14 K1.14|S0.12 K1.13|K1.14 K1.A1|K1.A1 H1.X1|F2.96 K1.53|K1.54 KT1.A1|KT1.18 K1.61|K1.62 H2.X1'),
      ..._n(['K1.A2', 'KT1.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, _run('شغّل المحرك بالضاغط S1', 'M1'), _stop('أوقفه بالضاغط S0', 'M1'),
      SimTask('اضغط S1 فورًا، ولن يعمل المحرك واللمبة الصفراء مضيئة', (l) => _pressed(l, 'S1') && !isOn(l, 'K1') && l['KT1'].s.sw),
      _run('انتظر حتى تنطفئ اللمبة الصفراء ثم شغّل', 'M1')],
  ),
  // 6e
  Circuit(
    id: 'c_count', group: 'دوائر المؤقت', title: 'عدّ القطع بعداد نبضات وإيقاف السير عند تمام العدد', short: 'العداد',
    desc: 'كل ضغطة على S2 (قطعة تمر أمام الحساس) تعطي العداد KC1 نبضة على A1-A2، والعدّ لا يصل إلا والسير يعمل لأن S2 بعد نقطة K1 53-54. وعند تمام 6 قطع تُفتح نقطة العداد 15-16 فيقف السير، وتُغلق 15-18 فتضيء H2. والضاغط S3 يصفّر العداد من الطرف R.',
    tip: 'العداد يعدّ لحظة وصول الجهد فقط (الحافة الصاعدة)، فاستمرار الضغط لا يزيد العدد. وطرف التصفير R يشترك مع A2 في التعادل.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.kc('KC1', 6), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.start('S2', 'قطعة'), _P.start('S3', 'تصفير'),
      _P.lamp('H1', 'g', 'السير'), _P.lamp('H2', 'y', 'العدد اكتمل'), _P.m('M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 KC1.15|KC1.16 S1.13|S1.13 K1.13|S1.14 K1.14|K1.14 K1.A1|K1.A1 H1.X1|KC1.18 H2.X1|F2.96 K1.53|K1.54 S2.13|S2.14 KC1.A1|F2.96 S3.13|S3.14 KC1.R'),
      ..._n(['K1.A2', 'KC1.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, _run('شغّل السير بالضاغط S1', 'M1'),
      SimTask('مرّر 6 قطع بالضاغط S2 حتى يقف السير وحده', (l) => l['KC1'].s.cnt >= 6 && motorStopped(l, 'M1')),
      SimTask('حاول التشغيل بـS1 قبل التصفير، ولن يعمل', (l) => _pressed(l, 'S1') && !isOn(l, 'K1')),
      SimTask('صفّر العداد بالضاغط S3', (l) => l['KC1'].s.cnt == 0),
      _run('شغّل السير من جديد', 'M1')],
  ),
  // 7
  Circuit(
    id: 'c_seq_on', group: 'تشغيل أكثر من محرك', title: 'محركان: لا يعمل الثاني إلا إذا كان الأول يعمل', short: 'الثاني بعد الأول',
    desc: 'نقطة مفتوحة من K1 هي 53-54 توصَّل على التوالي مع ملف K2. فما دام M1 متوقفًا يستحيل أن يعمل M2، وإذا توقف M1 توقف M2 معه.',
    tip: 'نقاط الأوفرلود للمحركين على التوالي في بداية دائرة التحكم، فأي عطل يوقف الاثنين.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.k('K2'), _P.ol('F3', 'K2'), _P.stop('S0', 'إيقاف 1'), _P.start('S1', 'تشغيل 1'), _P.stop('S2', 'إيقاف 2'), _P.start('S3', 'تشغيل 2'), _P.m('M1'), _P.m('M2')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.om('F3', 'M2'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 F3.95|F3.96 S0.11|F3.96 S2.11|S0.12 S1.13|S1.13 K1.13|S1.14 K1.14|K1.14 K1.A1|S2.12 S3.13|S3.13 K2.13|S3.14 K2.14|K2.14 K1.53|K1.54 K2.A1'),
      ..._n(['K1.A2', 'K2.A2'])],
    tasks: [_tPower, SimTask('حاول تشغيل M2 بالضاغط S3 أولًا، ولن يعمل', (l) => _pressed(l, 'S3') && !isOn(l, 'K2')),
      _run('شغّل M1 بالضاغط S1', 'M1'), _run('شغّل M2 بالضاغط S3', 'M2'),
      SimTask('أوقف M1 ولاحظ M2', (l) => motorStopped(l, 'M1') && !isOn(l, 'K2'))],
  ),
  // 8
  Circuit(
    id: 'c_seq_off', group: 'تشغيل أكثر من محرك', title: 'محركان: لا يعمل الثاني إلا إذا كان الأول متوقفًا', short: 'الثاني والأول متوقف',
    desc: 'نقطة مغلقة من K1 هي 61-62 على التوالي مع ملف K2. فبمجرد أن يعمل M1 يتوقف M2، ولا يعمل حتى يتوقف M1.',
    tip: 'هذا نوع من منع التداخل الكهربائي بين محركين لا يجوز أن يعملا معًا.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.k('K2'), _P.ol('F3', 'K2'), _P.stop('S0', 'إيقاف 1'), _P.start('S1', 'تشغيل 1'), _P.stop('S2', 'إيقاف 2'), _P.start('S3', 'تشغيل 2'), _P.m('M1'), _P.m('M2')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.om('F3', 'M2'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 F3.95|F3.96 S0.11|F3.96 S2.11|S0.12 S1.13|S1.13 K1.13|S1.14 K1.14|K1.14 K1.A1|S2.12 S3.13|S3.13 K2.13|S3.14 K2.14|K2.14 K1.61|K1.62 K2.A1'),
      ..._n(['K1.A2', 'K2.A2'])],
    tasks: [_tPower, _run('شغّل M2 بالضاغط S3', 'M2'),
      SimTask('شغّل M1 ولاحظ توقف M2', (l) => motorRunning(l, 'M1') && !isOn(l, 'K2')),
      SimTask('حاول تشغيل M2 و M1 يعمل', (l) => _pressed(l, 'S3') && isOn(l, 'K1') && !isOn(l, 'K2'))],
  ),
  // 9
  Circuit(
    id: 'c_seq_time', group: 'تشغيل أكثر من محرك', title: 'محركان: يعمل الثاني بعد الأول بزمن', short: 'التتابع بالمؤقت',
    desc: 'الضاغط S1 يشغّل K1، ونقطة K1 53-54 تشغّل المؤقت KT1. وبعد انقضاء الزمن تشغّل نقطة المؤقت 15-18 الكونتاكتور K2.',
    tip: 'المؤقت متغذٍّ من بعد نقطة K1، فإذا توقف M1 توقف M2 معه.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.kt('KT1', 'on', 4), _P.k('K2'), _P.ol('F3', 'K2'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.m('M1'), _P.m('M2')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.om('F3', 'M2'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 F3.95|F3.96 S0.11|S0.12 S1.13|S1.13 K1.13|S1.14 K1.14|K1.14 K1.A1|K1.13 K1.53|K1.54 KT1.A1|K1.54 KT1.15|KT1.18 K2.A1'),
      ..._n(['K1.A2', 'KT1.A2', 'K2.A2'])],
    tasks: [_tPower, _run('شغّل بالضاغط S1', 'M1'), _run('انتظر حتى يعمل M2 من تلقاء نفسه', 'M2'),
      SimTask('أوقف المحركين بالضاغط S0', (l) => motorStopped(l, 'M1') && motorStopped(l, 'M2'))],
  ),
  // 10
  Circuit(
    id: 'c_seq_swap', group: 'تشغيل أكثر من محرك', title: 'يعمل الأول، ثم الثاني بعد زمن، ثم يتوقف الأول تلقائيًا', short: 'التبديل بالمؤقت',
    desc: 'يعمل K1 ويشغّل المؤقت. وعند انقضاء الزمن يعمل K2 ويُمسك على نفسه، وتفصل نقطته المغلقة 61-62 الكونتاكتور K1.',
    tip: 'لاحظ أن K2 يجب أن يُمسك على نفسه بالنقطة 13-14، لأن المؤقت ينفصل مع K1.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.kt('KT1', 'on', 4), _P.k('K2', true), _P.ol('F3', 'K2'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.m('M1'), _P.m('M2')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.om('F3', 'M2'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 F3.95|F3.96 S0.11|S0.12 S1.13|S0.12 KT1.15|S1.13 K1.13|S1.14 K1.14|K1.14 K2.61|K2.62 K1.A1|K1.13 K1.53|K1.54 KT1.A1|KT1.18 K2.A1|KT1.15 K2.13|K2.14 K2.A1'),
      ..._n(['K1.A2', 'KT1.A2', 'K2.A2'])],
    tasks: [_tPower, _run('شغّل بالضاغط S1', 'M1'),
      SimTask('انتظر حتى يعمل M2 ويتوقف M1', (l) => motorRunning(l, 'M2') && !isOn(l, 'K1')), _stop('أوقف بالضاغط S0', 'M2')],
  ),
  // 11
  Circuit(
    id: 'c_seq3', group: 'تشغيل أكثر من محرك', title: 'تشغيل ثلاثة محركات بالتتابع تلقائيًا بالمؤقتات', short: 'ثلاثة محركات بالتتابع',
    desc: 'يعمل K1 بالضاغط، ثم يشغّل KT1 الكونتاكتور K2، ثم يشغّل KT2 الكونتاكتور K3، كما في خطوط السيور التي تعمل واحدًا بعد الآخر.',
    tip: 'في الواقع تُشغَّل السيور من الأخير إلى الأول حتى لا تتكدس الخامة. فكّر كيف تعكس الترتيب.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.kt('KT1', 'on', 3), _P.k('K2', true), _P.ol('F3', 'K2'), _P.kt('KT2', 'on', 3), _P.k('K3'), _P.ol('F4', 'K3'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.m('M1'), _P.m('M2'), _P.m('M3')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.kk('K2', 'K3'), ..._PW.om('F2', 'M1'), ..._PW.om('F3', 'M2'), ..._PW.om('F4', 'M3'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 F3.95|F3.96 F4.95|F4.96 S0.11|S0.12 S1.13|S1.13 K1.13|S1.14 K1.14|K1.14 K1.A1|K1.13 K1.53|K1.54 KT1.A1|K1.54 KT1.15|KT1.18 K2.A1|KT1.15 K2.53|K2.54 KT2.A1|K2.54 KT2.15|KT2.18 K3.A1'),
      ..._n(['K1.A2', 'KT1.A2', 'K2.A2', 'KT2.A2', 'K3.A2'])],
    tasks: [_tPower, _run('شغّل بالضاغط S1', 'M1'), _run('انتظر تشغيل M2', 'M2'), _run('انتظر تشغيل M3', 'M3'),
      SimTask('أوقف الجميع', (l) => motorStopped(l, 'M1') && motorStopped(l, 'M2') && motorStopped(l, 'M3'))],
  ),
  // 12
  Circuit(
    id: 'c_rev', group: 'عكس الحركة', title: 'عكس اتجاه محرك بالضواغط', short: 'العكس بالضواغط',
    desc: 'K1 للأمام و K2 للخلف. ويبدّل K2 الفاز L1 مع L3 ليدور المحرك عكسيًا. ونقطة مغلقة من كل كونتاكتور على التوالي مع ملف الآخر، وهذا منع التداخل الكهربائي، ومعه منع تداخل ميكانيكي.',
    tip: 'دون منع التداخل، إذا عمل الكونتاكتوران معًا حدث قصر بين الفازات. جرّب أن تعكس والمحرك يعمل دون إيقاف.',
    mech: const [['K1', 'K2']],
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'أمام'), _P.start('S2', 'خلف'), _P.lamp('H1', 'g', 'أمام'), _P.lamp('H2', 'b', 'خلف'), _P.m('M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.rev('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S0.12 S2.13|S1.13 K1.13|S1.14 K1.14|K1.14 K2.21|K2.22 K1.A1|K1.A1 H1.X1|S2.13 K2.13|S2.14 K2.14|K2.14 K1.21|K1.22 K2.A1|K2.A1 H2.X1'),
      ..._n(['K1.A2', 'K2.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, SimTask('شغّل للأمام بالضاغط S1', (l) => motorRunning(l, 'M1') && l['M1'].s.dir == 1),
      SimTask('اضغط S2 والمحرك يعمل، ولن ينعكس', (l) => _pressed(l, 'S2') && isOn(l, 'K1')),
      _stop('أوقف بالضاغط S0', 'M1'), SimTask('شغّل للخلف بالضاغط S2', (l) => motorRunning(l, 'M1') && l['M1'].s.dir == -1)],
  ),
  // 13
  Circuit(
    id: 'c_rev_semi', group: 'عكس الحركة', title: 'عكس الحركة نصف التلقائي بمفتاح نهاية الشوط', short: 'نصف تلقائي',
    desc: 'الضاغط S1 يحرّك العربة إلى الأمام. وعندما تصل إلى LS2 في النهاية، تفصل نقطته المغلقة K1 وتشغّل نقطته المفتوحة K2 فترجع العربة، وعندما تصل إلى LS1 تتوقف وحدها.',
    tip: 'في مفتاح نهاية الشوط نقطتان: 11-12 مغلقة و 23-24 مفتوحة، وتتبادلان حالتيهما عندما تضغط العربة عليه.',
    mech: const [['K1', 'K2']], track: ('M1', 'LS1', 'LS2'),
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'ابدأ'), _P.lamp('H1', 'g', 'أمام'), _P.lamp('H2', 'b', 'رجوع'), _P.m('M1'), _P.ls('LS1', 'البداية'), _P.ls('LS2', 'النهاية')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.rev('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 K1.13|S1.14 K1.14|K1.14 LS2.11|LS2.12 K2.21|K2.22 K1.A1|K1.A1 H1.X1|K1.13 K2.13|K2.13 LS2.23|LS2.24 K2.14|K2.14 LS1.11|LS1.12 K1.21|K1.22 K2.A1|K2.A1 H2.X1'),
      ..._n(['K1.A2', 'K2.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, _run('اضغط S1 لتتحرك العربة', 'M1'), SimTask('تصل العربة إلى النهاية وترجع وحدها', (l) => isOn(l, 'K2')),
      SimTask('تتوقف عند البداية', (l) => !isOn(l, 'K2') && (cartX(l) ?? 1) < 0.1 && motorStopped(l, 'M1'))],
  ),
  // 14
  Circuit(
    id: 'c_rev_auto', group: 'عكس الحركة', title: 'عكس الحركة التلقائي الترددي بمفاتيح نهاية الشوط', short: 'الحركة الترددية',
    desc: 'تذهب العربة وتعود بين LS1 و LS2 دون توقف. وكل مفتاح نهاية شوط يفصل اتجاهًا ويشغّل الآخر، ولا تتوقف الحركة إلا بالضاغط S0.',
    tip: 'النقطة المفتوحة للمفتاح LS1 على التوازي مع ضاغط الأمام، والنقطة المفتوحة للمفتاح LS2 على التوازي مع ضاغط الخلف.',
    mech: const [['K1', 'K2']], track: ('M1', 'LS1', 'LS2'), trackStart: 0.5,
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'أمام'), _P.start('S2', 'خلف'), _P.lamp('H1', 'g', 'أمام'), _P.lamp('H2', 'b', 'خلف'), _P.m('M1'), _P.ls('LS1', 'يسار'), _P.ls('LS2', 'يمين')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.rev('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 K1.13|K1.13 LS1.23|LS1.23 S2.13|S2.13 K2.13|K2.13 LS2.23|S1.14 K1.14|K1.14 LS1.24|LS1.24 LS2.11|LS2.12 K2.21|K2.22 K1.A1|K1.A1 H1.X1|S2.14 K2.14|K2.14 LS2.24|LS2.24 LS1.11|LS1.12 K1.21|K1.22 K2.A1|K2.A1 H2.X1'),
      ..._n(['K1.A2', 'K2.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, _run('ابدأ بالضاغط S1', 'M1'), SimTask('ترجع العربة من عند LS2', (l) => isOn(l, 'K2')),
      SimTask('وتنعكس مرة أخرى عند LS1', (l) => isOn(l, 'K1') && (cartX(l) ?? 1) < 0.3), _stop('أوقف بالضاغط S0', 'M1')],
  ),
  // 15
  Circuit(
    id: 'c_rev_timer', group: 'عكس الحركة', title: 'عكس الحركة بمفتاح نهاية الشوط ومؤقت (توقف عند كل طرف)', short: 'العكس مع التوقف',
    desc: 'مثل الحركة الترددية، لكن العربة تتوقف عند كل طرف مدة قبل أن ترجع. فمفتاح نهاية الشوط يفصل الاتجاه ويشغّل مؤقتًا، والمؤقت هو الذي يشغّل الاتجاه العكسي.',
    tip: 'ينفصل المؤقت وحده بمجرد أن تبتعد العربة عن المفتاح، ويكون الكونتاكتور قد أمسك على نفسه.',
    mech: const [['K1', 'K2']], track: ('M1', 'LS1', 'LS2'), trackStart: 0.5,
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2'), _P.kt('KT1', 'on', 3), _P.kt('KT2', 'on', 3), _P.stop('S0', 'إيقاف'), _P.start('S1', 'أمام'), _P.start('S2', 'خلف'), _P.m('M1'), _P.ls('LS1', 'يسار'), _P.ls('LS2', 'يمين')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.rev('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 K1.13|K1.13 KT2.15|KT2.15 S2.13|S2.13 K2.13|K2.13 KT1.15|KT1.15 LS2.23|LS2.23 LS1.23|S1.14 K1.14|K1.14 KT2.18|KT2.18 LS2.11|LS2.12 K2.21|K2.22 K1.A1|S2.14 K2.14|K2.14 KT1.18|KT1.18 LS1.11|LS1.12 K1.21|K1.22 K2.A1|LS2.24 KT1.A1|LS1.24 KT2.A1'),
      ..._n(['K1.A2', 'K2.A2', 'KT1.A2', 'KT2.A2'])],
    tasks: [_tPower, _run('ابدأ بالضاغط S1', 'M1'), SimTask('تتوقف العربة عند LS2 وتنتظر', (l) => l['KT1'].s.on && !isOn(l, 'K1')),
      SimTask('ثم ترجع وحدها', (l) => isOn(l, 'K2')), _stop('أوقف بالضاغط S0', 'M1')],
  ),
  // 16
  Circuit(
    id: 'c_sd', group: 'ستار دلتا', title: 'تشغيل ستار دلتا في اتجاه واحد بمؤقت', short: 'ستار دلتا',
    desc: 'الكونتاكتور الرئيسي KM1 وكونتاكتور الستار KM2 يعملان معًا، فيبدأ المحرك بتوصيلة ستار بتيار أقل بثلاث مرات. وبعد زمن المؤقت ينفصل KM2 ويعمل كونتاكتور الدلتا KM3، فيكمل المحرك بقدرته الكاملة.',
    tip: 'صندوق أطراف المحرك دون قناطر، والأطراف الستة U1 V1 W1 و U2 V2 W2 توصَّل إلى الكونتاكتورات. راقب مؤشر التيار أثناء البدء.',
    mech: const [['KM2', 'KM3']],
    parts: [..._P.base(), _P.k('KM1'), _P.ol('F2', 'KM1'), _P.k('KM2'), _P.k('KM3'), _P.kt('KT1', 'on', 5), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'y', 'ستار'), _P.lamp('H2', 'g', 'دلتا'), _P.m('M1', 'none')],
    wires: [..._PW.feed(), ..._PW.qk('KM1'), ..._PW.om('F2', 'M1'), ..._PW.sd('F2', 'KM3', 'KM2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KM1.13|S1.14 KM1.14|KM1.14 KM1.A1|KM1.A1 KT1.A1|KT1.A1 KT1.15|KT1.16 KM3.21|KM3.22 KM2.A1|KM2.A1 H1.X1|KT1.18 KM2.21|KM2.22 KM3.A1|KM3.A1 H2.X1'),
      ..._n(['KM1.A2', 'KM2.A2', 'KM3.A2', 'KT1.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, SimTask('شغّل بالضاغط S1 ولاحظ البدء بتوصيلة ستار', (l) => l['M1'].s.mode == 'star'),
      SimTask('انتظر التحويل إلى دلتا', (l) => l['M1'].s.mode == 'delta' && l['M1'].s.spd > 0.5), _stop('أوقف بالضاغط S0', 'M1')],
  ),
  // 17
  Circuit(
    id: 'c_sd2', group: 'ستار دلتا', title: 'ستار دلتا في اتجاهين تلقائيًا بمؤقت', short: 'ستار دلتا في اتجاهين',
    desc: 'K1 للأمام و K2 للخلف كونتاكتوران رئيسيان، ومعهما KM3 للستار و KM4 للدلتا. ويتغذى المؤقت من نقطة أي كونتاكتور رئيسي يعمل، فيحدث التحويل من ستار إلى دلتا في الاتجاهين.',
    tip: 'هناك منعا تداخل: أحدهما بين الأمام والخلف، والآخر بين الستار والدلتا.',
    mech: const [['K1', 'K2'], ['KM3', 'KM4']],
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.k('K2', true), _P.k('KM3'), _P.k('KM4'), _P.kt('KT1', 'on', 5), _P.stop('S0', 'إيقاف'), _P.start('S1', 'أمام'), _P.start('S2', 'خلف'), _P.lamp('H1', 'g', 'أمام'), _P.lamp('H2', 'b', 'خلف'), _P.m('M1', 'none')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.rev('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.sd('F2', 'KM4', 'KM3', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S0.12 S2.13|S1.13 K1.13|S1.14 K1.14|K1.14 K2.21|K2.22 K1.A1|K1.A1 H1.X1|S2.13 K2.13|S2.14 K2.14|K2.14 K1.21|K1.22 K2.A1|K2.A1 H2.X1|K1.13 K1.53|K2.13 K2.53|K1.54 K2.54|K2.54 KT1.A1|KT1.A1 KT1.15|KT1.16 KM4.21|KM4.22 KM3.A1|KT1.18 KM3.21|KM3.22 KM4.A1'),
      ..._n(['K1.A2', 'K2.A2', 'KM3.A2', 'KM4.A2', 'KT1.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, SimTask('شغّل للأمام بتوصيلة ستار', (l) => l['M1'].s.mode == 'star' && l['M1'].s.dir == 1),
      SimTask('انتظر التحويل إلى دلتا', (l) => l['M1'].s.mode == 'delta' && l['M1'].s.dir == 1),
      SimTask('أوقف ثم شغّل للخلف', (l) => l['M1'].s.mode == 'delta' && l['M1'].s.dir == -1)],
  ),
];

// ---------------------------------------------------------------- production lines
// The projects of the production-lines section (lib/lines/lines.dart): each one a
// classic circuit that drives a machine on the bench (a Comp of type 'mach').

PartSpec _mach(String kind, {String? motor}) => () => Comp('W1', 'mach', p: {'kind': kind, if (motor != null) 'motor': motor});

/// the plant of the machine W1 (lib/sim/plant.dart), once the simulation has ticked it
int _count(Lab l, String k) => l.plants['W1']?.count[k] ?? 0;
bool _sw(Lab l, int i) => l.byId('W1')?.s.ms[i] ?? false;

/// a coil of the machine W1 (valve, heaters) is energised
bool _cv(Lab l, String tag) => (l.byId('W1')?.s.cv[tag] ?? 0) > 150;

final List<Circuit> kLineCircuits = [
  // 1 — conveyor
  Circuit(
    id: 'l_belt', group: 'خطوط الإنتاج', title: 'سير نقل كراتين: تشغيل وإيقاف مع حماية الأوفرلود', short: 'سير نقل كراتين',
    desc: 'سير بينقل الكراتين من ترابيزة التغذية لترابيزة الرولات. الضاغط الأخضر S1 بيشغّل الكونتاكتور K1، ونقطته 13-14 بتمسك التشغيل. والأحمر S0 بيوقف. '
        'لمبة خضرا والسير شغال، وحمرا وهو واقف، وصفرا لو الأوفرلود فصل من الحمل الزيادة.',
    tip: 'نقطة الأوفرلود 95-96 أول حاجة بعد قاطع التحكم F1، عشان أي حمل زيادة يفصل الكونتاكتور على طول.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'شغال'), _P.lamp('H2', 'r', 'واقف'),
      _P.lamp('H3', 'y', 'عطل'), _P.m('M1'), _mach('belt', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F1.2 F2.97|F2.95 K1.53|F2.96 S0.11|F2.96 K1.21|F2.98 H3.X1|S0.12 S1.13|S1.13 K1.13|S1.14 K1.14|K1.14 K1.A1|K1.54 H1.X1|K1.22 H2.X1'),
      ..._n(['K1.A2', 'H1.X2', 'H2.X2', 'H3.X2'])],
    tasks: [_tPower, _run('شغّل السير بالضاغط الأخضر S1', 'M1'), SimTask('استنى أول كرتونة توصل آخر السير (الفوتوسل B1)', (l) => _sw(l, 0)),
      _stop('وقّف السير بالضاغط الأحمر S0', 'M1'), SimTask('اضغط زرار الاختبار في الأوفرلود ولاحظ لمبة العطل', (l) => l['F2'].s.trip),
      SimTask('رجّع الأوفرلود وشغّل السير تاني', (l) => motorRunning(l, 'M1') && !l['F2'].s.trip)],
  ),
  // 2 — exhaust fan, from two places
  Circuit(
    id: 'l_fan', group: 'خطوط الإنتاج', title: 'مروحة شفط بتشتغل من مكانين: جنبها ومن غرفة التحكم', short: 'مروحة شفط من مكانين',
    desc: 'مروحة شفط في حيطة المصنع. العامل يشغّلها ويوقفها من جنبها، والمشرف من غرفة التحكم. ضواغط الإيقاف S01 وS02 على التوالي، فأي واحد فيهم يوقف. '
        'وضواغط التشغيل S11 وS12 على التوازي مع نقطة الإمساك، فأي واحد فيهم يشغّل. ولمبة شغالة في كل مكان.',
    tip: 'القاعدة: الإيقاف على التوالي، والتشغيل على التوازي. واللمبتين على التوازي مع ملف الكونتاكتور.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.stop('S01', 'إيقاف جنبها'), _P.stop('S02', 'إيقاف التحكم'), _P.start('S11', 'تشغيل جنبها'),
      _P.start('S12', 'تشغيل التحكم'), _P.lamp('H1', 'g', 'جنبها'), _P.lamp('H2', 'g', 'التحكم'), _P.m('M1'), _mach('fan', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S01.11|S01.12 S02.11|S02.12 S11.13|S11.13 S12.13|S12.13 K1.13|S11.14 S12.14|S12.14 K1.14|K1.14 K1.A1|K1.A1 H1.X1|H1.X1 H2.X1'),
      ..._n(['K1.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, _run('شغّل المروحة من جنبها بالضاغط S11', 'M1'), _stop('وقّفها من غرفة التحكم بالضاغط S02', 'M1'),
      _run('شغّلها من غرفة التحكم بالضاغط S12', 'M1'), _stop('وقّفها من جنبها بالضاغط S01', 'M1')],
  ),
  // 3 — two-hand pneumatic press
  Circuit(
    id: 'l_press2h', group: 'خطوط الإنتاج', title: 'مكبس آمن: مينزلش غير بالإيدين الاتنين ولو القطعة موجودة', short: 'مكبس بالإيدين الاتنين',
    desc: 'مكبس نيوماتيك. ضاغطين S1 وS2 على التوالي مع نقطة الفوتوسل B3 (القطعة موجودة) قبل ملف الريليه KA1، والريليه بيشغّل ملف الصمام Y1 فالذراع تنزل. '
        'لو العامل شال إيد واحدة الريليه يفصل والياي يرجّع الذراع لفوق، فإيده عمرها ما تبقى تحت الذراع.',
    tip: 'مفيش هنا إمساك ذاتي عن قصد: الذراع تنزل بس طول ما الإيدين الاتنين ضاغطين. على الموبايل اضغط بصباعين.',
    parts: [() => Comp('SUP', 'sup'), () => Comp('F1', 'mcb1'), _P.ka('KA1'), _P.stop('S0', 'طوارئ'), _P.start('S1', 'إيد يمين'), _P.start('S2', 'إيد شمال'),
      _P.lamp('H1', 'y', 'كبس'), _mach('press')],
    wires: [..._PW.ctl(),
      ...W('F1.2 S0.11|S0.12 S1.13|S1.14 S2.13|S2.14 W1.S33|W1.S34 KA1.A1|S0.12 KA1.11|KA1.14 W1.A1|W1.A1 H1.X1'),
      ..._n(['KA1.A2', 'W1.A2', 'H1.X2'])],
    tasks: [_tPower, SimTask('اضغط S1 لوحده: المكبس مش هينزل', (l) => _pressed(l, 'S1') && !_pressed(l, 'S2') && (l.byId('W1')?.s.v ?? 0) < 1),
      SimTask('اضغط S1 وS2 مع بعض: الذراع تنزل', (l) => (l.byId('W1')?.s.v ?? 0) > 150), SimTask('كمّل لحد ما القطعة تتكبس', (l) => _count(l, 'قطع اتكبست') >= 1)],
  ),
  // 4 — sliding factory gate
  Circuit(
    id: 'l_gate', group: 'خطوط الإنتاج', title: 'بوابة مصنع: فتح وقفل بالضواغط وتقف لوحدها عند الآخر', short: 'بوابة مصنع',
    desc: 'بوابة منزلقة بموتور. K1 بيفتح وK2 بيقفل بعكس فازتين. كل اتجاه بيمسك على نفسه، ومفتاح نهاية الشوط بتاعه (LS2 مفتوحة وLS1 مقفولة) بيفصله لما البوابة توصل الآخر. '
        'ونقطة مقفولة من كل كونتاكتور على التوالي مع ملف التاني، ده منع التداخل الكهربائي، ومعاه منع تداخل ميكانيكي.',
    tip: 'نقطة مفتاح النهاية المقفولة (NC) بتتوصل على التوالي مع ملف الاتجاه اللي بيروح ناحيته. والبوابة بتبدأ مقفولة، فـLS1 مضغوط من الأول.',
    mech: const [['K1', 'K2']],
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'فتح'), _P.start('S2', 'قفل'), _P.lamp('H1', 'y', 'بتفتح'),
      _P.lamp('H2', 'y', 'بتقفل'), _P.m('M1'), _mach('gate', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.rev('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S0.12 S2.13|S1.13 K1.13|S1.14 K1.14|K1.14 W1.S21|W1.S22 K2.21|K2.22 K1.A1|K1.A1 H1.X1|'
          'S2.13 K2.13|S2.14 K2.14|K2.14 W1.S11|W1.S12 K1.21|K1.22 K2.A1|K2.A1 H2.X1'),
      ..._n(['K1.A2', 'K2.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, SimTask('افتح البوابة بالضاغط S1', (l) => isOn(l, 'K1')), SimTask('البوابة تقف لوحدها لما تتفتح على الآخر (LS2)', (l) => _sw(l, 1) && motorStopped(l, 'M1')),
      SimTask('اقفلها بالضاغط S2', (l) => isOn(l, 'K2')), SimTask('تقف لوحدها وهي مقفولة (LS1)', (l) => _sw(l, 0) && motorStopped(l, 'M1'))],
  ),
  // 5 — stone crusher, star-delta
  Circuit(
    id: 'l_crusher', group: 'خطوط الإنتاج', title: 'كسارة حجارة: موتور كبير بيبدأ ستار ويتحوّل دلتا بتايمر', short: 'كسارة حجارة',
    desc: 'كسارة في محجر بموتور كبير. لو اشتغل دلتا على طول التيار يفصل القاطع، فـKM1 الرئيسي وKM2 الستار بيشتغلوا مع بعض، والتايمر KT1 بعد 5 ثواني يفصل الستار ويشغّل KM3 الدلتا. '
        'ولمبة صفرا للستار وخضرا للدلتا.',
    tip: 'نقطة مقفولة من KM3 قبل ملف KM2، ونقطة مقفولة من KM2 قبل ملف KM3: الستار والدلتا عمرهم ما يشتغلوا مع بعض، وإلا يبقى قصر بين الفازات.',
    mech: const [['KM2', 'KM3']],
    parts: [..._P.base(), _P.k('KM1'), _P.ol('F2', 'KM1'), _P.k('KM2'), _P.k('KM3'), _P.kt('KT1', 'on', 5), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'),
      _P.lamp('H1', 'y', 'ستار'), _P.lamp('H2', 'g', 'دلتا'), _P.m('M1', 'none'), _mach('crusher', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('KM1'), ..._PW.om('F2', 'M1'), ..._PW.sd('F2', 'KM3', 'KM2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KM1.13|S1.14 KM1.14|KM1.14 KM1.A1|KM1.A1 KT1.A1|KT1.A1 KT1.15|KT1.16 KM3.21|KM3.22 KM2.A1|KM2.A1 H1.X1|KT1.18 KM2.21|KM2.22 KM3.A1|KM3.A1 H2.X1'),
      ..._n(['KM1.A2', 'KM2.A2', 'KM3.A2', 'KT1.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, SimTask('شغّل الكسارة بـS1: الموتور يبدأ ستار', (l) => l['M1'].s.mode == 'star'),
      SimTask('استنى التايمر يحوّله دلتا والحدّافة تلف بسرعتها', (l) => l['M1'].s.mode == 'delta' && l['M1'].s.spd > 0.8), _stop('وقّف الكسارة بـS0', 'M1')],
  ),
  // 6 — overhead crane, three reversing drives, hold-to-run
  Circuit(
    id: 'l_crane', group: 'خطوط الإنتاج', title: 'ونش علوي بتلات حركات: رفع، وعربة يمين وشمال، وكوبري قدام وورا', short: 'ونش علوي',
    desc: 'ونش في مخزن. كل حركة ليها موتور ودايرة عكس حركة: K1 رفع وK2 تنزيل للخطاف (M1)، وK3 يمين وK4 شمال للعربة (M2)، وK5 قدام وK6 ورا للكوبري (M3). '
        'التشغيل بضغط مستمر من غير إمساك: تشيل صباعك الحركة تقف. وكل اتجاه قبل ملفه مفتاح حد مقفول (B1..B6) بيفصله في آخر المشوار، ونقطة مقفولة من كونتاكتور الاتجاه التاني.',
    tip: 'الأوفرلودات التلاتة على التوالي في أول دايرة التحكم، فأي موتور يتحمّل زيادة الونش كله يقف. وتغذية الضواغط الستة متسلسلة من طرف لطرف (13 لـ13).',
    mech: const [['K1', 'K2'], ['K3', 'K4'], ['K5', 'K6']],
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2'), _P.k('K3'), _P.ol('F3', 'K3'), _P.k('K4'), _P.k('K5'), _P.ol('F4', 'K5'), _P.k('K6'),
      _P.stop('S0', 'طوارئ'), _P.start('S1', 'رفع'), _P.start('S2', 'تنزيل'), _P.start('S3', 'يمين'), _P.start('S4', 'شمال'), _P.start('S5', 'قدام'), _P.start('S6', 'ورا'),
      _P.m('M1'), _P.m('M2'), _P.m('M3'), _mach('crane', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.rev('K1', 'K2'), ..._PW.om('F2', 'M1'),
      ..._PW.qk('K3'), ..._PW.kk('K3', 'K4'), ..._PW.rev('K3', 'K4'), ..._PW.om('F3', 'M2'),
      ..._PW.qk('K5'), ..._PW.kk('K5', 'K6'), ..._PW.rev('K5', 'K6'), ..._PW.om('F4', 'M3'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 F3.95|F3.96 F4.95|F4.96 S0.11|S0.12 S1.13|S1.13 S2.13|S2.13 S3.13|S3.13 S4.13|S4.13 S5.13|S5.13 S6.13|'
          'S1.14 W1.S11|W1.S12 K2.21|K2.22 K1.A1|S2.14 W1.S21|W1.S22 K1.21|K1.22 K2.A1|'
          'S3.14 W1.S41|W1.S42 K4.21|K4.22 K3.A1|S4.14 W1.S31|W1.S32 K3.21|K3.22 K4.A1|'
          'S5.14 W1.S61|W1.S62 K6.21|K6.22 K5.A1|S6.14 W1.S51|W1.S52 K5.21|K5.22 K6.A1'),
      ..._n(['K1.A2', 'K2.A2', 'K3.A2', 'K4.A2', 'K5.A2', 'K6.A2'])],
    tasks: [_tPower, SimTask('ارفع الخطاف لفوق بـS1 لحد ما مفتاح الحد B1 يوقفه', (l) => _sw(l, 0) && !isOn(l, 'K1')),
      SimTask('ودّي العربة يمين بـS3 لحد B4', (l) => _sw(l, 3) && !isOn(l, 'K3')),
      SimTask('حرّك الكوبري لقدام بـS5 لحد B6', (l) => _sw(l, 5) && !isOn(l, 'K5')),
      SimTask('نزّل الخطاف بـS2 لحد B2', (l) => _sw(l, 1) && !isOn(l, 'K2'))],
  ),
  // 7 — drying oven: heaters with thermostat, fan with off-delay run-on
  Circuit(
    id: 'l_oven', group: 'خطوط الإنتاج', title: 'فرن تجفيف: سخانات بثرموستات، ومروحة تكمّل بعد الإطفاء', short: 'فرن تجفيف',
    desc: 'فرن بيجفف ألواح الدهان. S1 بيمسك الريليه KA1. نقطة KA1 بتشغّل التايمر KT1 (تأخير فصل) ونقطته 15-18 بتشغّل كونتاكتور المروحة K1 على طول. '
        'والسخانات E1 بتشتغل من KA1 بس لو المروحة شغالة (نقطة K1 13-14) والثرموستات B1 مقفول. لما توقف بـS0 السخانات تفصل فورًا، والمروحة تكمّل 8 ثواني تبرّد السخانات وبعدين تقف لوحدها.',
    tip: 'التايمر هنا تأخير فصل (OFF delay): نقطته 15-18 بتقفل أول ما الملف يتغذى، وبتفضل مقفولة الوقت المضبوط بعد ما الملف يفصل. وتغذية نقطته من قبل S0 عشان تفضل شغالة بعد الإيقاف.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.ka('KA1'), _P.kt('KT1', 'off', 8), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'),
      _P.lamp('H1', 'y', 'سخانات'), _P.lamp('H2', 'g', 'مروحة'), _P.m('M1'), _mach('oven', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KA1.A1|S0.12 KA1.21|KA1.24 KT1.A1|F2.96 KT1.15|KT1.18 K1.A1|K1.A1 H2.X1|'
          'KA1.24 K1.13|K1.14 W1.S11|W1.S12 W1.A1|W1.A1 H1.X1'),
      ..._n(['KA1.A2', 'KT1.A2', 'K1.A2', 'W1.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, SimTask('شغّل الفرن بـS1: المروحة والسخانات يشتغلوا', (l) => motorRunning(l, 'M1') && _cv(l, 'E1')),
      SimTask('استنى الفرن يسخن: الثرموستات B1 يفصل السخانات', (l) => _sw(l, 0) && !_cv(l, 'E1')),
      SimTask('وقّف بـS0: السخانات تفصل والمروحة تكمّل', (l) => !isOn(l, 'KA1') && motorRunning(l, 'M1')),
      _stop('المروحة تقف لوحدها بعد وقت التايمر', 'M1')],
  ),
  // 8 — dough mixer, automatic reversing by two timers, guard switch
  Circuit(
    id: 'l_mixer', group: 'خطوط الإنتاج', title: 'خلاط عجين: يعكس اتجاهه لوحده بتايمرين، ويقف لو الغطا اترفع', short: 'خلاط عجين',
    desc: 'خلاط في مخبز. S1 بيمسك الريليه KA1 بشرط غطا الأمان نازل (B1). K1 بيلفّ يمين، والتايمر KT1 بعد 4 ثواني يشغّل الريليه KA2 فيفصل K1 ويشغّل K2 شمال. '
        'KA2 ماسك على نفسه لحد ما التايمر KT2 يخلص، فيرجع K1 يمين، والدورة تتكرر لحد ما توقف بـS0 أو ترفع الغطا.',
    tip: 'KA2 هو ذاكرة الاتجاه: نقطته المقفولة على K1 والمفتوحة على K2. وكل تايمر بيتغذى من نقطة الكونتاكتور بتاعه، فبيبدأ يعدّ من أول ما الاتجاه ده يشتغل.',
    mech: const [['K1', 'K2']],
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2'), _P.ka('KA1'), _P.ka('KA2'), _P.kt('KT1', 'on', 4), _P.kt('KT2', 'on', 4),
      _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'يمين'), _P.lamp('H2', 'b', 'شمال'), _P.m('M1'), _mach('mixer', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.rev('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 W1.S13|W1.S14 KA1.A1|S0.12 KA1.21|'
          'KA1.24 KA2.11|KA2.12 K2.21|K2.22 K1.A1|K1.A1 H1.X1|KA2.14 K1.21|K1.22 K2.A1|K2.A1 H2.X1|'
          'KA1.24 K1.13|K1.14 KT1.A1|K1.13 KT1.15|KT1.18 KA2.A1|KA1.24 K2.13|K2.14 KT2.A1|KA1.24 KA2.21|KA2.24 KT2.15|KT2.16 KA2.A1'),
      ..._n(['KA1.A2', 'KA2.A2', 'K1.A2', 'K2.A2', 'KT1.A2', 'KT2.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, SimTask('شغّل الخلاط بـS1: يلف يمين', (l) => isOn(l, 'K1') && motorRunning(l, 'M1')),
      SimTask('بعد التايمر KT1 يعكس ويلف شمال', (l) => isOn(l, 'K2')), SimTask('وبعد KT2 يرجع يمين تاني لوحده', (l) => isOn(l, 'K1') && !isOn(l, 'KA2')),
      SimTask('ارفع غطا الأمان (دوس على الخلاط): يقف على طول', (l) => !_sw(l, 0) && !isOn(l, 'KA1') && !isOn(l, 'K1') && !isOn(l, 'K2'))],
  ),
  // 9 — bottle filling
  Circuit(
    id: 'l_fill', group: 'خطوط الإنتاج', title: 'خط تعبئة زجاجات: الفوتوسل يوقف السير والصمام يملا لحد حساس المستوى', short: 'تعبئة زجاجات',
    desc: 'خط تعبئة مية. KA0 بيمسك تشغيل الخط. لما الفوتوسل B1 يشوف زجاجة تحت البزبوز يشغّل الريليه KA1: نقطته المقفولة توقف السير K1، والمفتوحة تفتح صمام التعبئة Y1. '
        'لما حساس المستوى B2 يحس إن الزجاجة اتملت يقفل الصمام، ونقطته المفتوحة تشغّل السير تاني فالزجاجة تمشي.',
    tip: 'نقطة B2 المفتوحة على التوازي مع نقطة KA1 المقفولة: من غيرها الزجاجة المليانة تفضل واقفة تحت البزبوز والخط يقف على طول.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.ka('KA0'), _P.ka('KA1'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'السير'),
      _P.m('M1'), _mach('fill', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KA0.11|S1.14 KA0.14|KA0.14 KA0.A1|S0.12 KA0.21|KA0.24 KA1.11|KA1.12 K1.A1|KA0.24 W1.S23|W1.S24 K1.A1|K1.A1 H1.X1|'
          'S0.12 W1.S13|W1.S14 KA1.A1|S0.12 KA1.21|KA1.24 W1.S21|W1.S22 W1.A1'),
      ..._n(['KA0.A2', 'KA1.A2', 'K1.A2', 'H1.X2', 'W1.A2'])],
    tasks: [_tPower, _run('شغّل الخط بـS1', 'M1'), SimTask('زجاجة توصل تحت البزبوز: السير يقف والصمام Y1 يفتح', (l) => !isOn(l, 'K1') && _cv(l, 'Y1')),
      SimTask('استنى أول زجاجة تتملي وتمشي', (l) => _count(l, 'زجاجات مليانة') >= 1), _stop('وقّف الخط بـS0', 'M1')],
  ),
  // 10 — carton sorting
  Circuit(
    id: 'l_sort', group: 'خطوط الإنتاج', title: 'فرز كراتين: الحساس الحثي يشغّل البستم ويزق المعدن في الصندوق', short: 'فرز كراتين',
    desc: 'سير عليه كراتين معدن وبلاستيك. السير بيشتغل بالإمساك الذاتي K1. ومن نقطة K1 المساعدة 53-54 والحساس الحثي B2 بيتغذى ملف صمام البستم Y1: '
        'أي كرتونة معدن توصل قدام البستم يزقها في صندوق المعادن، والبلاستيك يكمّل لآخر السير.',
    tip: 'البستم بيتغذى من نقطة السير، فلو السير واقف البستم مش هيضرب حتى لو فيه معدن قدامه.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'السير'), _P.m('M1'), _mach('sort', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 K1.13|S1.14 K1.14|K1.14 K1.A1|K1.A1 H1.X1|S0.12 K1.53|K1.54 W1.S23|W1.S24 W1.A1'),
      ..._n(['K1.A2', 'H1.X2', 'W1.A2'])],
    tasks: [_tPower, _run('شغّل السير بـS1', 'M1'), SimTask('أول كرتونة معدن تتزق في الصندوق', (l) => _count(l, 'معدن اتفرز') >= 1), _stop('وقّف السير بـS0', 'M1')],
  ),
  // 11 — water tank with duty and standby pumps
  Circuit(
    id: 'l_tank2', group: 'خطوط الإنتاج', title: 'تانك مية بطلمبتين: عوامات، وطلمبة احتياطي تشتغل لو الأساسية فصلت', short: 'تانك بطلمبتين',
    desc: 'تانك مية المصنع والمصنع بيسحب منه على طول. العوامة الواطية B1 (نقطتها المقفولة) بتشغّل الريليه KA1 لما المية توطى، وKA1 ماسك على نفسه لحد ما العوامة العالية B2 تفصله. '
        'KA1 بيشغّل الطلمبة الأساسية K1 من خلال نقطة الأوفرلود F2 95-96. ولو F2 فصل، نقطته 97-98 تشغّل الطلمبة الاحتياطي K2 مكانها وتنوّر لمبة العطل.',
    tip: 'الإمساك هنا على التوازي مع العوامة الواطية بس، والعوامة العالية على التوالي مع الملف: كده التانك يتملى من 25% لـ85% ومايفضلش يفصل ويوصل.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2'), _P.ol('F3', 'K2'), _P.ka('KA1'), _P.stop('S0', 'إيقاف'), _P.lamp('H1', 'g', 'طلمبة 1'),
      _P.lamp('H2', 'g', 'طلمبة 2'), _P.lamp('H3', 'y', 'عطل 1'), _P.m('M1'), _P.m('M2'), _mach('tank2', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.qk('K2'), ..._PW.om('F2', 'M1'), ..._PW.om('F3', 'M2'), ..._PW.ctl(),
      ...W('F1.2 S0.11|S0.12 W1.S11|W1.S11 KA1.11|KA1.14 W1.S12|W1.S12 W1.S21|W1.S22 KA1.A1|S0.12 KA1.21|KA1.24 F2.95|KA1.24 F2.97|F2.96 K1.A1|K1.A1 H1.X1|'
          'F2.98 F3.95|F2.98 H3.X1|F3.96 K2.A1|K2.A1 H2.X1'),
      ..._n(['KA1.A2', 'K1.A2', 'K2.A2', 'H1.X2', 'H2.X2', 'H3.X2'])],
    tasks: [_tPower, SimTask('المية بتوطى: لما توصل للعوامة الواطية الطلمبة 1 تشتغل', (l) => motorRunning(l, 'M1')),
      SimTask('التانك يتملى لحد العوامة العالية والطلمبة تقف', (l) => _sw(l, 1) && !isOn(l, 'K1')),
      SimTask('اضغط اختبار الأوفرلود F2: المرة الجاية الطلمبة 2 هي اللي تشتغل', (l) => l['F2'].s.trip && motorRunning(l, 'M2'))],
  ),
  // 12 — bottle washer: three timed steps
  Circuit(
    id: 'l_washer', group: 'خطوط الإنتاج', title: 'غسالة زجاجات: غسيل ثم شطف ثم تنشيف بتلات تايمرات', short: 'غسالة زجاجات',
    desc: 'ماكينة بتغسل الزجاجات على 3 خطوات، كل خطوة 4 ثواني. S1 بيمسك الريليه KA1 بشرط الباب مقفول (B1). KA1 بيشغّل KT1، ونقطة KT1 المقفولة بتفتح صمام الغسيل Y1. '
        'لما KT1 يخلص يفصل Y1 ويشغّل KT2 وصمام الشطف Y2، وبعده KT3 ومروحة التنشيف Y3. ولما KT3 يخلص نقطته المقفولة تفك إمساك KA1 فالدورة تخلص وكل حاجة ترجع.',
    tip: 'ده تتابع خطوات: كل تايمر بيتغذى من النقطة المفتوحة 15-18 للي قبله، ونقطته المقفولة 15-16 هي اللي بتشغّل خطوته. فمستحيل خطوتين يشتغلوا مع بعض.',
    parts: [() => Comp('SUP', 'sup'), () => Comp('F1', 'mcb1'), _P.ka('KA1'), _P.kt('KT1', 'on', 4), _P.kt('KT2', 'on', 4), _P.kt('KT3', 'on', 4),
      _P.stop('S0', 'إيقاف'), _P.start('S1', 'بدء الدورة'), _P.lamp('H1', 'g', 'الدورة شغالة'), _mach('washer')],
    wires: [..._PW.ctl(),
      ...W('F1.2 S0.11|S0.12 KT3.15|KT3.16 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 W1.S13|W1.S14 KA1.A1|KA1.A1 H1.X1|S0.12 KA1.21|KA1.24 KT1.A1|KA1.24 KT1.15|KT1.16 W1.A1|'
          'KT1.18 KT2.A1|KT1.18 KT2.15|KT2.16 W1.A3|KT2.18 KT3.A1|KT2.18 W1.A5'),
      ..._n(['KA1.A2', 'KT1.A2', 'KT2.A2', 'KT3.A2', 'W1.A2', 'W1.A4', 'W1.A6', 'H1.X2'])],
    tasks: [_tPower, SimTask('ابدأ الدورة بـS1: صمام الغسيل Y1 يفتح', (l) => _cv(l, 'Y1')), SimTask('بعد KT1: الغسيل يقفل والشطف Y2 يفتح', (l) => _cv(l, 'Y2') && !_cv(l, 'Y1')),
      SimTask('بعد KT2: التنشيف Y3', (l) => _cv(l, 'Y3') && !_cv(l, 'Y2')), SimTask('الدورة تخلص لوحدها وكل حاجة تفصل', (l) => _count(l, 'دورات غسيل') >= 1 && !isOn(l, 'KA1'))],
  ),
  // 13 — 3-floor goods lift
  Circuit(
    id: 'l_lift', group: 'خطوط الإنتاج', title: 'أسانسير بضاعة 3 أدوار: طلب من كل دور والكابينة تقف عند الدور المطلوب', short: 'أسانسير بضاعة',
    desc: 'أسانسير بضاعة في مخزن. زراير الطلب S1 (أرضي) وS2 (أول) وS3 (تاني) بتمسك الريليهات KA1 وKA2 وKA3، وكل طلب بيتفصل لوحده لما الكابينة توصل دوره (حساس الدور B1 وB2 وB3). '
        'طلب التاني دايمًا طلوع K1، وطلب الأرضي دايمًا نزول K2. وطلب الأول طلوع لو الكابينة في الأرضي ونزول لو في التاني، ونقطة الكونتاكتور بتمسك الاتجاه لحد ما توصل.',
    tip: 'حساس الدور المقفول على التوالي مع ملف ريليه الطلب: لو الكابينة أصلًا في الدور ده الطلب ميتمسكش. وانترلوك بين K1 وK2 كهربائي وميكانيكي.',
    mech: const [['K1', 'K2']],
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2'), _P.ka('KA1'), _P.ka('KA2'), _P.ka('KA3'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'أرضي'),
      _P.start('S2', 'أول'), _P.start('S3', 'تاني'), _P.lamp('H1', 'g', 'طالع'), _P.lamp('H2', 'b', 'نازل'), _P.m('M1'), _mach('lift', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.rev('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 W1.S11|W1.S12 KA1.A1|'
          'S1.13 S2.13|S2.13 KA2.11|S2.14 KA2.14|KA2.14 W1.S21|W1.S22 KA2.A1|S2.13 S3.13|S3.13 KA3.11|S3.14 KA3.14|KA3.14 W1.S31|W1.S32 KA3.A1|'
          'S3.13 KA1.21|KA1.21 KA2.21|KA2.21 KA3.21|'
          'KA3.24 K2.21|KA2.24 W1.S13|W1.S14 K2.21|KA2.24 K1.13|K1.14 K2.21|K2.22 K1.A1|K1.A1 H1.X1|'
          'KA1.24 K1.21|KA2.24 W1.S33|W1.S34 K1.21|KA2.24 K2.13|K2.14 K1.21|K1.22 K2.A1|K2.A1 H2.X1'),
      ..._n(['KA1.A2', 'KA2.A2', 'KA3.A2', 'K1.A2', 'K2.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, SimTask('اطلب الدور التاني بـS3: الكابينة تطلع وتقف عنده', (l) => _sw(l, 2) && motorStopped(l, 'M1')),
      SimTask('اطلب الدور الأول بـS2: تنزل وتقف عنده', (l) => _sw(l, 1) && motorStopped(l, 'M1') && !isOn(l, 'KA2')),
      SimTask('اطلب الأرضي بـS1', (l) => _sw(l, 0) && motorStopped(l, 'M1') && !isOn(l, 'KA1'))],
  ),
  // 14 — automatic hydraulic press
  Circuit(
    id: 'l_hpress', group: 'خطوط الإنتاج', title: 'مكبس هيدروليك: طلمبة زيت، وسولونويد نزول وطلوع، وبريشر سويتش', short: 'مكبس هيدروليك',
    desc: 'مكبس هيدروليك. S1 بيشغّل طلمبة الزيت K1 بإمساك ذاتي، ومن نقطتها بتتغذى دايرة الكبس فالمكبس مايتحركش والطلمبة واقفة. '
        'S2 بيمسك الريليه KA1 فسولونويد النزول Y1 يفتح، لحد ما البريشر سويتش B2 يحس إن الضغط وصل على القطعة: يفصل KA1 ويشغّل KA2 فسولونويد الطلوع Y2 يفتح، '
        'وKA2 ماسك لحد ما الكباس يوصل فوق ومفتاح الحد B1 يفصله.',
    tip: 'نقطة البريشر سويتش المقفولة في دايرة النزول والمفتوحة في دايرة الطلوع: نفس الحساس بيقفل خطوة ويبدأ اللي بعدها.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.ka('KA1'), _P.ka('KA2'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'الطلمبة'), _P.start('S2', 'كبس'),
      _P.lamp('H1', 'g', 'الطلمبة'), _P.m('M1'), _mach('hpress', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 K1.13|S1.14 K1.14|K1.14 K1.A1|K1.A1 H1.X1|'
          'K1.14 S2.13|S2.13 KA1.11|S2.14 KA1.14|KA1.14 W1.S21|W1.S22 KA1.A1|S2.13 KA1.21|KA1.24 W1.A1|'
          'KA1.21 W1.S23|W1.S23 KA2.11|W1.S24 KA2.14|KA2.14 W1.S11|W1.S12 KA2.A1|W1.S23 KA2.21|KA2.24 W1.A3'),
      ..._n(['K1.A2', 'KA1.A2', 'KA2.A2', 'W1.A2', 'W1.A4', 'H1.X2'])],
    tasks: [_tPower, _run('شغّل طلمبة الزيت بـS1', 'M1'), SimTask('اضغط S2: سولونويد النزول Y1 يفتح والكباس ينزل', (l) => _cv(l, 'Y1')),
      SimTask('لما الضغط يوصل (B2) الكباس يرجع لفوق بـY2', (l) => _cv(l, 'Y2') && !_cv(l, 'Y1')),
      SimTask('الكباس يوصل فوق (B1) ويقف', (l) => _sw(l, 0) && !_cv(l, 'Y2') && _count(l, 'قطع اتكبست') >= 1)],
  ),
  // 15 — packing line: three belts, sequential start, reverse stop, E-stop, signal tower
  Circuit(
    id: 'l_line3', group: 'خطوط الإنتاج', title: 'خط تغليف كامل: 3 سيور بتشتغل بالتتابع وتقف بالعكس، وطوارئ وبرج إشارة', short: 'خط تغليف كامل',
    desc: 'تلات سيور ورا بعض: M1 سير التغذية، وM2 النص، وM3 الأخير. السيور بتشتغل من الآخر للأول عشان الكراتين متتكومش: K3 على طول، وK2 بعد 3 ثواني (KT1)، وK1 بعد 6 ثواني (KT2). '
        'وبتقف بالعكس: K1 فورًا، وK2 بعد 3 ثواني (KT3 تأخير فصل)، وK3 بعد 6 (KT4 تأخير فصل). الطوارئ S00 بتفصل كله فورًا، والأوفرلودات التلاتة على التوالي، ولمبة العطل الحمرا من نقطهم 97-98.',
    tip: 'التايمرات الأربعة ملفاتهم متسلسلة من نقطة KA0. ونقط التايمرات بتاعة تأخير الفصل متغذية من قبل S0، عشان تكمّل تعدّ بعد الإيقاف.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2'), _P.ol('F3', 'K2'), _P.k('K3'), _P.ol('F4', 'K3'), _P.ka('KA0'),
      _P.kt('KT1', 'on', 3), _P.kt('KT2', 'on', 6), _P.kt('KT3', 'off', 3), _P.kt('KT4', 'off', 6),
      _P.stop('S00', 'طوارئ'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'الخط شغال'), _P.lamp('H2', 'y', 'السير الأخير'), _P.lamp('H3', 'r', 'عطل'),
      _P.m('M1'), _P.m('M2'), _P.m('M3'), _mach('line3', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.qk('K2'), ..._PW.qk('K3'), ..._PW.om('F2', 'M1'), ..._PW.om('F3', 'M2'), ..._PW.om('F4', 'M3'), ..._PW.ctl(),
      ...W('F1.2 S00.11|S00.12 F2.95|F2.96 F3.95|F3.96 F4.95|F4.96 S0.11|S0.12 S1.13|S1.13 KA0.11|S1.14 KA0.14|KA0.14 KA0.A1|S0.12 KA0.21|'
          'KA0.24 KT1.A1|KT1.A1 KT2.A1|KT2.A1 KT3.A1|KT3.A1 KT4.A1|'
          'F4.96 KT4.15|KT4.18 K3.A1|K3.A1 H2.X1|F4.96 KT3.15|KT3.18 KT1.15|KT1.18 K2.A1|KT3.18 K2.13|K2.14 K2.A1|KA0.24 KT2.15|KT2.18 K1.A1|K1.A1 H1.X1|'
          'F1.2 F2.97|F2.97 F3.97|F3.97 F4.97|F2.98 H3.X1|F3.98 H3.X1|F4.98 H3.X1'),
      ..._n(['KA0.A2', 'KT1.A2', 'KT2.A2', 'KT3.A2', 'KT4.A2', 'K1.A2', 'K2.A2', 'K3.A2', 'H1.X2', 'H2.X2', 'H3.X2'])],
    tasks: [_tPower, SimTask('شغّل الخط بـS1: السير الأخير M3 يبدأ الأول', (l) => isOn(l, 'K3') && !isOn(l, 'K2')),
      SimTask('بعده سير النص M2', (l) => isOn(l, 'K2') && !isOn(l, 'K1')), SimTask('وبعدين سير التغذية M1', (l) => isOn(l, 'K1')),
      SimTask('استنى أول كرتونة توصل آخر الخط', (l) => _count(l, 'كراتين اتغلفت') >= 1),
      SimTask('وقّف بـS0: سير التغذية يقف الأول', (l) => !isOn(l, 'K1') && isOn(l, 'K2') && isOn(l, 'K3')),
      SimTask('والباقي يقف بالعكس: M2 وبعده M3', (l) => !isOn(l, 'K2') && !isOn(l, 'K3'))],
  ),
  Circuit(
    id: 'l_sort3', group: 'خطوط الإنتاج', title: 'فرز القطع حسب الحجم إلى 3 مقاسات بثلاث خلايا ضوئية وبستمين', short: 'فرز 3 مقاسات',
    desc: 'السير K1 بإمساك ذاتي. الخلية العالية B1 لا تقطعها إلا القطعة الكبيرة، فتغذي مؤقت تأخير الفصل KT1 الذي يشغّل بستم الكبير Y1. والخلية المتوسطة B2 تقطعها القطعة المتوسطة فتشغّل KT2 وبستم المتوسط Y2. '
        'أما الصغيرة فلا تقطع أيًّا منهما وتكمل إلى صندوق النهاية أمام الخلية المنخفضة B3.',
    tip: 'القطعة تخرج من شعاع الخلية بمجرد أن يبدأ البستم دفعها، فلو شغّلت البستم من الخلية مباشرة لرجع في منتصف الشوط وترك القطعة على حافة السير. لذلك يمسك مؤقت تأخير الفصل البستم حتى يكمل شوطه.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.kt('KT1', 'off', 0.8), _P.kt('KT2', 'off', 0.8), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'),
      _P.lamp('H1', 'g', 'السير'), _P.m('M1'), _mach('sort3', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 K1.13|S1.14 K1.14|K1.14 K1.A1|K1.A1 H1.X1|'
          'S0.12 K1.53|K1.54 W1.S13|W1.S14 KT1.A1|K1.54 W1.S23|W1.S24 KT2.A1|F2.96 KT1.15|KT1.18 W1.A1|F2.96 KT2.15|KT2.18 W1.A3'),
      ..._n(['K1.A2', 'H1.X2', 'KT1.A2', 'KT2.A2', 'W1.A2', 'W1.A4'])],
    tasks: [_tPower, _run('شغّل السير بالضاغط S1', 'M1'), SimTask('أول قطعة كبيرة يدفعها Y1 إلى صندوقها', (l) => _count(l, 'كبيرة فُرزت') >= 1),
      SimTask('أول قطعة متوسطة يدفعها Y2', (l) => _count(l, 'متوسطة فُرزت') >= 1), SimTask('أول قطعة صغيرة تصل إلى صندوق النهاية', (l) => _count(l, 'صغيرة وصلت') >= 1),
      _stop('أوقف السير بالضاغط S0', 'M1')],
  ),
  Circuit(
    id: 'l_pack2', group: 'خطوط الإنتاج', title: 'خط تعبئة وتغليف بسيرين وعداد: كل 6 منتجات تملأ كرتونة ثم يتحرك سير الكراتين', short: 'تعبئة وتغليف بعداد',
    desc: 'KA1 مرحّل تشغيل الخط، والخلية B2 تشغّل المرحّل KA2 ما دامت الكرتونة في مكان التعبئة. سير المنتجات K1 يعمل والكرتونة في مكانها (KA2 21-24) والعداد لم يكمل (KC1 15-16). كل منتج يسقط يقطع الخلية B1 فيعطي العداد نبضة. '
        'عند 6 يقف K1 وتُغلق KC1 15-18 فيعمل سير الكراتين K2. وحين تغادر الكرتونة الممتلئة ينفصل KA2، فتُبقي نقطته 11-12 السير K2 يعمل، وتصفّر نقطته 21-22 مع K2 53-54 العداد، حتى تصل الكرتونة الفارغة التالية فيعود KA2 ويقف K2 ويعمل K1.',
    tip: 'لماذا المرحّل KA2؟ لأن للخلية نقطة مغلقة واحدة، ولو وصلنا منها K2 والتصفير معًا لعاد التيار من نقطة العداد 15-18 عبر طرف K2 إلى التصفير فيتصفّر العداد فور اكتماله. نقطتا KA2 المنفصلتان تمنعان هذا المسار الخلفي.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2', true), _P.ol('F3', 'K2'), _P.ka('KA1'), _P.ka('KA2'), _P.kc('KC1', 6), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'),
      _P.lamp('H1', 'g', 'الخط يعمل'), _P.lamp('H2', 'y', 'سير الكراتين'), _P.m('M1'), _P.m('M2'), _mach('pack2', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.qk('K2'), ..._PW.om('F2', 'M1'), ..._PW.om('F3', 'M2'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 F3.95|F3.96 S0.11|S0.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KA1.A1|KA1.A1 H1.X1|'
          'S0.12 KA1.21|KA1.24 W1.S23|W1.S24 KA2.A1|KA1.24 KA2.21|KA2.24 KC1.15|KC1.16 K2.21|K2.22 K1.A1|KC1.18 K2.A1|K2.A1 H2.X1|'
          'KA1.24 KA2.11|KA2.12 K2.A1|KA2.22 K2.53|K2.54 KC1.R|KA1.24 W1.S13|W1.S14 KC1.A1'),
      ..._n(['KA1.A2', 'KA2.A2', 'H1.X2', 'K1.A2', 'K2.A2', 'KC1.A2', 'H2.X2'])],
    tasks: [_tPower, SimTask('شغّل الخط بالضاغط S1: سير الكراتين يحضر أول كرتونة', (l) => isOn(l, 'KA1') && motorRunning(l, 'M2')),
      SimTask('الكرتونة في مكانها: سير المنتجات يعمل', (l) => motorRunning(l, 'M1') && !isOn(l, 'K2')),
      SimTask('بعد 6 منتجات يقف سير المنتجات ويتحرك سير الكراتين', (l) => (l.byId('KC1')?.s.sw ?? false) || (_count(l, 'كرتونة كاملة') >= 1)),
      SimTask('أول كرتونة كاملة تخرج إلى طاولة البكرات', (l) => _count(l, 'كرتونة كاملة') >= 1),
      SimTask('أوقف الخط بالضاغط S0', (l) => !isOn(l, 'KA1') && motorStopped(l, 'M1') && motorStopped(l, 'M2'))],
  ),
  Circuit(
    id: 'l_cutter', group: 'خطوط الإنتاج', title: 'ماكينة قص أطوال ثابتة: تغذية حتى المصد ثم قص، وعداد يوقف الدفعة', short: 'قص أطوال ثابتة',
    desc: 'KA1 تشغيل آلي. البكرات K1 تدفع الشريط ما دام مصد الطول B1 لم يُلمس ولم يبدأ القص (KA2 21-22). عند لمس B1 يقف K1 ويعمل مرحّل القص KA2 ومعه صمام السكين Y1، ويمسك KA2 على نفسه حتى يصل السكين إلى أسفل (B2) فيرجع. '
        'كل نزول للسكين نبضة للعداد KC1، وعند 5 قطع تُفتح KC1 15-16 فينفصل KA1 وتضيء H2. والضاغط S2 يصفّر العداد لدفعة جديدة.',
    tip: 'لماذا يمسك KA2 على نفسه؟ لأن القطعة تسقط فور القص فينفصل B1 قبل أن يصل السكين إلى نهاية شوطه.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.ka('KA1'), _P.ka('KA2'), _P.kc('KC1', 5), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.start('S2', 'تصفير'),
      _P.lamp('H1', 'g', 'يعمل'), _P.lamp('H2', 'y', 'الدفعة اكتملت'), _P.m('M1'), _mach('cutter', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 KC1.15|KC1.16 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KA1.A1|KA1.A1 H1.X1|KC1.18 H2.X1|'
          'S0.12 KA1.21|KA1.24 W1.S11|W1.S12 KA2.21|KA2.22 K1.A1|KA1.24 W1.S13|W1.S14 W1.S21|KA1.24 KA2.11|KA2.14 W1.S21|W1.S22 KA2.A1|KA2.A1 W1.A1|'
          'KA1.24 W1.S23|W1.S24 KC1.A1|F2.96 S2.13|S2.14 KC1.R'),
      ..._n(['KA1.A2', 'KA2.A2', 'K1.A2', 'KC1.A2', 'H1.X2', 'H2.X2', 'W1.A2'])],
    tasks: [_tPower, _run('شغّل بالضاغط S1: البكرات تدفع الشريط', 'M1'), SimTask('أول قطعة تُقص بالطول الصحيح', (l) => _count(l, 'قطع بطول صحيح') >= 1),
      SimTask('بعد 5 قطع تقف الماكينة وتضيء H2', (l) => (l.byId('KC1')?.s.sw ?? false) && !isOn(l, 'KA1')), SimTask('صفّر العداد بالضاغط S2', (l) => l['KC1'].s.cnt == 0),
      _run('ابدأ دفعة جديدة بالضاغط S1', 'M1')],
  ),
  Circuit(
    id: 'l_punch', group: 'خطوط الإنتاج', title: 'مكبس تخريم ببستم مزدوج الفعل: ضربات متكررة تلقائيًا تقف عند العدد المضبوط', short: 'مكبس تخريم بعدد ضربات',
    desc: 'KA1 مرحّل الدورة. KA2 ذاكرة الاتجاه: يعمل حين يكون المكبس أعلى (B1) ويمسك على نفسه حتى يصل إلى أسفل (B2). نقطة KA2 المفتوحة تشغّل صمام النزول Y1 ونقطته المغلقة صمام الصعود Y2. '
        'كل وصول إلى أسفل نبضة للعداد، وعند 4 ثقوب تُفتح KC1 15-16 فينفصل KA1، فيصعد المكبس ويقف أعلى. والضاغط S2 يصفّر العداد لورقة جديدة.',
    tip: 'الصمام مزدوج الملفين لا يرجع بياي، فلا بد أن يُغذّى ملف الصعود ليعود المكبس. لذلك Y2 متغذٍّ من نقطة KA2 المغلقة دائمًا.',
    parts: [() => Comp('SUP', 'sup'), () => Comp('F1', 'mcb1'), _P.ka('KA1'), _P.ka('KA2'), _P.kc('KC1', 4), _P.stop('S0', 'إيقاف'), _P.start('S1', 'دورة'), _P.start('S2', 'ورقة جديدة'),
      _P.lamp('H1', 'g', 'يعمل'), _P.lamp('H2', 'y', 'اكتمل العدد'), _mach('punch')],
    wires: [..._PW.ctl(),
      ...W('F1.2 S0.11|S0.12 KC1.15|KC1.16 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KA1.A1|KA1.A1 H1.X1|KC1.18 H2.X1|'
          'S0.12 KA1.21|KA1.24 W1.S13|W1.S14 W1.S21|KA1.24 KA2.11|KA2.14 W1.S21|W1.S22 KA2.A1|S0.12 KA2.21|KA2.24 W1.A1|KA2.22 W1.A3|'
          'KA1.24 W1.S23|W1.S24 KC1.A1|F1.2 S2.13|S2.14 KC1.R'),
      ..._n(['KA1.A2', 'KA2.A2', 'KC1.A2', 'H1.X2', 'H2.X2', 'W1.A2', 'W1.A4'])],
    tasks: [_tPower, SimTask('اضغط S1: المكبس ينزل', (l) => _cv(l, 'Y1')), SimTask('يعود وحده ويتكرر حتى 4 ثقوب ثم يقف أعلى', (l) => (l.byId('KC1')?.s.sw ?? false) && _sw(l, 0) && !isOn(l, 'KA1')),
      SimTask('ضع ورقة جديدة: صفّر العداد بالضاغط S2', (l) => l['KC1'].s.cnt == 0), SimTask('ابدأ الورقة الجديدة بالضاغط S1', (l) => isOn(l, 'KA1'))],
  ),
  Circuit(
    id: 'l_shutter', group: 'خطوط الإنتاج', title: 'باب رول للمخزن: فتح وغلق بمفتاحي حد، وإغلاق تلقائي بمؤقت، وخلية أمان تعكس الحركة', short: 'باب رول بخلية أمان',
    desc: 'K1 فتح (صعود) وK2 غلق (نزول) بمنع تداخل كهربائي وميكانيكي. يقف الفتح عند B1 والغلق عند B2. وحين يكتمل الفتح يغذي B1 المؤقت KT1، وبعد 8 ثوانٍ تشغّل نقطته 15-18 الغلق وحده. '
        'خلية الأمان B3: نقطتها المغلقة على التوالي مع K2 فتوقف النزول، ونقطتها المفتوحة على التوازي مع ضاغط الفتح فتعيد فتح الباب إذا قُطع الشعاع.',
    tip: 'إذا بقيت سيارة تحت الباب فإن KT1 يظل منتهيًا لكن B3 يمنع الغلق، فيُغلق الباب وحده بمجرد خروجها.',
    mech: const [['K1', 'K2']],
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.k('K2', true), _P.kt('KT1', 'on', 8), _P.stop('S0', 'إيقاف'), _P.start('S1', 'فتح'), _P.start('S2', 'غلق'),
      _P.lamp('H1', 'y', 'الباب يتحرك'), _P.m('M1'), _mach('shutter', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.rev('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 K1.13|S1.13 W1.S33|S1.14 W1.S11|K1.14 W1.S11|W1.S34 W1.S11|W1.S12 K2.21|K2.22 K1.A1|'
          'S0.12 S2.13|S2.13 K2.13|S2.13 KT1.15|S2.14 W1.S21|K2.14 W1.S21|KT1.18 W1.S21|W1.S22 W1.S31|W1.S32 K1.21|K1.22 K2.A1|'
          'S0.12 W1.S13|W1.S14 KT1.A1|S0.12 K1.53|K1.54 H1.X1|S0.12 K2.53|K2.54 H1.X1'),
      ..._n(['K1.A2', 'K2.A2', 'KT1.A2', 'H1.X2'])],
    tasks: [_tPower, SimTask('افتح بالضاغط S1 حتى يقف الباب عند B1', (l) => _sw(l, 0) && !isOn(l, 'K1')), SimTask('انتظر: يُغلق وحده بعد 8 ثوانٍ', (l) => isOn(l, 'K2')),
      SimTask('المس الباب لتضع سيارة تحته أثناء النزول: يعود فيُفتح', (l) => _sw(l, 2) && isOn(l, 'K1')),
      SimTask('المس الباب مرة أخرى لتُخرج السيارة: يُغلق حتى B2', (l) => !_sw(l, 2) && _sw(l, 1))],
  ),
  Circuit(
    id: 'l_traffic', group: 'خطوط الإنتاج', title: 'إشارة مرور لتقاطع طريقين بأربعة مؤقتات في حلقة', short: 'إشارة مرور',
    desc: 'المؤقتات الأربعة متتابعة: KT1 مدة أخضر الطريق أ، ثم KT2 أصفره، ثم KT3 أخضر الطريق ب، ثم KT4 أصفره. وعند انتهاء KT4 يعمل KA3 فيفصل KT1 فتنهار السلسلة كلها وتبدأ من جديد. '
        'أحمر الطريق أ من نقطة KT2 15-18 مع المرحّل KA2، وأحمر الطريق ب من نقطة KA2 المغلقة.',
    tip: 'كل مؤقت له نقطة تبديل واحدة: 15-16 تضيء لمبة مرحلته ما دام يعدّ، و15-18 تغذي المؤقت التالي. لاحظ أنه لا يمكن أن يضيء الأخضران معًا.',
    parts: [() => Comp('SUP', 'sup'), () => Comp('F1', 'mcb1'), _P.ka('KA1'), _P.kt('KT1', 'on', 6), _P.kt('KT2', 'on', 2), _P.kt('KT3', 'on', 6), _P.kt('KT4', 'on', 2), _P.ka('KA2'), _P.ka('KA3'),
      _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'الإشارة تعمل'), _mach('traffic')],
    wires: [..._PW.ctl(),
      ...W('F1.2 S0.11|S0.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KA1.A1|KA1.A1 H1.X1|S0.12 KA1.21|'
          'KA1.24 KA3.11|KA3.12 KT1.A1|KA1.24 KT1.15|KT1.16 W1.A5|KT1.18 KT2.A1|KT1.18 KT2.15|KT2.16 W1.A3|'
          'KT2.18 KT3.A1|KT2.18 KT3.15|KT2.18 KA2.A1|KT2.18 W1.A1|KT3.16 W1.A11|KT3.18 KT4.A1|KT3.18 KT4.15|KT4.16 W1.A9|KT4.18 KA3.A1|'
          'KA1.24 KA2.11|KA2.12 W1.A7'),
      ..._n(['KA1.A2', 'KT1.A2', 'KT2.A2', 'KT3.A2', 'KT4.A2', 'KA2.A2', 'KA3.A2', 'H1.X2', 'W1.A2', 'W1.A4', 'W1.A6', 'W1.A8', 'W1.A10', 'W1.A12'])],
    tasks: [_tPower, SimTask('شغّل بالضاغط S1: أخضر أ وأحمر ب', (l) => _cv(l, 'G1') && _cv(l, 'R2')), SimTask('بعد 6 ثوانٍ: أصفر أ', (l) => _cv(l, 'Y1') && !_cv(l, 'G1')),
      SimTask('ثم أحمر أ وأخضر ب', (l) => _cv(l, 'R1') && _cv(l, 'G2')), SimTask('ثم أصفر ب', (l) => _cv(l, 'Y2')), SimTask('وتعود الدورة إلى أخضر أ', (l) => _cv(l, 'G1') && _count(l, 'سيارات عبرت') >= 2)],
  ),
  Circuit(
    id: 'l_chem', group: 'خطوط الإنتاج', title: 'خلاط كيماويات بثلاث مراحل: ملء حتى المستوى، ثم خلط بزمن، ثم تفريغ', short: 'خلاط 3 مراحل',
    desc: 'S1 يشغّل KA1 فيفتح صمام الملء Y1 حتى يصل السائل إلى المستوى العالي B1. عندها ينفصل KA1 ويعمل KA2 ويمسك على نفسه عبر المستوى المنخفض B2. '
        'نقطة KA2 تغذي المؤقت KT1: نقطته 15-16 تشغّل الخلاط K1 أثناء العدّ، و15-18 تفتح صمام التفريغ Y2 بعده. وحين ينخفض السائل تحت B2 ينفصل KA2 فتنتهي الدفعة.',
    tip: 'المستوى المنخفض B2 في دائرة الإمساك فقط وليس في دائرة البدء، وإلا لما أمكن أن يمسك KA2 والخزان فارغ في البداية.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.ka('KA1'), _P.ka('KA2'), _P.kt('KT1', 'on', 6), _P.stop('S0', 'إيقاف'), _P.start('S1', 'بدء دفعة'),
      _P.lamp('H1', 'g', 'دفعة جارية'), _P.m('M1'), _mach('chem', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KA1.11|S1.14 W1.S11|KA1.14 W1.S11|W1.S12 KA1.A1|KA1.A1 W1.A1|'
          'S0.12 W1.S13|W1.S14 KA2.A1|S0.12 KA2.11|KA2.14 W1.S23|W1.S24 KA2.A1|KA2.A1 H1.X1|S0.12 KA2.21|KA2.24 KT1.A1|KA2.24 KT1.15|KT1.16 K1.A1|KT1.18 W1.A3'),
      ..._n(['KA1.A2', 'KA2.A2', 'KT1.A2', 'K1.A2', 'H1.X2', 'W1.A2', 'W1.A4'])],
    tasks: [_tPower, SimTask('ابدأ دفعة بالضاغط S1: صمام الملء يفتح', (l) => _cv(l, 'Y1')), SimTask('امتلأ الخزان: يتوقف الملء ويعمل الخلاط', (l) => motorRunning(l, 'M1') && !_cv(l, 'Y1')),
      SimTask('بعد زمن الخلط: يقف الخلاط ويُفتح التفريغ', (l) => _cv(l, 'Y2') && !isOn(l, 'K1')), SimTask('تنتهي الدفعة مخلوطة جيدًا', (l) => _count(l, 'دفعات مخلوطة') >= 1 && !isOn(l, 'KA2'))],
  ),
  Circuit(
    id: 'l_comp', group: 'خطوط الإنتاج', title: 'ضاغط هواء: ستار دلتا بمفتاح ضغط يوقفه ويعيد تشغيله، وصمام تفريغ أثناء البدء', short: 'ضاغط هواء',
    desc: 'KA1 تشغيل آلي. من نقطته يمر التيار بنقطة مفتاح الضغط B1 المغلقة إلى دائرة ستار دلتا: KM1 والمؤقت معًا، وKM2 ستار ثم KM3 دلتا. صمام التفريغ Y1 مع ملف الستار، فيبدأ المحرك بلا حمل. '
        'حين يصل الضغط إلى حد الفصل تُفتح نقطة B1 فيقف الضاغط، وحين ينخفض إلى حد التوصيل تُغلق فيبدأ وحده من جديد بستار ثم دلتا.',
    tip: 'لا إمساك ذاتي على KM1 هنا: مفتاح الضغط هو الذي يشغّله ويوقفه، وKA1 هو الذي يحفظ أمر التشغيل.',
    mech: const [['KM2', 'KM3']],
    parts: [..._P.base(), _P.k('KM1'), _P.ol('F2', 'KM1'), _P.k('KM2'), _P.k('KM3'), _P.kt('KT1', 'on', 4), _P.ka('KA1'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'),
      _P.lamp('H1', 'g', 'تشغيل آلي'), _P.lamp('H2', 'y', 'يضغط'), _P.m('M1', 'none'), _mach('comp', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('KM1'), ..._PW.om('F2', 'M1'), ..._PW.sd('F2', 'KM3', 'KM2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KA1.A1|KA1.A1 H1.X1|S0.12 KA1.21|KA1.24 W1.S11|W1.S12 KM1.A1|'
          'KM1.A1 KT1.A1|KM1.A1 KT1.15|KT1.16 KM3.21|KM3.22 KM2.A1|KM2.A1 W1.A1|KT1.18 KM2.21|KM2.22 KM3.A1|KM3.A1 H2.X1'),
      ..._n(['KA1.A2', 'KM1.A2', 'KM2.A2', 'KM3.A2', 'KT1.A2', 'H1.X2', 'H2.X2', 'W1.A2'])],
    tasks: [_tPower, SimTask('شغّل بالضاغط S1: يبدأ ستار وصمام التفريغ مفتوح', (l) => l['M1'].s.mode == 'star' && _cv(l, 'Y1')),
      SimTask('يتحول إلى دلتا ويبدأ الضغط', (l) => l['M1'].s.mode == 'delta' && !_cv(l, 'Y1')), SimTask('عند حد الفصل يقف الضاغط', (l) => _sw(l, 0) && motorStopped(l, 'M1')),
      SimTask('حين ينخفض الضغط يعود وحده', (l) => !_sw(l, 0) && isOn(l, 'KM1'))],
  ),
  Circuit(
    id: 'l_parking', group: 'خطوط الإنتاج', title: 'مدخل جراج بعداد صاعد هابط: الذراع لا يرتفع إذا اكتمل العدد، ولمبتا «متاح» و«كامل»', short: 'جراج بعداد',
    desc: 'KA1 تشغيل النظام. سيارة أمام المدخل (B1) والجراج غير ممتلئ (KC1 15-16) تشغّل مؤقت تأخير الفصل KT1، فتُبقي نقطته الذراع مرفوعًا (Y1) حتى تعبر السيارة. '
        'كل رفعة كاملة للذراع (B3) نبضة عدّ صاعد على A1، وكل سيارة خارجة (B2) نبضة عدّ هابط على الطرف D. وعند 5 سيارات تنطفئ «متاح» وتضيء «كامل».',
    tip: 'العداد هنا صاعد هابط: الطرف D ينقص العدد واحدًا مع كل نبضة، فيبقى العدد مساويًا لعدد السيارات داخل الجراج.',
    parts: [() => Comp('SUP', 'sup'), () => Comp('F1', 'mcb1'), _P.ka('KA1'), _P.kt('KT1', 'off', 1.5), _P.kc('KC1', 5), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'),
      _P.lamp('H1', 'g', 'متاح'), _P.lamp('H2', 'r', 'كامل'), _mach('parking')],
    wires: [..._PW.ctl(),
      ...W('F1.2 S0.11|S0.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KA1.A1|S0.12 KA1.21|KA1.24 KC1.15|KC1.16 W1.S13|W1.S14 KT1.A1|KC1.16 H1.X1|KC1.18 H2.X1|'
          'KA1.24 KT1.15|KT1.18 W1.A1|KA1.24 W1.S33|W1.S34 KC1.A1|KA1.24 W1.S23|W1.S24 KC1.D'),
      ..._n(['KA1.A2', 'KT1.A2', 'KC1.A2', 'H1.X2', 'H2.X2', 'W1.A2'])],
    tasks: [_tPower, SimTask('شغّل النظام بالضاغط S1: تضيء «متاح»', (l) => isOn(l, 'KA1') && l['H1'].s.v > 150), SimTask('أول سيارة يرتفع لها الذراع وتدخل', (l) => l['KC1'].s.cnt >= 1),
      SimTask('عند 5 سيارات تضيء «كامل» ولا يرتفع الذراع', (l) => l['KC1'].s.cnt >= 5 && l['H2'].s.v > 150), SimTask('تخرج سيارة فيعود «متاح»', (l) => l['KC1'].s.cnt < 5 && l['H1'].s.v > 150)],
  ),
  Circuit(
    id: 'l_tunnel', group: 'خطوط الإنتاج', title: 'فرن نفقي: تسخين مع المروحة، والسير لا يبدأ إلا بعد الوصول إلى الحرارة، ومروحة تبريد بعد الإيقاف', short: 'فرن نفقي',
    desc: 'KA1 تشغيل الفرن. مروحة التدوير K2 من مؤقت تأخير الفصل KT1، فتعمل مع الفرن وتستمر 8 ثوانٍ بعد إيقافه. السخانات E1 تعمل من نقطة الترموستات B1 المغلقة وبشرط أن تكون المروحة تعمل (K2 13-14). '
        'حين يصل الفرن إلى الحرارة تُغلق نقطة B1 المفتوحة فيعمل KA2 ويمسك، فيدور السير K1 ويبقى يدور ولو تذبذب الترموستات.',
    tip: 'ربط السخانات بنقطة المروحة حماية مهمة: لو تعطلت المروحة لا تعمل السخانات فلا ترتفع الحرارة موضعيًا.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2'), _P.ol('F3', 'K2'), _P.ka('KA1'), _P.ka('KA2'), _P.kt('KT1', 'off', 8), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'),
      _P.lamp('H1', 'g', 'الفرن يعمل'), _P.m('M1'), _P.m('M2'), _mach('tunnel', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.om('F3', 'M2'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 F3.95|F3.96 S0.11|S0.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KA1.A1|KA1.A1 H1.X1|S0.12 KA1.21|KA1.24 KT1.A1|F3.96 KT1.15|KT1.18 K2.A1|'
          'KA1.24 W1.S11|W1.S12 K2.13|K2.14 W1.A1|KA1.24 W1.S13|W1.S14 KA2.A1|KA1.24 KA2.11|KA2.14 KA2.A1|KA1.24 KA2.21|KA2.24 K1.A1'),
      ..._n(['KA1.A2', 'KT1.A2', 'K2.A2', 'KA2.A2', 'K1.A2', 'H1.X2', 'W1.A2'])],
    tasks: [_tPower, SimTask('شغّل بالضاغط S1: المروحة والسخانات', (l) => motorRunning(l, 'M2') && _cv(l, 'E1')), _run('عند الوصول إلى الحرارة يبدأ السير', 'M1'),
      SimTask('أول صينية تخرج ناضجة', (l) => _count(l, 'صواني ناضجة') >= 1), SimTask('أوقف بالضاغط S0: المروحة تستمر', (l) => !isOn(l, 'KA1') && isOn(l, 'K2')),
      _stop('انتظر حتى تقف المروحة', 'M2')],
  ),
  Circuit(
    id: 'l_bottle3', group: 'خطوط الإنتاج', title: 'خط زجاجات بثلاث محطات: تعبئة وغطاء وملصق، بسير متقطع ومؤقت وعداد صندوق', short: 'خط 3 محطات',
    desc: 'السير K1 يتقدم حتى تقطع زجاجة شعاع B1 أمام المحطة الأولى، فيقف لأن نقطة B1 المغلقة في دائرته، وتغذي نقطة B1 المفتوحة المؤقت KT1. أثناء العدّ تشغّل نقطة KT1 15-16 المحطات الثلاث معًا: Y1 تعبئة وY2 غطاء وY3 ملصق. '
        'بعد الزمن تُغلق KT1 15-18 فيعمل مرحّل الخطوة KA2 الذي يتجاوز نقطة B1 فيتحرك السير خطوة، وتعطي العداد نبضة. وعند 6 زجاجات يمتلئ الصندوق فيقف الخط حتى يُصفَّر بالضاغط S2.',
    tip: 'لماذا KA2 ولا نوصل نقطة المؤقت مباشرة مع B1 المغلقة؟ لأن التيار يعود حينها من نقطة B1 المغلقة عبر نقطة المؤقت إلى ملفه فيبقى المؤقت ممسوكًا ولا يقف السير عند الزجاجة التالية.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.ka('KA1'), _P.ka('KA2'), _P.kt('KT1', 'on', 2), _P.kc('KC1', 6), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.start('S2', 'صندوق جديد'),
      _P.lamp('H1', 'g', 'الخط يعمل'), _P.lamp('H2', 'y', 'الصندوق امتلأ'), _P.m('M1'), _mach('bottle3', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KA1.A1|KA1.A1 H1.X1|S0.12 KA1.21|'
          'KA1.24 W1.S11|W1.S12 KC1.15|KA1.24 KA2.11|KA2.14 KC1.15|KC1.16 K1.A1|KC1.18 H2.X1|KA1.24 W1.S13|W1.S14 KT1.A1|W1.S14 KT1.15|KT1.16 W1.A1|KT1.16 W1.A3|KT1.16 W1.A5|KT1.18 KA2.A1|KT1.18 KC1.A1|'
          'F2.96 S2.13|S2.14 KC1.R'),
      ..._n(['KA1.A2', 'KA2.A2', 'KT1.A2', 'K1.A2', 'KC1.A2', 'H1.X2', 'H2.X2', 'W1.A2', 'W1.A4', 'W1.A6'])],
    tasks: [_tPower, SimTask('شغّل بالضاغط S1: يقف السير والزجاجة أمام المحطة الأولى', (l) => isOn(l, 'KA1') && _sw(l, 0) && !isOn(l, 'K1')),
      SimTask('المحطات تعمل والسير واقف', (l) => _cv(l, 'Y1') && _cv(l, 'Y2') && _cv(l, 'Y3')), SimTask('أول زجاجة جاهزة تخرج', (l) => _count(l, 'زجاجات جاهزة') >= 1),
      SimTask('عند 6 خطوات يمتلئ الصندوق ويقف الخط', (l) => (l.byId('KC1')?.s.sw ?? false) && !isOn(l, 'K1')), SimTask('صفّر بالضاغط S2: يكمل الخط', (l) => l['KC1'].s.cnt < 6 && motorRunning(l, 'M1'))],
  ),
  Circuit(
    id: 'l_incline', group: 'خطوط الإنتاج', title: 'سير مائل بمراقبة انحشار: مؤقتان على حساس الحركة يوقفان السير ويشغّلان السارينة', short: 'سير مائل بمراقبة انحشار',
    desc: 'KA1 تشغيل السير K1. على بكرة الذيل كامة يرصدها الحساس B1 فيعطي نبضات ما دام السير يتحرك فعلًا. المؤقت KT1 يتغذى من نقطة B1 المغلقة وKT2 من نقطتها المفتوحة، وكل نبضة تقطع أحدهما فيبدأ العدّ من الصفر. '
        'إذا انحشر السير ووقفت البكرة بقي أحد المؤقتين متغذيًا حتى ينتهي زمنه، فيعمل مرحّل العطل KA2 ويمسك، فيفصل KA1 وتعمل السارينة P1 ولمبة العطل حتى يُضغط ضاغط إعادة الضبط S2.',
    tip: 'لماذا مؤقتان؟ لأن البكرة قد تقف والحساس أمام الكامة أو بعيدًا عنها، فمؤقت واحد لا يكشف إلا إحدى الحالتين. ولاحظ أن نقطتي المؤقتين متغذيتان من خط التحكم مباشرة: لو غُذّيتا من بعد نقطة K1 لعاد التيار من إمساك KA2 عبرهما إلى ملف K1 فلا يقف السير.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.ka('KA1'), _P.ka('KA2'), _P.kt('KT1', 'on', 3), _P.kt('KT2', 'on', 3), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.stop('S2', 'إعادة ضبط'),
      _P.lamp('H1', 'g', 'يعمل'), _P.lamp('H3', 'r', 'انحشار'), _P.m('M1'), _mach('incline', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 KA2.11|KA2.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KA1.A1|KA1.A1 H1.X1|S0.12 KA1.21|KA1.24 K1.A1|'
          'KA1.24 K1.53|K1.54 W1.S11|W1.S12 KT1.A1|K1.54 W1.S13|W1.S14 KT2.A1|S0.12 KT1.15|S0.12 KT2.15|KT1.18 KA2.A1|KT2.18 KA2.A1|'
          'KA2.14 S2.11|S2.12 KA2.A1|F2.96 KA2.21|KA2.24 W1.A1|KA2.24 H3.X1'),
      ..._n(['KA1.A2', 'KA2.A2', 'KT1.A2', 'KT2.A2', 'K1.A2', 'H1.X2', 'H3.X2', 'W1.A2'])],
    tasks: [_tPower, _run('شغّل السير بالضاغط S1', 'M1'), SimTask('الأجولة تصعد إلى القادوس', (l) => _count(l, 'أجولة صعدت') >= 1),
      SimTask('المس السير ليُحشر: يقف وتعمل السارينة', (l) => isOn(l, 'KA2') && !isOn(l, 'K1') && _cv(l, 'P1')),
      SimTask('المس السير ليتحرر، ثم اضغط S2 لإعادة الضبط', (l) => !isOn(l, 'KA2') && !((l.plants['W1'] as InclinePlant?)?.jam ?? false)), _run('شغّل من جديد بالضاغط S1', 'M1')],
  ),
  // 28 — automatic drilling station
  Circuit(
    id: 'l_drill', group: 'خطوط الإنتاج', title: 'ماكينة تخريم أوتوماتيك: ملزمة، ونزول الراس بالبنطة بتلف، ورجوع لوحده', short: 'ماكينة تخريم',
    desc: 'زرار واحد S1 بيعمل دورة كاملة بشرط القطعة موجودة (B4) والراس فوق (B3). الريليه KA1 بيمسك ويقفل الملزمة Y1. لما الملزمة تقفل (B1) الموتور K1 يلف البنطة وصمام النزول Y2 ينزّل الراس. '
        'لما الراس يوصل تحت (B2) الريليه KA3 يمسك ونقطته المقفولة تقفل Y2 فالراس يطلع. ولما يوصل فوق (B3) والـKA3 ماسك، KA1 يفصل: الملزمة تفتح والبنطة تقف والدورة تخلص.',
    tip: 'KA3 هو ذاكرة "وصلت تحت": من غيره الراس ينزل ويطلع على طول. ونقطته المقفولة مع B3 المقفولة على التوازي قبل ملف KA1 هي اللي بتنهي الدورة.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.ka('KA1'), _P.ka('KA3'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'دورة'), _P.lamp('H1', 'g', 'دورة'), _P.m('M1'), _mach('drill', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.14 W1.S43|W1.S44 W1.S33|W1.S34 KA3.21|S0.12 KA1.11|KA1.14 KA3.21|KA3.22 KA1.A1|KA3.21 W1.S31|W1.S32 KA1.A1|KA1.A1 H1.X1|'
          'S0.12 KA1.21|KA1.24 W1.A1|KA1.24 W1.S13|W1.S14 K1.A1|W1.S14 KA3.11|KA3.12 W1.A3|W1.S14 W1.S23|W1.S24 KA3.A1|KA3.14 KA3.A1'),
      ..._n(['KA1.A2', 'KA3.A2', 'K1.A2', 'W1.A2', 'W1.A4', 'H1.X2'])],
    tasks: [_tPower, SimTask('اضغط S1: الملزمة تقفل على القطعة', (l) => _cv(l, 'Y1') && _sw(l, 0)),
      SimTask('البنطة تلف والراس ينزل', (l) => motorRunning(l, 'M1') && _cv(l, 'Y2')),
      SimTask('الراس يوصل تحت ويخرّم ويطلع', (l) => _count(l, 'قطع اتخرمت') >= 1 && !_cv(l, 'Y2')),
      SimTask('الدورة تخلص لوحدها: الملزمة تفتح والبنطة تقف', (l) => !isOn(l, 'KA1') && !_cv(l, 'Y1') && motorStopped(l, 'M1'))],
  ),  // 29 — paint booth
  Circuit(
    id: 'l_paint', group: 'خطوط الإنتاج', title: 'كابينة دهان: الشفاط الأول، والسير يقف تحت المسدس ويرش بتايمر', short: 'كابينة دهان',
    desc: 'S1 بيمسك KA0 فمروحة الشفط K2 تشتغل على طول (من التايمر KT3)، والسير K1 بيستنى 3 ثواني (KT1) لحد ما الكابينة تتهوّى. لما الفوتوسل B1 يشوف القطعة تحت المسدس الريليه KA1 يشتغل: '
        'نقطته المقفولة توقف السير، والمفتوحة تشغّل التايمر KT2 وصمام الرش Y1 من نقطته المقفولة 15-16. بعد 3 ثواني الرش يقفل ونقطة KT2 15-18 تشغّل السير تاني فالقطعة تخرج. '
        'ولما توقف بـS0 السير والرش يقفوا، والشفاط يكمّل 5 ثواني (KT3 تأخير فصل) يسحب الرذاذ.',
    tip: 'الرش والسير الاتنين متغذيين من نقطة المروحة K2: مفيش رش من غير شفط. والتايمر KT3 نقطته متغذية من قبل S0 عشان يكمّل بعد الإيقاف.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2', true), _P.ol('F3', 'K2'), _P.ka('KA0'), _P.ka('KA1'), _P.kt('KT1', 'on', 3), _P.kt('KT2', 'on', 3), _P.kt('KT3', 'off', 5),
      _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'السير'), _P.lamp('H2', 'b', 'الشفاط'), _P.m('M1'), _P.m('M2'), _mach('paint', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.qk('K2'), ..._PW.om('F2', 'M1'), ..._PW.om('F3', 'M2'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 F3.95|F3.96 S0.11|S0.12 S1.13|S1.13 KA0.11|S1.14 KA0.14|KA0.14 KA0.A1|S0.12 KA0.21|KA0.24 KT3.A1|F3.96 KT3.15|KT3.18 K2.A1|K2.A1 H2.X1|'
          'KA0.24 KT1.A1|KA0.24 KT1.15|KT1.18 KA1.21|KA1.22 K2.13|K2.14 K1.A1|K1.A1 H1.X1|KT1.18 KA1.11|KA1.14 KT2.15|KT2.15 KT2.A1|KT2.18 K2.13|KT2.16 K2.53|K2.54 W1.A1|'
          'KA0.24 W1.S13|W1.S14 KA1.A1'),
      ..._n(['KA0.A2', 'KA1.A2', 'KT1.A2', 'KT2.A2', 'KT3.A2', 'K1.A2', 'K2.A2', 'W1.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, SimTask('شغّل بـS1: الشفاط يشتغل الأول', (l) => motorRunning(l, 'M2') && !isOn(l, 'K1')),
      SimTask('بعد 3 ثواني السير يمشي', (l) => isOn(l, 'K1')), SimTask('القطعة تحت المسدس: السير يقف والرش يشتغل', (l) => _cv(l, 'Y1') && !isOn(l, 'K1')),
      SimTask('الرش يخلص والقطعة المدهونة تخرج', (l) => _count(l, 'قطع اتدهنت') >= 1),
      SimTask('وقّف بـS0: السير يقف والشفاط يكمّل', (l) => !isOn(l, 'KA0') && !isOn(l, 'K1') && motorRunning(l, 'M2')), _stop('الشفاط يقف لوحده بعد 5 ثواني', 'M2')],
  ),  // 30 — car wash gantry
  Circuit(
    id: 'l_carwash', group: 'خطوط الإنتاج', title: 'غسيل عربيات: الجسر يروح بالفرش والمية ويرجع بالهوا لوحده', short: 'غسيل عربيات',
    desc: 'الجسر بيتحرك على قضبان فوق العربية بموتور عكس حركة. S1 بيشغّل K1 (قدام) بشرط الجسر في البداية (B1)، وK1 ماسك على نفسه لحد آخر القضبان (B2). مع K1 فرش الغسيل K3 والمية Y1 من نقطته 53-54. '
        'عند B2 الجسر يرجع لوحده بـK2 والهوا Y2 ينشّف، لحد ما يوصل البداية B1 ويقف.',
    tip: 'نقطة B2 المفتوحة بتبدأ الرجوع والمقفولة بتوقف الرواح: نفس مفتاح الحد بيعكس الحركة. ومعاه انترلوك كهربائي وميكانيكي بين K1 وK2.',
    mech: const [['K1', 'K2']],
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.k('K2', true), _P.k('K3'), _P.ol('F3', 'K3'), _P.stop('S0', 'إيقاف'), _P.start('S1', 'غسيل'),
      _P.lamp('H1', 'g', 'رايح'), _P.lamp('H2', 'b', 'راجع'), _P.m('M1'), _P.m('M2'), _mach('carwash', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.kk('K1', 'K2'), ..._PW.rev('K1', 'K2'), ..._PW.om('F2', 'M1'), ..._PW.qk('K3'), ..._PW.om('F3', 'M2'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 F3.95|F3.96 S0.11|S0.12 S1.13|S1.14 W1.S13|W1.S14 W1.S21|S0.12 K1.13|K1.14 W1.S21|W1.S22 K2.21|K2.22 K1.A1|K1.A1 H1.X1|'
          'S0.12 W1.S23|W1.S24 W1.S11|S0.12 K2.13|K2.14 W1.S11|W1.S12 K1.21|K1.22 K2.A1|K2.A1 H2.X1|S0.12 K1.53|K1.54 K3.A1|K1.54 W1.A1|S0.12 K2.53|K2.54 W1.A3'),
      ..._n(['K1.A2', 'K2.A2', 'K3.A2', 'W1.A2', 'W1.A4', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, SimTask('اضغط S1: الجسر يروح والفرش والمية شغالين', (l) => isOn(l, 'K1') && motorRunning(l, 'M2') && _cv(l, 'Y1')),
      SimTask('في الآخر يرجع لوحده والهوا ينشّف', (l) => isOn(l, 'K2') && _cv(l, 'Y2') && !_cv(l, 'Y1')),
      SimTask('يوصل البداية ويقف', (l) => _count(l, 'عربيات اتغسلت') >= 1 && !isOn(l, 'K2') && _sw(l, 0))],
  ),  // 31 — grain silo intake
  Circuit(
    id: 'l_silo', group: 'خطوط الإنتاج', title: 'صومعة غلال: الكوز الرافع الأول، والسير بعده، ووقوف بالعكس عند الامتلاء', short: 'صومعة غلال',
    desc: 'S1 بيمسك KA0 بشرط الصومعة مش مليانة (B1 المقفولة). الكوز الرافع K2 يشتغل على طول من التايمر KT2، والسير K1 بعد 3 ثواني (KT1) ومن نقطة K2 13-14، عشان الغلة متتكومش عند رجل الكوز. '
        'لما الصومعة تتملى (B1) أو توقف بـS0، السير يقف فورًا والكوز يكمّل 4 ثواني (KT2 تأخير فصل) لحد ما يفضى. ولمبة H3 الصومعة مليانة.',
    tip: 'دايمًا اللي بياخد الحمولة يشتغل قبل اللي بيوديها، ويقف بعده. ونقطة K2 قبل ملف K1 بتضمن إن السير مايشتغلش والكوز واقف.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.k('K2', true), _P.ol('F3', 'K2'), _P.ka('KA0'), _P.kt('KT1', 'on', 3), _P.kt('KT2', 'off', 4),
      _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'), _P.lamp('H1', 'g', 'السير'), _P.lamp('H2', 'g', 'الكوز'), _P.lamp('H3', 'y', 'الصومعة مليانة'), _P.m('M1'), _P.m('M2'), _mach('silo', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.qk('K2'), ..._PW.om('F2', 'M1'), ..._PW.om('F3', 'M2'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 F3.95|F3.96 S0.11|S0.12 S1.13|S1.13 KA0.11|S1.14 KA0.14|KA0.14 W1.S11|W1.S12 KA0.A1|S0.12 KA0.21|KA0.24 KT2.A1|KA0.24 KT1.A1|'
          'F3.96 KT2.15|KT2.18 K2.A1|K2.A1 H2.X1|KA0.24 KT1.15|KT1.18 K2.13|K2.14 K1.A1|K1.A1 H1.X1|F1.2 W1.S13|W1.S14 H3.X1'),
      ..._n(['KA0.A2', 'KT1.A2', 'KT2.A2', 'K1.A2', 'K2.A2', 'H1.X2', 'H2.X2', 'H3.X2'])],
    tasks: [_tPower, SimTask('شغّل بـS1: الكوز الرافع يشتغل الأول', (l) => motorRunning(l, 'M2') && !isOn(l, 'K1')), SimTask('وبعده السير', (l) => isOn(l, 'K1')),
      SimTask('الصومعة تتملى: السير يقف والكوز يكمّل', (l) => _sw(l, 0) && !isOn(l, 'K1') && motorRunning(l, 'M2')), _stop('الكوز يقف بعد ما يفضى', 'M2')],
  ),  // 32 — bag sealer
  Circuit(
    id: 'l_seal', group: 'خطوط الإنتاج', title: 'لحام أكياس: السير يقف، الفك يقفل، السخان يلحم بتايمر، والكيس يكمّل', short: 'لحام أكياس',
    desc: 'KA0 بيمسك تشغيل الخط والسير K1 ماشي من نقطة KA1 المقفولة. لما الفوتوسل B1 يشوف الكيس تحت الفك الريليه KA1 يشتغل: السير يقف وصمام الفك Y1 يقفل. '
        'لما الفك يقفل (B2) التايمر KT1 يعدّ ثانيتين والسخان Y2 شغال من نقطته 15-16. بعدها نقطته 15-18 تشغّل KA2 (ماسك على نفسه): يفتح الفك ويشغّل السير فالكيس الملحوم يخرج.',
    tip: 'KA2 لازم يمسك على نفسه: أول ما الفك يفتح B2 بيفصل والتايمر بيرجع، ولو KA2 مش ماسك الفك هيقفل تاني على نفس الكيس.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.ka('KA0'), _P.ka('KA1'), _P.ka('KA2'), _P.kt('KT1', 'on', 2), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'),
      _P.lamp('H1', 'g', 'السير'), _P.lamp('H2', 'y', 'لحام'), _P.m('M1'), _mach('seal', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KA0.11|S1.14 KA0.14|KA0.14 KA0.A1|S0.12 KA0.21|KA0.24 KA1.21|KA1.22 K1.A1|K1.A1 H1.X1|KA0.24 W1.S13|W1.S14 KA1.A1|'
          'KA0.24 KA1.11|KA1.14 KA2.21|KA2.22 W1.A1|KA2.24 K1.A1|KA1.14 KA2.11|KA2.14 KA2.A1|KA1.14 W1.S23|W1.S24 KT1.A1|W1.S24 KT1.15|KT1.16 W1.A3|W1.A3 H2.X1|KT1.18 KA2.A1'),
      ..._n(['KA0.A2', 'KA1.A2', 'KA2.A2', 'KT1.A2', 'K1.A2', 'W1.A2', 'W1.A4', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, _run('شغّل السير بـS1', 'M1'), SimTask('الكيس تحت الفك: السير يقف والفك يقفل', (l) => _cv(l, 'Y1') && !isOn(l, 'K1')),
      SimTask('السخان يلحم', (l) => _cv(l, 'Y2')), SimTask('الفك يفتح والكيس الملحوم يكمّل', (l) => _count(l, 'أكياس اتقفلت') >= 1), _stop('وقّف بـS0', 'M1')],
  ),  // 33 — belt with jam detection
  Circuit(
    id: 'l_jam', group: 'خطوط الإنتاج', title: 'سير بحساس تكدس: يقف لو الكرتونة ماتشالتش وينذر بعد 6 ثواني', short: 'سير بإنذار تكدس',
    desc: 'KA0 بيمسك تشغيل الخط، والسير K1 ماشي من نقطة الفوتوسل B1 المقفولة. لما كرتونة توصل الآخر السير يقف لحد ما العامل يشيلها. ولو فضلت أكتر من 6 ثواني (العامل مش موجود) '
        'التايمر KT1 (تأخير توصيل) من نقطة B1 المفتوحة يشغّل لمبة وجرس الإنذار H2.',
    tip: 'تأخير التوصيل هنا بيفرّق بين وقفة عادية ووقفة عطل: الحساس لازم يفضل شايف الكرتونة الوقت كله عشان الإنذار يشتغل.',
    parts: [..._P.base(), _P.k('K1'), _P.ol('F2', 'K1'), _P.ka('KA0'), _P.kt('KT1', 'on', 6), _P.stop('S0', 'إيقاف'), _P.start('S1', 'تشغيل'),
      _P.lamp('H1', 'g', 'السير'), _P.lamp('H2', 'r', 'تكدس'), _P.m('M1'), _mach('belt', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KA0.11|S1.14 KA0.14|KA0.14 KA0.A1|S0.12 KA0.21|KA0.24 W1.S11|W1.S12 K1.A1|K1.A1 H1.X1|KA0.24 W1.S13|W1.S14 KT1.A1|W1.S14 KT1.15|KT1.18 H2.X1'),
      ..._n(['KA0.A2', 'KT1.A2', 'K1.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, _run('شغّل السير بـS1', 'M1'), SimTask('الكرتونة توصل الآخر: السير يقف، والعامل يشيلها فيرجع يمشي', (l) => _count(l, 'كراتين اتنقلت') >= 1 && isOn(l, 'K1')),
      SimTask('دوس على آخر السير تبعت العامل بعيد: بعد 6 ثواني الإنذار يشتغل', (l) => l['H2'].s.v > 150 && !isOn(l, 'K1')),
      SimTask('دوس تاني يرجع العامل: يشيل الكرتونة والإنذار يطفي والسير يمشي', (l) => l['H2'].s.v < 50 && isOn(l, 'K1'))],
  ),  // 34 — curing oven: purge, timed cure, fan run-on
  Circuit(
    id: 'l_cure', group: 'خطوط الإنتاج', title: 'فرن معالجة بدورة وقت: تهوية الأول، تسخين بتايمر، ومروحة بعد الإطفاء', short: 'فرن بدورة وقت',
    desc: 'S1 بيمسك KA1 فالمروحة K1 تشتغل على طول (من KT3)، والسخانات تستنى 3 ثواني تهوية (KT1). بعدها السخانات E1 تشتغل من نقطة KT1 ونقطة المروحة والثرموستات B1، '
        'والتايمر KT2 يعدّ وقت المعالجة 15 ثانية. لما يخلص نقطته المقفولة 15-16 تفك إمساك KA1: السخانات تفصل والمروحة تكمّل 6 ثواني (KT3 تأخير فصل) تبرّد الفرن.',
    tip: 'تلات أنواع تايمر في دايرة واحدة: KT1 تأخير توصيل قبل الخطوة، وKT2 تأخير توصيل بينهي الدورة، وKT3 تأخير فصل بيكمّل بعدها.',
    parts: [..._P.base(), _P.k('K1', true), _P.ol('F2', 'K1'), _P.ka('KA1'), _P.kt('KT1', 'on', 3), _P.kt('KT2', 'on', 15), _P.kt('KT3', 'off', 6), _P.stop('S0', 'إيقاف'), _P.start('S1', 'بدء'),
      _P.lamp('H1', 'y', 'سخانات'), _P.lamp('H2', 'g', 'مروحة'), _P.m('M1'), _mach('oven', motor: 'M1')],
    wires: [..._PW.feed(), ..._PW.qk('K1'), ..._PW.om('F2', 'M1'), ..._PW.ctl(),
      ...W('F1.2 F2.95|F2.96 S0.11|S0.12 S1.13|S1.13 KA1.11|S1.14 KA1.14|KA1.14 KT2.15|KT2.16 KA1.A1|S0.12 KA1.21|KA1.24 KT3.A1|KA1.24 KT1.A1|F2.96 KT3.15|KT3.18 K1.A1|K1.A1 H2.X1|'
          'KA1.24 KT1.15|KT1.18 KT2.A1|KT1.18 K1.13|K1.14 W1.S11|W1.S12 W1.A1|W1.A1 H1.X1'),
      ..._n(['KA1.A2', 'KT1.A2', 'KT2.A2', 'KT3.A2', 'K1.A2', 'W1.A2', 'H1.X2', 'H2.X2'])],
    tasks: [_tPower, SimTask('ابدأ بـS1: المروحة تشتغل الأول', (l) => motorRunning(l, 'M1') && !_cv(l, 'E1')), SimTask('بعد 3 ثواني السخانات', (l) => _cv(l, 'E1')),
      SimTask('وقت المعالجة يخلص: السخانات تفصل والمروحة تكمّل', (l) => !isOn(l, 'KA1') && !_cv(l, 'E1') && motorRunning(l, 'M1')), _stop('المروحة تقف لوحدها', 'M1')],
  ),];

Circuit? circuitById(String id) {
  for (final c in [...kCircuits, ...kLineCircuits]) {
    if (c.id == id) return c;
  }
  return null;
}
