// «معمل اللوحة» — full-screen panel builder + live simulation.
import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/audio_service.dart';
import '../services/progress.dart';
import '../sim/check.dart';
import '../sim/engine.dart';
import '../sim/plant.dart';
import '../ui/icons.dart';
import '../ui/perf.dart';
import '../ui/theme.dart';
import '../schem/ladder.dart';
import '../schem/machine3d.dart';
import '../schem/model.dart' show SchemDoc;
import '../schem/sheet_paint.dart';
import '../schem/symbols.dart' show kG;
import '../sim/circuits.dart';
import 'cabinet.dart';
import 'catalog.dart';
import 'machine_sprites.dart';
import 'exam.dart';
import 'exercise.dart';
import 'faults.dart';
import 'model.dart';
import 'paint.dart';
import 'projects.dart';
import 'tidy.dart';
import 'templates.dart';

const _prefKey = 'lab_doc_v3';
const showUiBottom = 100.0;

class LabPage extends StatefulWidget {
  /// 0 normal · 1 DOL demo running · 2 library open · 3 short circuit · 4 burnt lamp · 5 bench
  /// · 7 all the machines running (CI screenshots)
  final int demo;

  /// open one of the classic circuits as a wiring exercise (devices mounted, schematic beside)
  final String? exercise;

  /// open the exercise already wired with its solution (from a ready-made schematic):
  /// run it and watch it, then «بدء من جديد» takes the wires off for the student
  final bool wired;

  /// a troubleshooting exam: the circuit wired, with hidden faults, against the clock
  final ExamSpec? exam;
  final String examName;

  /// a circuit converted from the student's own schematic, and that schematic
  final Circuit? custom;
  final SchemDoc? customSheet;

  /// the production line [exercise] as a closed panel: door shut at the start, wired
  /// inside, the wires laid into the trunking, run from the door
  final bool cabinet;
  const LabPage(
      {super.key, this.demo = 0, this.exercise, this.wired = false, this.exam, this.examName = '', this.custom, this.customSheet, this.cabinet = false});
  @override
  State<LabPage> createState() => _LabPageState();
}

class _LabPageState extends State<LabPage> with TickerProviderStateMixin {
  LabDoc doc = LabDoc();
  bool ready = false;
  final tc = TransformationController();
  final List<String> _undo = [], _redo = [];

  // exercise mode
  LabExercise? ex;
  bool _demoWired = false;
  /// the solution was shown in this attempt: finishing it does not count on the path
  bool _usedSolution = false;
  bool schemOpen = false;
  final Set<int> tasksDone = {};

  String? selPart;
  int? selWire;
  String? pending; // first terminal of a wire being drawn
  /// chain wiring: each new wire starts where the last one ended (95→96→S1…)
  bool _chain = false;
  String? _pendingBefore;
  String color = 'auto';
  bool showUi = true;
  bool libOpen = false;
  String query = '';

  // drag state
  String? dragId;
  Offset? _downMm;
  Offset? _partStart;
  final Map<String, Offset> _childStart = {};
  bool _moved = false;
  int? _pointer;
  bool _blocked = false;

  // simulation
  Lab? sim;
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _phase = 0;
  final Map<int, String> _pressBy = {};

  // faults (free mode)
  FaultSession? fault;

  // troubleshooting exam
  ExamRun? examRun;
  Timer? _examTimer;
  bool get _inExam => examRun != null && !examRun!.finished;
  bool get _hideLive => _inExam && examRun!.spec.hard;
  List<FaultSession> get _examFaults => _inExam ? examRun!.faults : const [];

  // clip-on parts (overload / aux block): the contactor it would snap onto, where it came from
  Placed? _snapHost;
  String? _clipFrom;

  // hand wiring by dragging from a terminal
  String? _wireFrom;
  Offset? _wireTo;
  String? _wireSnap; // the terminal the dragged wire end has snapped to
  Offset? _wireScreen; // the finger on the screen, for the magnifier and edge panning
  Timer? _edgePan, _hold;
  bool _touch = false;
  bool _multi = false; // a second finger came down: the gesture is a zoom, not an edit
  DateTime _lastTap = DateTime(0);
  Offset _lastTapMm = Offset.zero;
  Offset _downScreen = Offset.zero;

  // bending a placed wire: which wire, which leg (or free bend point), and how
  int? _bendWire;
  int _bendSeg = -1;
  bool _bendHoriz = true, _bendFree = false, _bendMoved = false;
  List<Offset> _bendOrig = const [];
  /// the finger came down on an existing corner (a tap on it removes it)
  bool _bendCorner = false;
  Offset _bendDown = Offset.zero;
  bool _bendHinted = false;

  /// how the sorting belt / press / filling line look before the power is on
  final Map<String, Plant> _idlePlants = {};

  // effects: sparks at shorts, smoke from burnt parts, flashing shorted wires
  final List<LabFx> fx = [];
  double _clock = 0;
  Set<int> flash = {};
  double _flashUntil = 0;

  /// what is wrong in the wiring of the running panel, and the one the user is looking at
  List<WiringIssue> issues = const [];
  Nets? _issuesFor;
  /// every problem found since this design was opened, still open or fixed (✓); kept
  /// across stopping and starting the panel so a fix shows up as fixed on the next run
  final Map<String, _Tracked> _tracked = {};
  /// hints already told (they are told again only after they have gone away)
  final Set<String> _hintShown = {};
  /// the problem whose terminals are ringed on the panel (by title)
  String? _issueSel;
  /// the problem cards opened to their full explanation
  final Set<String> _expanded = {};
  /// the notifications list under the bell is open
  bool _bellOpen = false;
  /// the bell rings (glows) until this time after a new problem
  double _bellRingUntil = 0;
  /// contactors / relays pushed in by hand while running, by the finger holding each one
  final Map<int, String> _plungerBy = {};
  bool _plungerHinted = false;
  Map<int, int> flows = {};

  // multimeter
  bool meter = false;
  String? probeRed, probeBlack;

  Timer? _save;

  bool get running => sim != null;

  // closed-panel training: the door (1 = shut) and the trunking covers (1 = on)
  late final AnimationController _doorAnim = AnimationController(vsync: this, duration: const Duration(milliseconds: 950))..addListener(_redraw);
  late final AnimationController _coverAnim = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..addListener(_redraw);
  void _redraw() {
    if (mounted) setState(() {});
  }

  bool get _cab => doc.cab.isNotEmpty;
  bool get _shut => doc.cab == 'closed';

  /// the door fully shut: the wiring is out of sight (the cables to the bench show)
  bool get _hideWiring => _cab && _doorAnim.value > 0.999;

  /// the factory's draw from the water tank (tank lines), 0…1
  double _draw = 0.5;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _load();
    MachineSprites.loadAll().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    AudioService.instance.stopLoops();
    _ticker.dispose();
    _doorAnim.dispose();
    _coverAnim.dispose();
    _examTimer?.cancel();
    _save?.cancel();
    _edgePan?.cancel();
    _hold?.cancel();
    _zoomAnim?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _load() async {
    await Sprites.load();
    final prefs = await SharedPreferences.getInstance();
    _chain = prefs.getBool('lab_chain') ?? false;
    final exId = widget.exam?.circuitId ?? widget.exercise;
    final c = widget.custom ?? (exId == null ? null : circuitById(exId));
    if (c != null) ex = widget.cabinet ? buildCabinet(c) : buildExercise(c);
    final s = widget.demo > 0 || widget.wired || widget.exam != null ? null : prefs.getString(_storeKey);
    LabDoc d;
    try {
      d = widget.exam != null && c != null ? examDoc(widget.exam!) : ex != null ? (s == null ? ex!.doc : LabDoc.fromJsonString(s)) : switch (widget.demo) {
        1 => dolTemplate(),
        3 => shortDemo(),
        4 => burnDemo(),
        5 => benchDemo(),
        7 => machinesDemo(),
        _ => s == null || widget.demo > 0 ? emptyPanel() : LabDoc.fromJsonString(s),
      };
    } catch (_) {
      d = emptyPanel();
    }
    if (widget.cabinet && d.cab.isEmpty) d = ex!.doc; // an old save from before the cabinet
    _doorAnim.value = d.cab == 'closed' ? 1 : 0;
    _coverAnim.value = d.ducted ? 1 : 0;
    setState(() {
      doc = d;
      ready = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fit();
      if (_cab) {
        _toast(_shut
            ? 'اللوحة مقفولة. افتحها من المقبض اللي على يمين الباب، ووصّل جوّاها حسب المخطط.'
            : 'اللوحة مفتوحة: كمّل التوصيل، وبعدين دخّل الأسلاك في التراك واقفلها.');
      }
      if (widget.demo == 1) {
        Future<void>.delayed(const Duration(milliseconds: 600), () {
          _power();
          sim?.actuate('S1', 'press', true);
          Future<void>.delayed(const Duration(milliseconds: 400), () => sim?.actuate('S1', 'press', false));
        });
      }
      if (widget.demo == 2) setState(() => libOpen = true);
      if (ex != null && !_shut) setState(() => schemOpen = true);
      if (widget.exam != null) _startExam();
      if (ex != null && widget.wired) {
        _demoWired = true;
        _addSolution();
        tidyWires(doc);
        setState(() {});
        _toast('الدائرة موصّلة كاملة كما في المخطط: شغّل التغذية وجرّبها. بعد ذلك اضغط «بدء من جديد» لتُزال الأسلاك وتوصّلها بنفسك.');
      }
      if (widget.demo == 6) {
        // preview: the exercise wired with its reference solution and started
        for (final w in ex!.reference) {
          doc.wires.add(LabWire(w.a, w.b, w.power ? (const {'br': 'br', 'bk': 'bk', 'gr': 'gy', 'gy': 'ge', 'bu': 'bu'}[w.col] ?? 'rd') : (w.col == 'bu' ? 'bu' : 'rd')));
        }
        Future<void>.delayed(const Duration(milliseconds: 600), () {
          _power();
          final l = sim;
          final start = (l == null ? null : localButtonTarget('start', _panelButtons(l))) ?? 'S1';
          sim?.actuate(start, 'press', true);
          Future<void>.delayed(const Duration(milliseconds: 400), () => sim?.actuate(start, 'press', false));
        });
      }
      if (widget.demo == 3 || widget.demo == 4 || widget.demo == 5 || widget.demo == 7) Future<void>.delayed(const Duration(milliseconds: 600), _power);
      // closed-panel previews: 8 open and wired, 9 wires in the trunking, 10 shut and running
      if (_cab && widget.demo >= 8 && widget.demo <= 10) {
        _addSolution();
        doc.cab = 'open';
        _doorAnim.value = 0;
        schemOpen = false;
        if (widget.demo >= 9) {
          tidyWires(doc, ducts: doc.ductRects);
          doc.ducted = true;
          _coverAnim.value = 1;
        }
        if (widget.demo == 10) {
          doc.cab = 'closed';
          _doorAnim.value = 1;
          Future<void>.delayed(const Duration(milliseconds: 600), () {
            _power();
            final start = doc.byId('S1') != null ? 'S1' : null;
            if (start != null) {
              sim?.actuate(start, 'press', true);
              Future<void>.delayed(const Duration(milliseconds: 400), () => sim?.actuate(start, 'press', false));
            }
          });
        }
        setState(() {});
      }
    });
  }

  String get _storeKey => widget.custom != null
      ? 'lab_ex_custom'
      : (widget.exercise == null ? _prefKey : (widget.cabinet ? 'lab_cab_${widget.exercise}' : 'lab_ex_${widget.exercise}'));

  void _persist() {
    // the wired demonstration does not overwrite the student's own saved work
    if (widget.demo > 0 || _demoWired) return;
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 600), () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storeKey, doc.toJsonString());
    });
  }

  // ------------------------------------------------------------ exercise
  void _checkTasks() {
    final e = ex, l = sim;
    if (e == null || l == null) return;
    final tasks = e.circuit.tasks;
    for (var i = 0; i < tasks.length; i++) {
      if (tasksDone.contains(i)) continue;
      // tasks are done in order
      if (i > 0 && !tasksDone.contains(i - 1)) break;
      if (tasks[i].done(l)) {
        tasksDone.add(i);
        AudioService.instance.sfx(i == tasks.length - 1 ? 'success_fanfare' : 'success_chime');
        _toast(i == tasks.length - 1 ? 'ممتاز! أنهيت كل مهام التمرين.' : 'أحسنت: ${tasks[i].text}');
        if (i == tasks.length - 1) _finishExercise(e.circuit.id);
      }
    }
  }

  /// counts on the certificate path when wired by hand, without the solution
  Future<void> _finishExercise(String id) async {
    if (_usedSolution || _demoWired || widget.custom != null || widget.exam != null) {
      _toast('ممتاز! لكن التمرين لا يُحسب في مسار الشهادة لأن الحل كان معروضًا. ابدأ من جديد ووصّله بنفسك.', seconds: 6);
      return;
    }
    if (await Progress.instance.finish(id)) _toast('ممتاز! أنهيت كل مهام التمرين، وأُضيف إلى مسار الشهادة ✓', seconds: 5);
  }

  void _checkWiring() {
    final e = ex;
    if (e == null) return;
    final diff = doc.toLab().wiringDiff(e.reference);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: ListView(shrinkWrap: true, children: [
            Row(children: [
              Icon(diff.ok ? Icons.verified_rounded : Icons.rule_rounded, color: diff.ok ? CC.green : CC.gold),
              const SizedBox(width: 8),
              Text(diff.ok ? 'التوصيل مطابق للمخطط' : 'نتيجة فحص التوصيل', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 10),
            if (diff.ok)
              const Text('كل الأسلاك في مكانها الصحيح. شغّل التغذية ونفّذ مهام التمرين.', style: TextStyle(height: 1.6))
            else ...[
              Text('ناقص ${diff.missing.length} توصيلة، وزائد ${diff.extra.length}.', style: const TextStyle(color: CC.text2)),
              const SizedBox(height: 10),
              if (diff.missing.isNotEmpty) const Text('توصيلات ناقصة', style: TextStyle(fontWeight: FontWeight.w700, color: CC.gold)),
              for (final w in diff.missing.take(30))
                ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.add_link_rounded, color: CC.gold),
                    title: Text('${prettyTerm(w.a)}   ←→   ${prettyTerm(w.b)}', textDirection: TextDirection.ltr, textAlign: TextAlign.right)),
              if (diff.extra.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('أسلاك ليست في المخطط', style: TextStyle(fontWeight: FontWeight.w700, color: CC.red)),
                for (final w in diff.extra.take(30))
                  ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.link_off_rounded, color: CC.red),
                      title: Text('${prettyTerm(w.a)}   ←→   ${prettyTerm(w.b)}', textDirection: TextDirection.ltr, textAlign: TextAlign.right)),
              ],
            ],
          ]),
        ),
      ),
    );
  }

  /// the reference wiring of the exercise, in the usual colours
  void _addSolution() {
    final e = ex;
    if (e == null) return;
    doc.wires.clear();
    for (final w in e.reference) {
      final col = w.power ? (const {'br': 'br', 'bk': 'bk', 'gr': 'gy', 'gy': 'ge', 'bu': 'bu'}[w.col] ?? 'rd') : (w.col == 'bu' ? 'bu' : 'rd');
      doc.wires.add(LabWire(w.a, w.b, col));
    }
  }

  void _showSolution() {
    final e = ex;
    if (e == null || !_editable()) return;
    _usedSolution = true;
    _snapshot();
    _addSolution();
    _toast('هذا هو التوصيل الصحيح. جرّب أن تمسحه وتوصّله بنفسك.');
    _changed();
  }

  void _resetExercise() {
    final e = ex;
    if (e == null || !_editable()) return;
    _demoWired = false;
    _usedSolution = false;
    _snapshot();
    doc = (widget.cabinet ? buildCabinet(e.circuit) : buildExercise(e.circuit)).doc;
    if (_cab) {
      // a fresh start of the closed panel: open, so the wiring can begin
      doc.cab = 'open';
      _doorAnim.value = 0;
      _coverAnim.value = 0;
    }
    _tracked.clear();
    tasksDone.clear();
    _changed();
    _fit();
  }

  Widget _schemPanel(double top, double bottom) {
    final e = ex!;
    final ready = readyById(e.circuit.id);
    final sheet = widget.customSheet ?? ready?.build();
    final w = MediaQuery.of(context).size.width;
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      top: top + 70,
      bottom: bottom + 96,
      left: schemOpen ? 12 : -(math.min(560.0, w * 0.92) + 20),
      width: math.min(560.0, w * 0.92),
      child: Glass(
        radius: 24,
        tint: const Color(0xF20A1228),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 4),
            child: Row(children: [
              Expanded(child: Text(e.circuit.title, maxLines: 2, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
              IconButton(onPressed: () => setState(() => schemOpen = false), icon: const Icon(Icons.close_rounded, color: CC.text2)),
            ]),
          ),
          if (sheet != null)
            Expanded(
              flex: 5,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: ColoredBox(
                    color: Colors.white,
                    child: LayoutBuilder(builder: (ctx, c) {
                      final sw = sheet.sheetW * kG, sh = sheet.sheetH * kG;
                      final k = math.min(c.maxWidth / sw, c.maxHeight / sh);
                      return InteractiveViewer(
                        minScale: 1,
                        maxScale: 8,
                        child: Center(child: SizedBox(width: sw * k, height: sh * k, child: FittedBox(child: SizedBox(width: sw, height: sh, child: CustomPaint(painter: SheetPainter(sheet, print: true)))))),
                      );
                    }),
                  ),
                ),
              ),
            ),
          Expanded(
            flex: 4,
            child: ListView(padding: const EdgeInsets.fromLTRB(14, 10, 14, 10), children: [
              Text(e.circuit.desc, style: const TextStyle(color: CC.text2, height: 1.6, fontSize: 13)),
              const SizedBox(height: 6),
              Text('نصيحة: ${e.circuit.tip}', style: const TextStyle(color: CC.gold, height: 1.6, fontSize: 12.5)),
              const SizedBox(height: 10),
              const Text('المهام', style: TextStyle(fontWeight: FontWeight.w700)),
              for (var i = 0; i < e.circuit.tasks.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Icon(tasksDone.contains(i) ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                        size: 20, color: tasksDone.contains(i) ? CC.green : CC.muted),
                    const SizedBox(width: 8),
                    Expanded(child: Text(e.circuit.tasks[i].text, style: TextStyle(fontSize: 13, color: tasksDone.contains(i) ? CC.green : CC.text))),
                  ]),
                ),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(onPressed: _checkWiring, icon: const Icon(Icons.fact_check_outlined), label: const Text('فحص التوصيل')),
                OutlinedButton.icon(onPressed: _showSolution, icon: const Icon(Icons.lightbulb_outline_rounded), label: const Text('عرض الحل')),
                OutlinedButton.icon(onPressed: _resetExercise, icon: const Icon(Icons.restart_alt_rounded), label: const Text('بدء من جديد')),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }

  void _snapshot() {
    _undo.add(doc.toJsonString());
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
  }

  void _changed() {
    _persist();
    setState(() {});
  }

  void _undoAct() {
    if (_undo.isEmpty || !_editable()) return;
    _redo.add(doc.toJsonString());
    doc = LabDoc.fromJsonString(_undo.removeLast());
    selPart = null;
    selWire = null;
    _changed();
  }

  void _redoAct() {
    if (_redo.isEmpty || !_editable()) return;
    _undo.add(doc.toJsonString());
    doc = LabDoc.fromJsonString(_redo.removeLast());
    _changed();
  }

  bool _editable({bool warn = true}) {
    if (_shut) {
      if (warn) _toast('اللوحة مقفولة. افتحها الأول من المقبض اللي على الباب.');
      return false;
    }
    if (_cab && doc.ducted && !running) {
      if (warn) _toast('الأسلاك جوه التراك والغطيان مقفولة. دوس «شيل غطيان التراك» عشان تعدّل.');
      return false;
    }
    if (_inExam) {
      if (warn) _toast('في الامتحان التعديل ممنوع: شغّل واضغط الضواغط وقِس فقط.');
      return false;
    }
    if (!running) return true;
    if (warn) _toast('افصل التغذية أولًا. التعديل على لوحة عليها جهد ممنوع.');
    AudioService.instance.sfx('soft_fail');
    return false;
  }

  void _toast(String m, {int seconds = 3}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(m),
        duration: Duration(seconds: seconds),
        action: seconds > 3 ? SnackBarAction(label: 'تمام', onPressed: () {}) : null,
      ));
  }

  // --------------------------------------------------------------- view helpers
  double get _scale => tc.value.getMaxScaleOnAxis();

  void _fit() {
    final sz = context.size;
    if (sz == null) return;
    final w = doc.totalW * kPx, h = doc.plateH * kPx;
    const top = 70.0, bottom = showUiBottom;
    final s = math.min((sz.width - 40) / w, (sz.height - top - bottom) / h);
    final dx = (sz.width - w * s) / 2, dy = top + (sz.height - top - bottom - h * s) / 2;
    tc.value = Matrix4.identity()
      ..translate(dx, dy)
      ..scale(s);
  }

  Offset _viewCenterMm() {
    final sz = context.size ?? const Size(800, 600);
    final p = tc.toScene(Offset(sz.width / 2, sz.height / 2));
    return p / kPx;
  }

  // --------------------------------------------------------------- hit tests
  Set<String> _hiddenTerms() {
    final h = <String>{};
    return h;
  }

  int _wiresOn(String k) => doc.wires.where((w) => w.a == k || w.b == k).length;

  /// the terminal under [mm]: within a fingertip on a touch screen, a little less with
  /// a mouse; never further than a few millimetres so the part's body stays grabbable
  String? _termAt(Offset mm, {double? px, double? capMm, String? except, bool free = false}) {
    final screen = px ?? (_touch ? 24.0 : 16.0);
    final r = math.max(3.8, math.min(screen / (_scale * kPx), capMm ?? (_touch ? 7.0 : 5.0)));
    final hidden = _hiddenTerms();
    String? best;
    var bd = r;
    for (final p in doc.parts.reversed) {
      for (final e in p.termsAbs().entries) {
        final k = '${p.id}.${e.key}';
        if (hidden.contains(k) || k == except) continue;
        final d = (e.value - mm).distance;
        if (d < bd) {
          if (free && _wiresOn(k) >= kMaxWiresPerTerm) continue;
          bd = d;
          best = k;
        }
      }
    }
    return best;
  }

  int? _wireAt(Offset mm) {
    final router = WireRouter(doc);
    final tol = math.max(2.4, 10 / (_scale * kPx));
    int? best;
    var bd = tol;
    for (var i = 0; i < doc.wires.length; i++) {
      final w = doc.wires[i];
      if (doc.termPos(w.a) == null || doc.termPos(w.b) == null) continue;
      final d = routeDistance(wirePath(router.route(w, i)), mm);
      if (d < bd) {
        bd = d;
        best = i;
      }
    }
    return best;
  }

  List<Placed> _drawOrder() {
    int rank(Placed p) => p.structural ? 0 : ((p.def == 'aux' || p.def == 'ptimer') ? 1 : (p.def == 'ol' ? 3 : 2));
    final l = [...doc.parts]..sort((a, b) => rank(a).compareTo(rank(b)));
    // the door shut: its devices are on its front, not on the open door on the bench
    if (_shut) l.removeWhere((p) => onDoor(doc, p));
    return l;
  }

  Placed? _partAt(Offset mm) {
    for (final p in _drawOrder().reversed) {
      if (p.rect.contains(mm)) return p;
    }
    return null;
  }

  // --------------------------------------------------------------- pointer handling
  // One finger: from a terminal it draws a wire (the end snaps to the nearest free
  // terminal, a magnifier shows what is under the finger, and the view pans when the
  // finger reaches the edge); from a part it moves the part; holding still on a
  // terminal for a moment picks up its part instead. A second finger cancels the edit
  // and the gesture becomes a pinch zoom. A double tap zooms onto a part and back.
  void _down(PointerDownEvent e) {
    _touch = e.kind == PointerDeviceKind.touch || e.kind == PointerDeviceKind.stylus;
    final mm = e.localPosition / kPx;
    if (_cab && _doorAnim.isAnimating) return;
    if (_shut) return _doorDown(e, mm);
    // the wires laid in the trunking: hands off the wiring (switches, meter still work)
    if (_cab && doc.ducted && !running && !meter) return;
    // in an exam the panel is read-only: off power only the meter's probes work
    if (_inExam && !running && (!meter || _termAt(mm) == null)) return;
    if (running) {
      if (meter) {
        final t = _termAt(mm);
        if (t != null) {
          _probe(t);
          return;
        }
      }
      final p = _partAt(mm);
      if (p != null && (p.d.engine == 'kc' || p.d.engine == 'relay')) {
        _plungerBy[e.pointer] = p.id;
        _force(p.id, true);
        return;
      }
      if (p != null) _runPress(p, e.pointer, true, mm);
      return;
    }
    if (_pointer != null) {
      // second finger: drop what the first one started and let the viewer zoom
      _abandonEdit();
      _multi = true;
      return;
    }
    _multi = false;
    _pointer = e.pointer;
    _downMm = mm;
    _downScreen = e.position;
    _moved = false;
    _blocked = false;
    final t0 = _termAt(mm);
    if (t0 != null) {
      if (!meter) {
        setState(() {
          _wireFrom = t0;
          _wireScreen = e.position;
        });
        // held still: the finger meant the part, not the terminal
        final p = _partAt(mm);
        if (p != null && (p.id == selPart || !p.structural)) {
          _hold?.cancel();
          _hold = Timer(const Duration(milliseconds: 300), () {
            if (!mounted || _pointer != e.pointer || _wireTo != null || _wireFrom == null) return;
            setState(() {
              _wireFrom = null;
              _wireScreen = null;
            });
            HapticFeedback.mediumImpact();
            _startPartDrag(p);
          });
        }
      }
      return;
    }
    // the selected wire: drag it to move a leg (square bends), hold it to bend freely
    if (!meter && selWire != null && selWire! < doc.wires.length && _grabWire(selWire!, mm)) {
      _hold?.cancel();
      final pointer = e.pointer;
      _hold = Timer(const Duration(milliseconds: 420), () {
        if (!mounted || _pointer != pointer || _bendMoved || _bendWire == null || _bendCorner) return;
        _freeBend(mm);
        HapticFeedback.mediumImpact();
      });
      return;
    }
    // a short touch leaves the part alone (the finger was after a terminal): only
    // holding it still picks it up
    final p = _partAt(mm);
    // the part already selected moves at once, no need to hold it again
    if (p != null && p.id == selPart && !_inExam) {
      _startPartDrag(p);
      return;
    }
    if (p != null && (p.id == selPart || !p.structural || p.def == 'din_rail' || p.def == 'duct')) {
      _hold?.cancel();
      final pointer = e.pointer;
      _hold = Timer(const Duration(milliseconds: 300), () {
        if (!mounted || _pointer != pointer || _multi) return;
        HapticFeedback.mediumImpact();
        AudioService.instance.sfx('part_select');
        setState(() {
          selPart = p.id;
          selWire = null;
        });
        _startPartDrag(p);
      });
    }
  }

  // --------------------------------------------------------------- bending wires
  /// the middle of a wire drawn as a free curve
  Offset? _curveMid(int i) {
    final path = wirePath(WireRouter(doc).route(doc.wires[i], i));
    for (final m in path.computeMetrics()) {
      final t = m.getTangentForOffset(m.length / 2);
      if (t != null) return t.position / kPx;
    }
    return null;
  }

  List<Offset> _routeOf(LabWire w) => [doc.termPos(w.a)!, ...w.pts, doc.termPos(w.b)!];

  /// start bending wire [i] if [mm] is on it; a free curve first becomes a square route
  /// through the finger
  bool _grabWire(int i, Offset mm) {
    final w = doc.wires[i];
    if (doc.termPos(w.a) == null || doc.termPos(w.b) == null) return false;
    final tol = math.max(2.4, (_touch ? 16 : 10) / (_scale * kPx));
    if (routeDistance(wirePath(WireRouter(doc).route(w, i)), mm) > tol) return false;
    _snapshot();
    _bendOrig = List.of(w.pts);
    _bendDown = mm;
    _bendCorner = false;
    final a = doc.termPos(w.a)!, b = doc.termPos(w.b)!;
    // an existing corner under the finger: it follows the finger in any direction
    var ck = -1;
    var cd = math.max(3.0, tol * 1.5);
    for (var k = 0; k < w.pts.length; k++) {
      final d = (w.pts[k] - mm).distance;
      if (d < cd) {
        cd = d;
        ck = k;
      }
    }
    if (ck >= 0) {
      _bendWire = i;
      _bendSeg = ck;
      _bendFree = true;
      _bendCorner = true;
      _bendMoved = false;
      setState(() {});
      return true;
    }
    if (w.pts.isEmpty) {
      final vert = doc.termDir(w.a).dy != 0;
      w.pts = vert ? [Offset(a.dx, mm.dy), Offset(b.dx, mm.dy)] : [Offset(mm.dx, a.dy), Offset(mm.dx, b.dy)];
      _bendWire = i;
      _bendSeg = 1;
      _bendHoriz = vert;
      _bendFree = false;
      _bendMoved = false;
      setState(() {});
      return true;
    }
    // the nearest leg
    final r = _routeOf(w);
    var best = 0;
    var bd = double.infinity;
    for (var k = 0; k < r.length - 1; k++) {
      final d = _segDist(mm, r[k], r[k + 1]);
      if (d < bd) {
        bd = d;
        best = k;
      }
    }
    final s0 = r[best], s1 = r[best + 1];
    _bendHoriz = (s1.dy - s0.dy).abs() <= (s1.dx - s0.dx).abs();
    // a leg that starts or ends on a terminal gets a corner there, so the terminal stays put
    var k = best;
    if (k == 0) {
      w.pts.insert(0, a);
      k = 1;
    }
    if (k == w.pts.length) w.pts.add(b);
    _bendWire = i;
    _bendSeg = k;
    _bendFree = false;
    _bendMoved = false;
    return true;
  }

  /// held on the wire: put a corner under the finger that follows it in any direction
  void _freeBend(Offset mm) {
    final i = _bendWire;
    if (i == null) return;
    final w = doc.wires[i];
    final r = _routeOf(w);
    var best = 0;
    var bd = double.infinity;
    for (var k = 0; k < r.length - 1; k++) {
      final d = _segDist(mm, r[k], r[k + 1]);
      if (d < bd) {
        bd = d;
        best = k;
      }
    }
    w.pts = _cleanBends(r.sublist(1, r.length - 1), r.first, r.last);
    // re-find the leg after cleaning, then put the free corner in it
    final r2 = _routeOf(w);
    best = 0;
    bd = double.infinity;
    for (var k = 0; k < r2.length - 1; k++) {
      final d = _segDist(mm, r2[k], r2[k + 1]);
      if (d < bd) {
        bd = d;
        best = k;
      }
    }
    w.pts.insert(best, mm);
    _bendSeg = best;
    _bendFree = true;
    setState(() {});
  }

  void _bendTo(Offset mm) {
    final w = doc.wires[_bendWire!];
    _bendMoved = true;
    if (_bendFree) {
      w.pts[_bendSeg] = mm;
    } else {
      final k = _bendSeg; // the leg runs from pts[k-1] to pts[k]
      final p0 = w.pts[k - 1], p1 = w.pts[k];
      w.pts[k - 1] = _bendHoriz ? Offset(p0.dx, mm.dy) : Offset(mm.dx, p0.dy);
      w.pts[k] = _bendHoriz ? Offset(p1.dx, mm.dy) : Offset(mm.dx, p1.dy);
    }
    setState(() {});
  }

  void _endBend() {
    final i = _bendWire;
    _bendWire = null;
    if (i == null || i >= doc.wires.length) return;
    final w = doc.wires[i];
    final a = doc.termPos(w.a), b = doc.termPos(w.b);
    if (!_bendMoved && _bendCorner) {
      // a tap on a corner: take it out
      w.pts.removeAt(_bendSeg);
      AudioService.instance.sfx('ui_tap');
      _changed();
      return;
    }
    if (!_bendMoved && !_bendFree) {
      // a tap on the selected wire: a new corner there, to drag into any shape
      w.pts = List.of(_bendOrig);
      if (a == null || b == null) return;
      final r = [a, ...w.pts, b];
      var best = 0;
      var bd = double.infinity;
      for (var k = 0; k < r.length - 1; k++) {
        final d = _segDist(_bendDown, r[k], r[k + 1]);
        if (d < bd) {
          bd = d;
          best = k;
        }
      }
      w.pts.insert(best, _bendDown);
      AudioService.instance.sfx('ui_tap');
      HapticFeedback.selectionClick();
      _changed();
      return;
    }
    // square legs get tidied; corners the user placed by hand stay where they are
    if (a != null && b != null && !_bendFree) w.pts = _cleanBends(w.pts, a, b);
    HapticFeedback.selectionClick();
    _changed();
  }

  /// drop repeated corners and corners that sit on a straight line
  List<Offset> _cleanBends(List<Offset> pts, Offset a, Offset b) {
    final all = [a, ...pts, b];
    final out = <Offset>[all.first];
    for (var i = 1; i < all.length; i++) {
      if ((all[i] - out.last).distance < 0.6) continue;
      out.add(all[i]);
    }
    var changed = true;
    while (changed && out.length > 2) {
      changed = false;
      for (var i = 1; i < out.length - 1; i++) {
        final u = out[i] - out[i - 1], v = out[i + 1] - out[i];
        if ((u.dx * v.dy - u.dy * v.dx).abs() < 0.5 * (u.distance + v.distance) && u.dx * v.dx + u.dy * v.dy > 0) {
          out.removeAt(i);
          changed = true;
          break;
        }
      }
    }
    return out.sublist(1, out.length - 1);
  }

  static double _segDist(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final l2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (l2 < 1e-6) return (p - a).distance;
    final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / l2).clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  /// moving parts carry the corners next to their terminals, so square routes stay square
  void _carryBends(Map<String, Offset> moved) {
    for (final w in doc.wires) {
      if (w.pts.isEmpty) continue;
      for (final end in [true, false]) {
        final key = end ? w.a : w.b;
        final d = moved[key.substring(0, key.indexOf('.'))];
        if (d == null) continue;
        final t = doc.termPos(key);
        if (t == null) continue;
        final old = t - d;
        final i = end ? 0 : w.pts.length - 1;
        final q = w.pts[i];
        if ((q.dx - old.dx).abs() < 0.6) w.pts[i] = Offset(q.dx + d.dx, q.dy);
        if ((q.dy - old.dy).abs() < 0.6) w.pts[i] = Offset(w.pts[i].dx, q.dy + d.dy);
      }
    }
  }

  void _startPartDrag(Placed p) {
    // a clip-on part (overload / aux block) is pulled off its contactor and moved alone
    final root = (p.attach != null && p.d.attachTo == null) ? doc.byId(p.attach!) ?? p : p;
    if (p.d.attachTo != null) _clipFrom = p.attach;
    setState(() => dragId = root.id);
    _partStart = Offset(root.x, root.y);
    final partners = {for (final m in doc.mech) if (m.contains(root.id)) m[0] == root.id ? m[1] : m[0]};
    // a DIN rail carries every part snapped onto it (and what is clipped onto those)
    final onRail = root.def == 'din_rail' ? doc.railLoad(root) : <String>{};
    _childStart
      ..clear()
      ..addEntries([
        for (final c in doc.parts)
          if (c.attach == root.id || partners.contains(c.id) || (c.attach != null && partners.contains(c.attach)) || onRail.contains(c.id))
            MapEntry(c.id, Offset(c.x, c.y))
      ]);
  }

  /// a rail with its load: does any carried part land on a part that stayed behind,
  /// or leave the plate?
  bool _railLoadCollides(Placed rail) {
    final moved = {rail.id, ..._childStart.keys};
    for (final id in _childStart.keys) {
      final c = doc.byId(id);
      if (c == null || c.structural) continue;
      final r = c.rect.deflate(0.8);
      if (!doc.plateRect.inflate(0.01).contains(r.topLeft) || !doc.plateRect.inflate(0.01).contains(r.bottomRight)) return true;
      for (final q in doc.parts) {
        if (moved.contains(q.id) || q.structural) continue;
        if (r.overlaps(q.rect.deflate(0.8))) return true;
      }
    }
    return false;
  }

  /// put a half-moved part back and drop a half-drawn wire (a second finger came down)
  void _abandonEdit() {
    _hold?.cancel();
    _stopEdgePan();
    if (_bendWire != null) {
      _bendMoved = true;
      _endBend();
    }
    if (dragId != null && _moved && _partStart != null) {
      final p = doc.byId(dragId!);
      if (p != null) {
        final d = Offset(p.x, p.y) - _partStart!;
        p.x = _partStart!.dx;
        p.y = _partStart!.dy;
        for (final c in doc.parts) {
          if (_childStart.containsKey(c.id)) {
            c.x -= d.dx;
            c.y -= d.dy;
          }
        }
        if (_clipFrom != null && p.d.attachTo != null) p.attach = _clipFrom;
      }
      if (_undo.isNotEmpty) _undo.removeLast(); // the snapshot taken when the move began
    }
    setState(() {
      dragId = null;
      _snapHost = null;
      _blocked = false;
      _wireFrom = null;
      _wireTo = null;
      _wireSnap = null;
      _wireScreen = null;
      _moved = false;
    });
  }

  void _wireDragTo(Offset mm, Offset screen) {
    final snap = _termAt(mm, px: _touch ? 44 : 26, capMm: 14, except: _wireFrom, free: true);
    if (snap != _wireSnap && snap != null) HapticFeedback.selectionClick();
    setState(() {
      _wireTo = mm;
      _wireSnap = snap;
      _wireScreen = screen;
    });
  }

  void _move(PointerMoveEvent e) {
    if (_multi) return;
    if (e.pointer == _pointer && _bendWire != null) {
      final mm = e.localPosition / kPx;
      if (!_bendMoved && (e.position - _downScreen).distance < 6) return;
      _hold?.cancel();
      _bendTo(mm);
      return;
    }
    // the finger slid away before the hold: it is panning, not picking up
    if (e.pointer == _pointer && dragId == null && _wireFrom == null && (e.position - _downScreen).distance > 10) _hold?.cancel();
    if (e.pointer == _pointer && _wireFrom != null && _downMm != null) {
      final mm = e.localPosition / kPx;
      if (_wireTo != null || (mm - _downMm!).distance > 2.5) {
        _hold?.cancel();
        _wireDragTo(mm, e.position);
        _edgePan ??= Timer.periodic(const Duration(milliseconds: 16), (_) => _panAtEdge());
      }
      return;
    }
    if (e.pointer != _pointer || dragId == null || _downMm == null) return;
    final mm = e.localPosition / kPx;
    final d = mm - _downMm!;
    if (!_moved && d.distance < 1.5) return;
    if (!_moved) {
      _snapshot();
      _moved = true;
    }
    final p = doc.byId(dragId!)!;
    if (p.d.attachTo != null && p.attach != null) p.attach = null; // lifted off
    final step = <String, Offset>{};
    final np = Offset(_partStart!.dx + d.dx, _partStart!.dy + d.dy);
    step[p.id] = np - Offset(p.x, p.y);
    p.x = np.dx;
    p.y = np.dy;
    for (final c in doc.parts) {
      final s = _childStart[c.id];
      if (s != null) {
        step[c.id] = Offset(s.dx + d.dx - c.x, s.dy + d.dy - c.y);
        c.x = s.dx + d.dx;
        c.y = s.dy + d.dy;
      }
    }
    _carryBends(step);
    _snapHost = _clipHost(p);
    _blocked = _snapHost == null && (_collides(p) || (p.def == 'din_rail' && _railLoadCollides(p)));
    setState(() {});
  }

  /// while a wire is dragged near the screen's edge, slide the plate the other way so
  /// the far end of a long wire can be reached without letting go
  void _panAtEdge() {
    final sp = _wireScreen;
    final sz = context.size;
    if (sp == null || sz == null || _wireFrom == null) {
      _stopEdgePan();
      return;
    }
    const band = 56.0, speed = 12.0;
    double push(double v, double max) => v < band ? (band - v) / band * speed : (v > max - band ? -(v - (max - band)) / band * speed : 0);
    final dx = push(sp.dx, sz.width), dy = push(sp.dy, sz.height);
    if (dx == 0 && dy == 0) return;
    tc.value = tc.value.clone()..translateByDouble(dx / _scale, dy / _scale, 0, 1);
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    _wireDragTo(tc.toScene(box.globalToLocal(sp)) / kPx, sp);
  }

  void _stopEdgePan() {
    _edgePan?.cancel();
    _edgePan = null;
  }

  void _up(PointerUpEvent e) {
    final mm = e.localPosition / kPx;
    if (running) {
      final pl = _plungerBy.remove(e.pointer);
      if (pl != null) _force(pl, false);
      _runPress(null, e.pointer, false);
      return;
    }
    if (_multi) {
      if (e.pointer == _pointer) _pointer = null;
      return;
    }
    if (e.pointer != _pointer) return;
    _pointer = null;
    _hold?.cancel();
    _stopEdgePan();
    if (_bendWire != null) {
      _endBend();
      return;
    }
    if (_wireFrom != null && _wireTo != null) {
      final from = _wireFrom!;
      final to = _wireSnap ?? _termAt(mm, except: from);
      setState(() {
        _wireFrom = null;
        _wireTo = null;
        _wireSnap = null;
        _wireScreen = null;
        pending = null;
      });
      if (to != null && to != from) {
        _connect(from, to);
        _chainFrom(to);
      } else {
        AudioService.instance.sfx('ui_whoosh');
      }
      return;
    }
    _wireFrom = null;
    _wireScreen = null;
    if (dragId != null && _moved) {
      final p = doc.byId(dragId!)!;
      _drop(p);
      setState(() => dragId = null);
      return;
    }
    setState(() => dragId = null);
    // the finger slid: it panned the view, which leaves a picked terminal picked
    if ((e.position - _downScreen).distance > 10) return;
    // double tap: zoom onto the part, or back out
    final now = DateTime.now();
    if (now.difference(_lastTap) < const Duration(milliseconds: 450) && (mm - _lastTapMm).distance < 8) {
      _lastTap = DateTime(0);
      setState(() => pending = _pendingBefore); // undo what the first tap did
      _zoomAt(mm);
      return;
    }
    _lastTap = now;
    _lastTapMm = mm;
    _pendingBefore = pending;
    _tap(mm);
  }

  void _cancel(PointerCancelEvent e) {
    if (running) {
      final pl = _plungerBy.remove(e.pointer);
      if (pl != null) _force(pl, false);
      _runPress(null, e.pointer, false);
      return;
    }
    if (e.pointer != _pointer) return;
    _pointer = null;
    _hold?.cancel();
    _stopEdgePan();
    if (_bendWire != null) _endBend();
    _wireFrom = null;
    _wireTo = null;
    _wireSnap = null;
    _wireScreen = null;
    if (dragId != null && _moved) _drop(doc.byId(dragId!)!);
    setState(() => dragId = null);
  }

  // --------------------------------------------------------------- zoom
  Timer? _zoomAnim;

  /// glide the view to [to] in a quarter of a second
  void _animateView(Matrix4 to) {
    _zoomAnim?.cancel();
    final from = tc.value.clone();
    final t0 = DateTime.now();
    _zoomAnim = Timer.periodic(const Duration(milliseconds: 16), (tm) {
      final k = (DateTime.now().difference(t0).inMilliseconds / 260).clamp(0.0, 1.0);
      final e = Curves.easeOutCubic.transform(k);
      final m = Matrix4.zero();
      for (var i = 0; i < 16; i++) {
        m.storage[i] = from.storage[i] + (to.storage[i] - from.storage[i]) * e;
      }
      if (!mounted) {
        tm.cancel();
        return;
      }
      tc.value = m;
      setState(() {});
      if (k >= 1) tm.cancel();
    });
  }

  /// zoom the view by [f] about the middle of the screen (the + / − buttons)
  void _zoomBy(double f) {
    final sz = context.size;
    if (sz == null) return;
    final s = _scale;
    final ns = (s * f).clamp(0.08, 6.0);
    final c = Offset(sz.width / 2, sz.height / 2);
    final p = tc.toScene(c);
    _animateView(Matrix4.identity()
      ..translateByDouble(c.dx - p.dx * ns, c.dy - p.dy * ns, 0, 1)
      ..scaleByDouble(ns, ns, ns, 1));
    AudioService.instance.sfx('ui_tap');
  }

  /// double tap: fill the screen with the part under the finger, or go back to the
  /// whole plate when already close
  void _zoomAt(Offset mm) {
    final sz = context.size;
    if (sz == null) return;
    final p = _partAt(mm);
    final r = p?.rect;
    if (r == null) {
      _fit();
      return;
    }
    const top = 80.0, bottom = showUiBottom;
    final ns = math.min((sz.width - 60) / (r.width * kPx), (sz.height - top - bottom - 40) / (r.height * kPx)).clamp(0.08, 6.0) * 0.8;
    if (_scale > ns * 0.85) {
      _fit();
      return;
    }
    final c = Offset(sz.width / 2, top + (sz.height - top - bottom) / 2);
    final m = r.center * kPx;
    _animateView(Matrix4.identity()
      ..translateByDouble(c.dx - m.dx * ns, c.dy - m.dy * ns, 0, 1)
      ..scaleByDouble(ns, ns, ns, 1));
    HapticFeedback.selectionClick();
  }

  void _tap(Offset mm) {
    final t = _termAt(mm);
    if (t != null && meter) {
      _probe(t);
      return;
    }
    if (t != null) {
      _terminalTap(t);
      return;
    }
    // a picked terminal stays picked until it is tapped again (or a second one is)
    if (pending != null) return;
    final w = _wireAt(mm);
    if (w != null) {
      AudioService.instance.sfx('ui_tap');
      setState(() {
        selWire = w;
        selPart = null;
      });
      if (!_bendHinted) {
        _bendHinted = true;
        _toast('السلك المحدد: اسحبه لتعديل مساره بزوايا 90°، اضغط عليه ضغطة لإضافة نقطة ثني، واسحب أي نقطة في أي اتجاه. ضغطة على النقطة تشيلها.');
      }
      return;
    }
    // a short tap on a part does nothing to it (hold it to pick it up and select it);
    // a tap on the empty plate clears the selection
    final p = _partAt(mm);
    if (p != null && p.id == selPart) return;
    setState(() {
      selPart = null;
      selWire = null;
    });
  }

  void _terminalTap(String t) {
    final count = _wiresOn(t);
    if (pending == null) {
      if (count >= kMaxWiresPerTerm) {
        _toast('الطرف عليه $kMaxWiresPerTerm أسلاك بالفعل، وده أقصى عدد تحت مسمار واحد.');
        AudioService.instance.sfx('soft_fail');
        return;
      }
      AudioService.instance.sfx('ui_tap');
      setState(() {
        pending = t;
        selPart = null;
        selWire = null;
      });
      return;
    }
    if (t == pending) {
      setState(() => pending = null);
      return;
    }
    final a = pending!;
    pending = null;
    _connect(a, t);
    _chainFrom(t);
  }

  /// chain wiring: the next wire starts at [t] (when it has room for one more)
  void _chainFrom(String t) {
    if (!_chain || _wiresOn(t) >= kMaxWiresPerTerm) return;
    setState(() => pending = t);
  }

  /// a new wire between two terminals (at most [kMaxWiresPerTerm] under one screw)
  void _connect(String a, String t) {
    if (_wiresOn(a) >= kMaxWiresPerTerm || _wiresOn(t) >= kMaxWiresPerTerm) {
      _toast('الطرف عليه $kMaxWiresPerTerm أسلاك بالفعل، وده أقصى عدد تحت مسمار واحد.');
      AudioService.instance.sfx('soft_fail');
      setState(() {});
      return;
    }
    if (doc.wires.any((w) => (w.a == t && w.b == a) || (w.b == t && w.a == a))) {
      setState(() {});
      return;
    }
    _snapshot();
    final c = color == 'auto' ? _autoColor(a, t) : color;
    doc.wires.add(LabWire(a, t, c));
    HapticFeedback.lightImpact();
    AudioService.instance.sfx('screw_tighten');
    _changed();
  }

  void _probe(String t) {
    AudioService.instance.sfx('meter_beep');
    setState(() {
      if (probeRed == null || (probeRed != null && probeBlack != null)) {
        probeRed = t;
        probeBlack = null;
      } else {
        probeBlack = t;
      }
    });
  }

  /// what the multimeter shows between the two probes
  (String, String) _reading() {
    final a = probeRed, b = probeBlack;
    if (a == null || b == null) return ('- - -', 'ضع المجسّ الأحمر ثم الأسود على طرفين');
    if (running) {
      final n = sim!.nets!;
      final v = n.vAcross(a, b);
      final g = n.group(a) ?? n.group(b) ?? 'M';
      final dc = g.startsWith('D:');
      return ('${v.toStringAsFixed(v < 100 ? 1 : 0)} V ${dc ? 'DC' : 'AC'}', 'قياس الجهد: ${_pretty(a)} ↔ ${_pretty(b)}');
    }
    final l = doc.toLab();
    fault?.applyTo(l);
    for (final f in _examFaults) {
      f.applyTo(l);
    }
    final n = l.buildNets();
    if (n.same(a, b)) return ('0.0 Ω', 'توصيل: ${_pretty(a)} ↔ ${_pretty(b)}');
    final ia = a.indexOf('.'), ib = b.indexOf('.');
    final pa = a.substring(0, ia), ta = a.substring(ia + 1), tb = b.substring(ib + 1);
    if (pa == b.substring(0, ib)) {
      final c = l.byId(pa);
      final pair = {ta, tb};
      if (c != null && c.t.coil != null && pair.containsAll(c.t.coil!)) {
        if (c.s.fault == 'coil_open' || c.s.dead) return ('OL', 'الملف مقطوع: ${_pretty(a)} ↔ ${_pretty(b)}');
        final r = c.type == 'timer' || c.type == 'tsd' || c.type == 'counter' ? 'electronic' : (((c.p['coilV'] as num?) ?? 220) < 50 ? '68' : '580');
        return (r == 'electronic' ? '— —' : '$r Ω', r == 'electronic' ? 'مدخل إلكتروني: لا يُقاس بالأوم' : 'مقاومة الملف ${c.id}');
      }
      if (c != null && c.type == 'lamp' && pair.containsAll(const ['X1', 'X2'])) {
        return c.s.fault == 'lamp_dead' ? ('OL', 'اللمبة مفتوحة') : ('1.2 kΩ', 'مقاومة اللمبة ${c.id}');
      }
      if (c != null && c.type == 'motor') {
        const w = [{'U1', 'U2'}, {'V1', 'V2'}, {'W1', 'W2'}];
        if (w.any((x) => x.containsAll(pair))) return ('2.4 Ω', 'مقاومة ملف المحرك ${c.id}');
      }
    }
    return ('OL', 'لا يوجد توصيل (دائرة مفتوحة)');
  }

  String _pretty(String key) {
    final i = key.indexOf('.');
    final p = doc.byId(key.substring(0, i));
    return '${p == null ? key.substring(0, i) : doc.label(p)}:${p?.d.printed(key.substring(i + 1)) ?? key.substring(i + 1)}';
  }

  String _autoColor(String a, String b) {
    String col(String key) {
      final i = key.indexOf('.');
      final p = doc.byId(key.substring(0, i));
      final t = key.substring(i + 1);
      if (p == null) return '';
      if (t == 'PE') return 'ge';
      if (t == 'N' || t == 'N2') return 'bu';
      if (p.def == 'psu' && (t == 'P' || t == 'P2' || t == 'M' || t == 'M2')) return 'db';
      const pole = {'1': 'br', '2': 'br', '3': 'bk', '4': 'bk', '5': 'gy', '6': 'gy', '7': 'bu', '8': 'bu'};
      if (const {'supply'}.contains(p.def)) return {'L1': 'br', 'L2': 'bk', 'L3': 'gy'}[t] ?? '';
      if (const {'mcb3', 'mcb4', 'mpcb', 'kc', 'ol'}.contains(p.def)) return pole[t] ?? '';
      if (p.d.engine == 'motor') return {'U1': 'br', 'V1': 'bk', 'W1': 'gy', 'U2': 'br', 'V2': 'bk', 'W2': 'gy'}[t] ?? '';
      return '';
    }

    final ca = col(a), cb = col(b);
    if (ca == 'ge' || cb == 'ge') return 'ge';
    if (ca == 'bu' || cb == 'bu') return 'bu';
    if (ca == 'db' || cb == 'db') return 'db';
    if (ca.isNotEmpty && ca == cb) return ca;
    if (ca.isNotEmpty && cb.isNotEmpty) return ca;
    return 'rd';
  }

  /// the part's name: renaming a contactor carries its wires and blocks along; naming an
  /// auxiliary block after a contactor clips the block onto that contactor
  Widget _nameField(Placed p, BuildContext ctx, StateSetter set) {
    final c = TextEditingController(text: doc.label(p));
    void apply() {
      final to = c.text.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9_]'), '');
      if (to.isEmpty || to == doc.label(p)) return;
      final host = doc.byId(to);
      if (p.def == 'aux' && host != null && host.d.engine == 'kc') {
        _linkAux(p, host);
        set(() {});
        return;
      }
      if (ex != null) {
        _toast('في التمرين الأسماء ثابتة عشان فحص التوصيل يطابق المخطط.');
        return;
      }
      if (host != null) {
        _toast('الاسم $to مستخدم لمكوّن تاني.');
        AudioService.instance.sfx('soft_fail');
        return;
      }
      _snapshot();
      final from = p.id;
      doc.renamePart(p, to);
      if (selPart == from) selPart = to;
      _toast('اتغيّر الاسم من $from إلى $to.');
      _changed();
      set(() {});
    }

    return Row(children: [
      Expanded(
        child: TextField(
          controller: c,
          textDirection: TextDirection.ltr,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            labelText: p.def == 'aux' ? 'الاسم (اكتب اسم الكونتاكتور، مثلًا K1، عشان يتربط بيه)' : 'اسم المكوّن',
            isDense: true,
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (_) => apply(),
        ),
      ),
      const SizedBox(width: 8),
      FilledButton(onPressed: apply, child: const Text('حفظ')),
    ]);
  }

  /// resize a part (and whatever is clipped on it); the top-left corner stays put
  void _resize(Placed p, double k, StateSetter set, {bool snapshot = true}) {
    k = (k * 20).roundToDouble() / 20;
    k = k.clamp(0.5, 2.0).toDouble();
    if ((k - p.scale).abs() < 0.001) return;
    if (snapshot) _snapshot();
    final old = {for (final w in doc.wires) w: (doc.termPos(w.a), doc.termPos(w.b))};
    if (k == 1.0) {
      p.p.remove('scale');
    } else {
      p.p['scale'] = k;
    }
    for (final c in doc.parts.where((c) => c.attach == p.id)) {
      placeAttached(c, p);
    }
    // wires with hand-made bends: the corners next to the moved terminals follow them
    for (final e in old.entries) {
      final w = e.key;
      if (w.pts.isEmpty) continue;
      final (oa, ob) = e.value;
      final na = doc.termPos(w.a), nb = doc.termPos(w.b);
      if (oa != null && na != null && oa != na) {
        final q = w.pts.first;
        w.pts[0] = Offset((q.dx - oa.dx).abs() < 0.6 ? na.dx : q.dx, (q.dy - oa.dy).abs() < 0.6 ? na.dy : q.dy);
      }
      if (ob != null && nb != null && ob != nb) {
        final q = w.pts.last;
        w.pts[w.pts.length - 1] = Offset((q.dx - ob.dx).abs() < 0.6 ? nb.dx : q.dx, (q.dy - ob.dy).abs() < 0.6 ? nb.dy : q.dy);
      }
    }
    set(() {});
    _changed();
  }

  /// reversing contactor: two contactors side by side with a mechanical interlock between them
  void _addReversing() {
    _addPart('kc');
    final a = doc.parts.last;
    if (a.def != 'kc') return;
    final b = Placed(doc.nextId('K'), 'kc', a.x + a.size.width + 4, a.y, p: {...kLabParts['kc']!.params});
    doc.parts.add(b);
    if (_collides(b)) {
      // no room on the right: try the left
      b.x = a.x - b.size.width - 4;
      if (_collides(b)) {
        doc.parts.remove(b);
        _toast('لا توجد مساحة لكونتاكتور ثانٍ بجانب ${a.id}. أفسح مكانًا على القضيب ثم حاول مرة أخرى.');
        return;
      }
    }
    doc.mech.add([a.id, b.id]);
    AudioService.instance.sfx('din_rail_click');
    _toast('كونتاكتور عاكس: ${a.id} و ${b.id} بينهما منع تداخل ميكانيكي، فلا يُغلقان معًا. لكل واحد اسمه وممكن تركّب على كل واحد بلوك مساعد (اسحبه جنبه، أو سمّيه باسمه).');
    _changed();
  }

  // --------------------------------------------------------------- placing
  /// contactor a dragged clip-on part would plug into (its terminals line up within 18 mm)
  Placed? _clipHost(Placed p) {
    final want = p.d.attachTo;
    if (want == null) return null;
    Placed? best;
    var bd = 18.0;
    for (final q in doc.parts) {
      if (q.d.engine != want || q.id == p.id) continue;
      if (doc.parts.any((o) => o.attach == q.id && o.def == p.def && o.id != p.id)) continue;
      // an auxiliary block can go on either flank of the contactor
      for (final side in (p.def == 'aux' || p.def == 'ptimer') ? const ['l', 'r'] : const ['l']) {
        final ghost = Placed('${p.id}~', p.def, 0, 0, p: {'side': side});
        placeAttached(ghost, q);
        final dd = (Offset(ghost.x, ghost.y) - Offset(p.x, p.y)).distance;
        if (dd < bd) {
          bd = dd;
          best = q;
          _clipSide = side;
        }
      }
    }
    return best;
  }

  String _clipSide = 'l';

  /// the flank of [host] an auxiliary block fits on: left unless something is there
  /// (the other contactor of a reversing pair), then right
  String _freeFlank(Placed aux, Placed host) {
    for (final side in const ['l', 'r']) {
      final g = Placed('${aux.id}~', aux.def, 0, 0, p: {'side': side});
      placeAttached(g, host);
      final r = g.rect.deflate(1);
      final hit = doc.parts.any((o) => o.id != aux.id && o.id != host.id && !o.structural && o.attach != host.id && o.rect.overlaps(r));
      if (!hit) return side;
    }
    return 'l';
  }

  /// clip [aux] onto [host] (named on the block, or picked from the list)
  void _linkAux(Placed aux, Placed host) {
    final other = doc.parts.where((o) => o.attach == host.id && o.def == aux.def && o.id != aux.id);
    if (other.isNotEmpty) {
      _toast('الكونتاكتور ${host.id} عليه بلوك مساعد بالفعل (${other.first.id}).');
      AudioService.instance.sfx('soft_fail');
      return;
    }
    _snapshot();
    aux.p['side'] = _freeFlank(aux, host);
    aux.attach = host.id;
    placeAttached(aux, host);
    AudioService.instance.sfx('din_rail_click');
    _toast('اتربط البلوك المساعد بالكونتاكتور ${host.id}: نقطه بتشتغل مع ملف ${host.id}.');
    _changed();
  }

  bool _collides(Placed p) {
    // a contactor and everything clipped onto it count as one block
    final root = p.attach != null ? (doc.byId(p.attach!) ?? p) : p;
    final family = {p.id, root.id, for (final c in doc.parts) if (c.attach == root.id) c.id};
    final mine = [for (final q in doc.parts) if (family.contains(q.id)) q.rect.deflate(0.8)];
    for (final q in doc.parts) {
      if (family.contains(q.id)) continue;
      if (q.def == 'din_rail' && !p.structural) continue;
      if (p.def == 'din_rail' && !q.structural) continue;
      if (p.structural && q.structural && (p.def == 'din_rail') != (q.def == 'din_rail')) {
        // a rail may cross a duct only at its ends — keep it simple: no overlap
      }
      for (final r in mine) {
        if (r.overlaps(q.rect.deflate(0.8))) return true;
      }
    }
    final areas = [doc.plateRect, if (p.d.mount == Mount.free && doc.benchRect != null) doc.benchRect!];
    for (final r in mine) {
      if (!areas.any((a) => a.inflate(0.01).contains(r.topLeft) && a.inflate(0.01).contains(r.bottomRight))) return true;
    }
    return false;
  }

  void _drop(Placed p) {
    // DIN mounting: snap the part's centre line onto the nearest rail
    if (p.d.mount == Mount.din && p.attach == null && p.d.attachTo == null) {
      Placed? best;
      var bd = 40.0;
      for (final r in doc.parts.where((q) => q.def == 'din_rail')) {
        final cy = r.y + r.size.height / 2;
        final pc = p.y + p.size.height / 2;
        if (p.x + p.size.width < r.x || p.x > r.x + r.len) continue;
        if ((cy - pc).abs() < bd) {
          bd = (cy - pc).abs();
          best = r;
        }
      }
      if (best != null) {
        final dy = best.y + best.size.height / 2 - (p.y + p.size.height / 2);
        p.y += dy;
        for (final c in doc.parts.where((c) => c.attach == p.id)) {
          c.y += dy;
        }
      }
    }
    // clip-on parts: attach to the contactor under them
    final prevHost = _clipFrom;
    if (p.d.attachTo != null) {
      final host = _clipHost(p);
      _snapHost = null;
      if (host != null) {
        p.attach = host.id;
        if (p.def == 'aux') p.p['side'] = _clipSide;
        placeAttached(p, host);
        if (_clipFrom != host.id) _toast('تم تركيب ${p.d.nameAr} ${p.id} على الكونتاكتور ${host.id}.');
      } else {
        p.attach = null;
        if (_clipFrom != null && _clipFrom!.isNotEmpty) _toast('فُكّ ${p.id} من الكونتاكتور ${_clipFrom!}. اسحبه قريبًا من مخارج كونتاكتور ليُركَّب عليه.');
      }
      _clipFrom = null;
    }
    // door devices snap into the nearest free hole of the door
    final door = doc.doorRect;
    if (p.d.side.isNotEmpty && door != null && door.contains(p.rect.center)) {
      final taken = {
        for (final o in doc.parts)
          if (o.id != p.id && o.d.side.isNotEmpty) o.rect.center
      };
      Offset? best;
      var bd = double.infinity;
      for (final h in doc.doorHoles()) {
        if (taken.any((t) => (t - h).distance < 20)) continue;
        final dd = (h - p.rect.center).distance;
        if (dd < bd) {
          bd = dd;
          best = h;
        }
      }
      if (best != null) {
        p.x = best.dx - p.size.width / 2;
        p.y = best.dy - p.size.height / 2;
      }
    }
    // snap to 1 mm
    final sx = p.x.roundToDouble() - p.x, sy = p.y.roundToDouble() - p.y;
    p.x += sx;
    p.y += sy;
    for (final c in doc.parts.where((c) => c.attach == p.id || _childStart.containsKey(c.id))) {
      c.x += sx;
      c.y += sy;
    }
    if (_collides(p) || (p.def == 'din_rail' && _railLoadCollides(p))) {
      final dx = _partStart!.dx - p.x, dy = _partStart!.dy - p.y;
      p.x += dx;
      p.y += dy;
      for (final c in doc.parts.where((c) => c.attach == p.id || _childStart.containsKey(c.id))) {
        final s = _childStart[c.id];
        if (s != null) {
          c.x = s.dx;
          c.y = s.dy;
        }
      }
      if (p.d.attachTo != null && prevHost != null && prevHost.isNotEmpty) {
        // dropped on a busy spot: it goes back onto its contactor
        final h = doc.byId(prevHost);
        if (h != null) {
          p.attach = h.id;
          placeAttached(p, h);
        }
      }
      if (_undo.isNotEmpty) _undo.removeLast();
      _toast('المكان مشغول. اترك مسافة بين المكونات.');
      AudioService.instance.sfx('soft_fail');
    } else {
      AudioService.instance.sfx(p.d.mount == Mount.din ? 'din_rail_click' : 'assemble_snap');
    }
    _blocked = false;
    _changed();
  }

  void _addPart(String def) {
    if (!_editable()) return;
    if (def == 'kc_rev') {
      _addReversing();
      return;
    }
    final d = kLabParts[def]!;
    final c = _viewCenterMm();
    final id = doc.nextId(d.prefix);
    final p = Placed(id, def, 0, 0, p: {
      ...d.params,
      if (kStructural.contains(def)) 'len': 400.0,
    });
    // motors, machines and door devices start on the bench, the rest on the plate
    final bench = doc.benchRect;
    final area = (p.d.mount == Mount.free && bench != null && (p.d.machine != null || p.d.engine.startsWith('motor') || p.d.side.isNotEmpty))
        ? bench
        : doc.plateRect;
    final cc = area.contains(c) ? c : area.center;
    double cx(double v) => v.clamp(area.left, math.max(area.left, area.right - p.size.width)).toDouble();
    double cy(double v) => v.clamp(area.top, math.max(area.top, area.bottom - p.size.height)).toDouble();
    p.x = cx(cc.dx - p.size.width / 2);
    p.y = cy(cc.dy - p.size.height / 2);
    // find a free spot near the centre
    for (var i = 0; i < 240 && _collides(p); i++) {
      final a = i * 0.7, r = 6.0 + i * 3;
      p.x = cx(cc.dx - p.size.width / 2 + math.cos(a) * r);
      p.y = cy(cc.dy - p.size.height / 2 + math.sin(a) * r);
    }
    if (p.d.machine != null) {
      final m = doc.parts.where((q) => q.d.engine == 'motor' || q.d.engine == 'motor1').firstOrNull;
      if (m != null) p.p['motor'] = m.id;
    }
    // a motor added after its machine drives the machines that have none yet
    if (p.d.engine == 'motor' || p.d.engine == 'motor1') {
      for (final q in doc.parts.where((q) => q.d.machine != null && (q.p['motor'] == null || doc.byId(q.p['motor'] as String) == null))) {
        q.p['motor'] = p.id;
      }
    }
    _snapshot();
    doc.parts.add(p);
    _partStart = Offset(p.x, p.y);
    _childStart.clear();
    if (p.d.attachTo != null) {
      _clipFrom = '';
      _toast(p.def == 'ol'
          ? 'اسحب الأوفرلود إلى أسفل الكونتاكتور حتى يتلوّن الكونتاكتور بالأخضر، ثم اتركه ليُركَّب.'
          : 'اسحب بلوك النقاط إلى جانب الكونتاكتور حتى يتلوّن بالأخضر، ثم اتركه ليُركَّب.');
    }
    _drop(p);
    if (doc.parts.contains(p)) selPart = p.id;
    selWire = null;
    _changed();
  }

  void _deleteSel() {
    if (!_editable()) return;
    _snapshot();
    if (selWire != null && selWire! < doc.wires.length) {
      doc.wires.removeAt(selWire!);
      selWire = null;
    } else if (selPart != null) {
      final p = doc.byId(selPart!);
      if (p != null) doc.removePart(p);
      selPart = null;
    }
    AudioService.instance.sfx('ui_whoosh');
    _changed();
  }

  /// take every wire off the board (the parts stay) so the wiring can start over
  Future<void> _clearWires() async {
    if (!_editable()) return;
    if (doc.wires.isEmpty) return _toast('مفيش أسلاك على اللوحة.');
    if (fault != null) return _toast('خلّص العطل الأول أو اقفله، وبعدين امسح الأسلاك.');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('مسح كل الأسلاك؟'),
        content: Text('هيتشال ${doc.wires.length} سلك من اللوحة، والمكونات هتفضل مكانها. تقدر ترجعهم بزر «تراجع».'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('لا')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: CC.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('امسح الأسلاك')),
        ],
      ),
    );
    if (ok != true || !mounted || !_editable()) return;
    _snapshot();
    doc.wires.clear();
    selWire = null;
    pending = null;
    AudioService.instance.sfx('ui_whoosh');
    _changed();
    _toast('اتمسحت الأسلاك. ابدأ التوصيل من جديد.');
  }

  /// lay every wire neatly: square legs round the parts, runs side by side
  void _tidyWires() {
    if (!_editable()) return;
    if (doc.wires.isEmpty) return _toast('وصّل الأول، وبعدين نسّق الأسلاك.');
    _snapshot();
    final n = tidyWires(doc);
    if (n == 0) {
      _undo.removeLast();
      return _toast('معرفتش ألاقي طريق مرتب للأسلاك. جرّب تبعد المكونات عن بعض شوية.');
    }
    AudioService.instance.sfx('ui_whoosh');
    _changed();
    final left = doc.wires.length - n;
    _toast(left == 0
        ? 'اتنسقت الأسلاك ($n سلك). لو عايز ترجع زي ما كانت دوس «تراجع».'
        : 'اتنسق $n سلك، و$left سلك ملقتلوش طريق فساب زي ما هو.');
  }

  // --------------------------------------------------------------- closed panel
  /// a touch on the shut door: its handle, the main isolator, the devices on its front;
  /// the machine and motors on the bench still answer while the line runs
  void _doorDown(PointerDownEvent e, Offset mm) {
    final f = cabinetFront(doc);
    if (f.handle.inflate(10).contains(mm)) return _openCabinet();
    if (f.isolator.inflate(6).contains(mm)) return _power();
    for (final x in f.faces.entries) {
      if (!x.value.inflate(8).contains(mm)) continue;
      final p = doc.byId(x.key);
      if (p == null) return;
      if (!running) {
        AudioService.instance.sfx('pushbutton_click');
        _toast('مفيش كهربا: لفّ مفتاح العزل الرئيسي (الأصفر) على I الأول.');
        return;
      }
      _runPress(p, e.pointer, true, mm);
      return;
    }
    if (running) {
      final p = _partAt(mm);
      if (p != null && p.x >= doc.plateW) _runPress(p, e.pointer, true, mm);
    }
  }

  void _openCabinet() {
    if (running) {
      AudioService.instance.sfx('soft_fail');
      _toast('افصل مفتاح العزل الأول: الباب مربوط بمفتاح العزل ومايتفتحش والكهربا واصلة.');
      return;
    }
    AudioService.instance.sfx('estop_latch');
    setState(() {
      doc.cab = 'open';
      schemOpen = ex != null;
    });
    _doorAnim.reverse(from: 1);
    _persist();
    _toast(doc.ducted
        ? 'اللوحة مفتوحة. الأسلاك جوه التراك: شيل الغطيان لو عايز تعدّل.'
        : 'اللوحة مفتوحة: الضهر فيه القواطع والكونتاكتورات، والباب المفتوح على المنضدة فيه ضهر الضواغط واللمبات. وصّل براحتك وجرّب.');
  }

  Future<void> _closeCabinet() async {
    if (running) {
      AudioService.instance.sfx('soft_fail');
      return _toast('افصل التغذية الأول، وبعدين اقفل الباب.');
    }
    final e = ex;
    if (e != null && !doc.toLab().wiringDiff(e.reference).ok) {
      AudioService.instance.sfx('soft_fail');
      _toast('التوصيل لسه مش مطابق للمخطط. صلّحه الأول، وبعدين اقفل اللوحة.');
      _checkWiring();
      return;
    }
    if (!doc.ducted) {
      AudioService.instance.sfx('soft_fail');
      return _toast('الأسلاك لسه سايبة برة التراك. دوس «دخّل الأسلاك في التراك» الأول عشان الباب يقفل عليها.');
    }
    AudioService.instance.sfx('ui_whoosh');
    setState(() {
      selPart = null;
      selWire = null;
      pending = null;
      meter = false;
      probeRed = null;
      probeBlack = null;
      schemOpen = false;
      libOpen = false;
    });
    await _doorAnim.forward(from: 0);
    if (!mounted) return;
    AudioService.instance.sfx('estop_latch');
    setState(() => doc.cab = 'closed');
    _persist();
    _toast('اللوحة اتقفلت. لفّ مفتاح العزل على I، وشغّل الخط من ضواغط الباب.');
  }

  /// lay every wire into the trunking and put the covers on
  void _ductWires() {
    if (doc.ducted) return;
    if (running) return _toast('افصل التغذية الأول، وبعدين رتّب الأسلاك.');
    if (doc.wires.isEmpty) return _toast('وصّل الأول، وبعدين دخّل الأسلاك في التراك.');
    _snapshot();
    final n = tidyWires(doc, ducts: doc.ductRects);
    if (n == 0) {
      _undo.removeLast();
      return _toast('معرفتش أدخّل الأسلاك في التراك. جرّب تاني بعد ما تراجع التوصيل.');
    }
    doc.ducted = true;
    selWire = null;
    AudioService.instance.sfx('ui_whoosh');
    _coverAnim.forward(from: 0);
    _changed();
    final left = doc.wires.length - n;
    _toast(left == 0 ? 'الأسلاك اتسحبت جوه التراك واتقفل عليها الغطا ($n سلك). دلوقتي تقدر تقفل اللوحة.' : 'دخل $n سلك التراك، و$left سلك ملقاش طريق فساب زي ما هو.');
  }

  void _unductWires() {
    if (!doc.ducted) return;
    if (running) return _toast('افصل التغذية الأول.');
    _snapshot();
    doc.ducted = false;
    AudioService.instance.sfx('ui_whoosh');
    _coverAnim.reverse(from: 1);
    _changed();
    _toast('الغطيان اتشالت: تقدر تعدّل التوصيل، وبعدين دخّل الأسلاك تاني.');
  }

  /// the circuit's labels for the door devices ("تشغيل", "عطل"…)
  Map<String, String>? _labels;
  String _labelOf(String id) {
    _labels ??= {
      for (final spec in ex?.circuit.parts ?? const <PartSpec>[])
        if (spec() case final c when c.p['lb'] is String) c.id: c.p['lb'] as String
    };
    return _labels![id] ?? '';
  }

  /// the shut door, swinging open on its hinges (right edge) as [_doorAnim] runs down
  List<Widget> _doorLayer() {
    final f = cabinetFront(doc);
    final v = Curves.easeInOutCubic.transform(_doorAnim.value);
    final full = _doorAnim.value > 0.999;
    final l = sim;
    final n = l?.nets;
    double vac(String a, String b) => n?.vAcross(a, b) ?? 0;
    final phases = [for (final ph in const ['L1', 'L2', 'L3']) vac('X0.$ph', 'X0.N') > 100];
    final volts = vac('X0.L1', 'X0.L2');
    var amps = 0.0;
    for (final c in l?.comps ?? const <Comp>[]) {
      if (c.type == 'motor' || c.type == 'motor1') amps += c.s.current;
    }
    final bench = [
      for (final p in doc.parts)
        if (!p.structural && p.x >= doc.plateW && !onDoor(doc, p) && (p.d.engine.startsWith('motor') || p.d.machine != null)) p.rect.topCenter + const Offset(0, 4)
    ];
    final title = 'لوحة ${ex?.circuit.short ?? 'التحكم'}';
    Widget meter(Rect r, String sprite, double value, double max, String unit) {
      final i = Sprites.of(sprite);
      final h = i == null ? r.height : r.width * i.hMm / i.wMm;
      return Positioned(
        left: r.left * kPx,
        top: (r.center.dy - h / 2) * kPx,
        width: r.width * kPx,
        height: h * kPx,
        child: Stack(fit: StackFit.expand, children: [
          if (i != null) Image.asset(i.asset, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
          CustomPaint(painter: MeterDialPainter(value, max, unit)),
        ]),
      );
    }

    final door = Stack(clipBehavior: Clip.none, children: [
      Positioned.fill(
          child: CustomPaint(
              painter: CabinetDoorPainter(doc, f, title, phases: phases, isoOn: running, cableTo: full ? bench : const []))),
      meter(f.voltmeter, 'voltmeter', volts, 500, 'V'),
      meter(f.ammeter, 'ammeter', amps, 60, 'A'),
      for (final x in f.faces.entries)
        if (doc.byId(x.key) case final p?) ..._doorFace(p, x.value),
    ]);
    final m = Matrix4.identity()
      ..setEntry(3, 2, 0.0007)
      ..rotateY((1 - v) * math.pi * 0.47);
    return [
      Positioned.fill(
        child: IgnorePointer(
          child: Opacity(
            opacity: (v * 2.5).clamp(0.0, 1.0).toDouble(),
            child: Transform(transform: m, origin: Offset(f.door.right * kPx, 0), child: door),
          ),
        ),
      ),
    ];
  }

  /// a door device as seen from the front: its face in the door, lit, pressed or turned
  List<Widget> _doorFace(Placed p, Rect r) {
    final c = sim?.byId(p.id);
    final eng = p.d.engine;
    Widget img = Image.asset(p.d.info?.asset ?? '', fit: BoxFit.contain, filterQuality: FilterQuality.medium);
    if (eng == 'lamp' && p.p['col'] == 'b') {
      img = ColorFiltered(colorFilter: const ColorFilter.matrix([1, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 0]), child: img);
    }
    if (eng == 'sel') img = Transform.rotate(angle: (c?.s.pos ?? 0) != 0 ? 0.7 : -0.7, child: img);
    if (c != null && c.s.pr) {
      img = Transform.scale(scale: 0.92, child: ColorFiltered(colorFilter: const ColorFilter.mode(Color(0x38000000), BlendMode.srcATop), child: img));
    }
    final lit = eng == 'lamp' && c != null && c.s.v > c.num_('V') * 0.6 && !c.s.dead && c.s.fault != 'lamp_dead';
    final col = switch (p.p['col'] ?? p.d.params['col']) {
      'r' => const Color(0xFFFF3B30),
      'y' => const Color(0xFFFFC21A),
      'b' => const Color(0xFF3D8BFF),
      _ => const Color(0xFF2FE07A)
    };
    final lens = r.width * 0.62 * kPx;
    final lb = _labelOf(p.id);
    final tag = [
      if (eng == 'estop' && c != null && c.s.lat) 'مضغوط',
      if (eng == 'sel') (c?.s.pos ?? 0) != 0 ? '1' : '0',
    ];
    return [
      Positioned(left: r.left * kPx, top: r.top * kPx, width: r.width * kPx, height: r.height * kPx, child: img),
      if (lit)
        Positioned(
          left: r.center.dx * kPx - lens / 2,
          top: r.center.dy * kPx - lens / 2,
          width: lens,
          height: lens,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [Colors.white.withValues(alpha: 0.95), col, col.withValues(alpha: 0.85)], stops: const [0, 0.45, 1]),
              boxShadow: [BoxShadow(color: col.withValues(alpha: 0.85), blurRadius: 60, spreadRadius: 12), BoxShadow(color: col.withValues(alpha: 0.6), blurRadius: 16)],
            ),
          ),
        ),
      Positioned(
        left: (r.center.dx - 40) * kPx,
        width: 80 * kPx,
        top: (r.bottom + 5) * kPx,
        child: Center(
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: 2.4 * kPx, vertical: 0.4 * kPx),
            decoration: BoxDecoration(color: const Color(0xFFF7F8F9), borderRadius: BorderRadius.circular(1.5 * kPx), border: Border.all(color: const Color(0xFF8E969D), width: 0.5 * kPx)),
            child: Text([p.id, if (lb.isNotEmpty) lb, ...tag].join(' · '),
                textDirection: TextDirection.rtl, style: TextStyle(fontSize: 5 * kPx, fontWeight: FontWeight.w700, color: const Color(0xFF1B1F24), height: 1.2)),
          ),
        ),
      ),
    ];
  }

  String _cabStatus() {
    if (_shut) {
      return running ? 'شغّل الخط من ضواغط الباب · مفتاح العزل بيفصل كل حاجة' : 'اللوحة مقفولة: افتحها من المقبض، أو لفّ مفتاح العزل وجرّبها من الباب';
    }
    if (doc.ducted) return 'الأسلاك جوه التراك: اقفل اللوحة وشغّل الخط من الباب';
    if (running) return 'بتجرّب واللوحة مفتوحة: خلي بالك من الأطراف اللي عليها جهد';
    return 'وصّل براحتك وجرّب، وبعدين «دخّل الأسلاك في التراك» واقفل اللوحة';
  }

  /// the closed-panel steps, as labelled buttons in the toolbar
  List<Widget> _cabTools() {
    Widget b(IconData i, String t, VoidCallback onTap, Color col) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
                backgroundColor: col.withValues(alpha: 0.2),
                foregroundColor: col,
                side: BorderSide(color: col.withValues(alpha: 0.7)),
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12)),
            onPressed: onTap,
            icon: Icon(i, size: 18),
            label: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        );
    if (_shut) return [b(Icons.lock_open_rounded, 'افتح اللوحة', _openCabinet, CC.amber)];
    return [
      if (!doc.ducted && doc.wires.isNotEmpty) b(Icons.cable_rounded, 'دخّل الأسلاك في التراك', _ductWires, CC.cyan),
      if (doc.ducted) b(Icons.layers_clear_rounded, 'شيل غطيان التراك', _unductWires, CC.muted),
      b(Icons.lock_rounded, 'اقفل اللوحة', _closeCabinet, CC.green),
    ];
  }

  /// the factory's draw on the water tank (tank lines with a closed panel)
  Widget? _drawPanel(double bottom) {
    if (!_cab || !doc.parts.any((p) => p.d.machine == 'tank2')) return null;
    return Positioned(
      left: 12,
      bottom: bottom + 84,
      width: 300,
      child: Glass(
        radius: 18,
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
        child: Row(children: [
          const Icon(Icons.water_drop_outlined, size: 18, color: CC.cyan),
          const SizedBox(width: 6),
          const Text('سحب المصنع', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          Expanded(child: Slider(value: _draw, onChanged: (x) => setState(() => _draw = x))),
          SizedBox(width: 38, child: Text('${(_draw * 100).round()}%', style: const TextStyle(fontFamily: CC.mono, fontSize: 12.5))),
        ]),
      ),
    );
  }

  // --------------------------------------------------------------- simulation
  void _power() {
    if (running) {
      AudioService.instance.sfx('mcb_trip');
      AudioService.instance.stopLoops();
      if (fx.isEmpty) _ticker.stop();
      setState(() {
        sim = null;
        flows = {};
        flash = {};
        _pressBy.clear();
        _plungerBy.clear();
        issues = const [];
        _issuesFor = null;
      });
      return;
    }
    final l = doc.toLab();
    fault?.applyTo(l);
    for (final f in _examFaults) {
      f.applyTo(l);
    }
    AudioService.instance.sfx('mcb_on');
    l.setPower(true);
    _last = Duration.zero;
    setState(() {
      sim = l;
      pending = null;
      selPart = null;
      selWire = null;
    });
    _handle(l.drain());
    flows = l.flowPaths();
    _refreshIssues(force: true);
    if (!_ticker.isActive) _ticker.start();
    if (_cab && !_shut) _toast('بتجرّب واللوحة مفتوحة: متلمسش أطراف عليها جهد.');
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero ? 0.016 : ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.1).toDouble();
    _last = now;
    _clock += dt;
    _phase = (_phase + dt * 0.8) % 1;
    fx.removeWhere((f) => _clock - f.born > f.life);
    if (flash.isNotEmpty && _clock > _flashUntil) flash = {};
    final l = sim;
    if (l != null) {
      if (_cab && l.plants['W1'] is Tank2Plant) (l.plants['W1']! as Tank2Plant).draw = 0.05 * _draw;
      l.step(dt);
      _handle(l.drain());
      _sounds(l);
      fault?.tick(dt);
      _checkTasks();
    } else if (fx.isEmpty) {
      _ticker.stop();
      _last = Duration.zero;
    }
    // physics every frame, the screen at Perf.simFps (see lib/ui/perf.dart)
    if (_ticker.isActive && _clock - _drawnAt < Perf.simFrame * 0.9) return;
    _drawnAt = _clock;
    if (l != null) {
      flows = l.flowPaths();
      _refreshIssues();
    }
    setState(() {});
  }

  double _drawnAt = -1;

  /// continuous sounds: running motors, humming coils / stalled motors, sirens
  void _sounds(Lab l) {
    final a = AudioService.instance;
    var spd = 0.0, strain = false, hum = false, siren = false;
    for (final c in l.comps) {
      if (c.type == 'motor' || c.type == 'motor1') {
        if (c.s.mode == 'star' || c.s.mode == 'delta' || c.s.mode == 'run') spd = math.max(spd, c.s.spd);
        if (c.s.mode == 'single' || c.s.mode == 'over') strain = true;
      }
      if (c.s.hum && !c.s.dead) hum = true;
      if (c.type == 'lamp' && c.p['snd'] == 'siren' && !c.s.dead && c.s.v > c.num_('V') * 0.6) siren = true;
    }
    a.loop('motor_run', spd > 0.04, volume: 0.15 + 0.6 * spd);
    a.loop('coil_hum_loud', strain || hum, volume: strain ? 0.7 : 0.4);
    a.loop('alarm_siren', siren, volume: 0.55);
  }

  /// sparks where the two sources met, the shorted wires flash red
  void _sparkAt(ShortInfo sh) {
    final terms = sh.terms;
    final idx = <int>{for (var i = 0; i < doc.wires.length; i++) if (terms.contains(doc.wires[i].a) || terms.contains(doc.wires[i].b)) i};
    flash = idx;
    _flashUntil = _clock + (widget.demo > 0 ? 1e9 : 1.8);
    // the newest wire in the shorted net is the most likely culprit
    final spots = <Offset>[];
    final newest = idx.isEmpty ? null : idx.reduce(math.max);
    if (newest != null) {
      final w = doc.wires[newest];
      for (final k in [w.a, w.b]) {
        final o = doc.termPos(k);
        if (o != null) spots.add(o);
      }
    }
    if (spots.isEmpty) {
      for (final k in terms.take(2)) {
        final o = doc.termPos(k);
        if (o != null) spots.add(o);
      }
    }
    for (final o in spots) {
      fx.add(LabFx('spark', o, _clock, fx.length * 31 + o.dx.round(), loop: widget.demo > 0));
    }
    // the culprit wire carried the short-circuit current: its insulation melts and smokes
    if (newest != null && !doc.wires[newest].burnt) {
      doc.wires[newest].burnt = true;
      if (spots.length == 2) {
        final mid = Offset.lerp(spots[0], spots[1], 0.5)!;
        fx.add(LabFx('smoke', mid, _clock, newest * 17 + 5, loop: widget.demo > 0));
      }
      _persist();
    }
    HapticFeedback.heavyImpact();
    if (!_ticker.isActive) _ticker.start();
  }

  /// a part burnt out: it stays burnt (also after power off) until replaced
  void _burn(String id) {
    final p = doc.byId(id);
    if (p == null) return;
    p.p['burnt'] = true;
    final r = p.rect;
    fx.add(LabFx('spark', Offset(r.center.dx, r.top + r.height * 0.3), _clock, id.hashCode, loop: widget.demo > 0));
    fx.add(LabFx('smoke', Offset(r.center.dx, r.top + r.height * 0.25), _clock, id.hashCode + 1, loop: widget.demo > 0));
    HapticFeedback.heavyImpact();
    _persist();
    if (!_ticker.isActive) _ticker.start();
  }

  void _replace(Placed p) {
    _snapshot();
    p.p.remove('burnt');
    AudioService.instance.sfx('assemble_snap');
    _toast('تم تركيب ${p.d.nameAr} جديد مكان المحترق.');
    _changed();
  }

  /// push a contactor / relay in by hand (its test plunger) while the finger holds it, and
  /// let it go when the finger lifts: lets the power circuit be tried before the control
  /// circuit is wired
  void _force(String id, bool v) {
    final l = sim;
    final c = l?.byId(id);
    if (l == null || c == null || c.s.forced == v) return;
    if (c.type == 'kc') {
      AudioService.instance.sfx(v ? 'contactor_pull_in' : 'contactor_drop_out');
    } else {
      AudioService.instance.sfx('relay_click');
    }
    if (v) HapticFeedback.mediumImpact();
    l.actuate(id, 'force', v);
    _handle(l.drain());
    flows = l.flowPaths();
    _refreshIssues(force: true);
    if (v && !_plungerHinted) {
      _plungerHinted = true;
      _toast('إنت ضاغط ${c.id} بإيدك: تلامساته مقفولة طول ما صباعك عليه، وأول ما ترفع يفصل. شوف التيار وصل لحد فين واشتغل المحرك ولا لأ.');
    }
    setState(() {});
  }

  void _refreshIssues({bool force = false}) {
    final l = sim;
    if (l == null) {
      issues = const [];
      _issuesFor = null;
      return;
    }
    if (fault != null || _inExam) {
      // a hidden fault is for the trainee to find: the wiring checker stays quiet
      issues = const [];
      _issuesFor = l.nets;
      return;
    }
    if (!force && identical(l.nets, _issuesFor)) return;
    _issuesFor = l.nets;
    final all = wiringIssues(l);
    // hints (why a coil asked for does not pull in right now): said once while it lasts
    final hints = all.where((i) => i.hint).toList();
    _hintShown.retainWhere((t) => hints.any((h) => h.title == t));
    for (final h in hints) {
      if (_hintShown.add(h.title)) _toast('${h.title}: ${h.why}${h.fix.isEmpty ? '' : '\nالحل: ${h.fix}'}', seconds: 8);
    }
    final cur = all.where((i) => !i.hint).toList();
    final curTitles = {for (final i in cur) i.title};
    var fresh = 0, fixedNow = 0;
    for (final i in cur) {
      final t = _tracked[i.title];
      if (t == null) {
        _tracked[i.title] = _Tracked(i, _tracked.length);
        fresh++;
      } else {
        t.issue = i;
        if (t.fixed) {
          t.fixed = false;
          fresh++;
        }
      }
    }
    // gone: fixed. A problem seen only while a button was held (it names a part) is fixed
    // when that part actually works
    for (final t in _tracked.values) {
      if (t.fixed || curTitles.contains(t.issue.title)) continue;
      final sub = t.issue.subject;
      if (sub == null || _works(l, sub)) {
        t.fixed = true;
        fixedNow++;
      }
    }
    issues = [for (final t in _tracked.values) if (!t.fixed) t.issue];
    if (_issueSel != null && !issues.any((i) => i.title == _issueSel)) _issueSel = null;
    if (fresh > 0) {
      _bellRingUntil = _clock + 5;
      HapticFeedback.lightImpact();
    }
    if (fixedNow > 0) {
      if (issues.isEmpty) {
        AudioService.instance.sfx('success_chime');
        _toast('أحسنت! اتصلّحت كل المشكلات ✓');
      } else {
        AudioService.instance.sfx('relay_click');
      }
    }
  }

  /// does part [id] do its job now (a coil pulled in, a lamp lit, a motor turning)?
  bool _works(Lab l, String id) {
    final c = l.byId(id);
    if (c == null) return true;
    return switch (c.type) {
      'kc' || 'relay' || 'timer' || 'counter' => c.s.on && !c.s.chat,
      'lamp' => c.s.v > c.num_('V') * 0.6,
      'motor' || 'motor1' => motorRunning(l, id),
      _ => false,
    };
  }

  /// terminals to ring in red: the chosen problem, or all of them
  Set<String> _alarmTerms() {
    if (!running || issues.isEmpty) return const {};
    final sel = _issueSel;
    if (sel != null) return issues.firstWhere((i) => i.title == sel, orElse: () => issues.first).terms;
    return {for (final i in issues.where((i) => i.error)) ...i.terms};
  }

  /// The bell in the top bar: it glows red while problems are open, rings when a new one
  /// is found, and turns into a green tick once every problem is fixed.
  Widget _bell() {
    final open = issues.length;
    final fixed = _tracked.values.where((t) => t.fixed).length;
    final ringing = _clock < _bellRingUntil;
    final glow = open == 0 ? 0.0 : (ringing ? 0.55 + 0.45 * math.sin(_clock * 14) : 0.35 + 0.25 * math.sin(_clock * 3));
    final col = open > 0 ? (issues.any((i) => i.error) ? CC.red : CC.amber) : (fixed > 0 ? CC.green : CC.muted);
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 6),
      child: GestureDetector(
        onTap: () => setState(() {
          _bellOpen = !_bellOpen;
          _bellRingUntil = 0;
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: col.withValues(alpha: open > 0 ? 0.16 : 0.08),
            border: Border.all(color: col.withValues(alpha: 0.7)),
            boxShadow: [if (glow > 0) BoxShadow(color: col.withValues(alpha: glow * 0.8), blurRadius: 16 * glow + 4)],
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Transform.rotate(
              angle: ringing ? 0.35 * math.sin(_clock * 24) : 0,
              child: Icon(open > 0 ? Icons.notifications_active_rounded : (fixed > 0 ? Icons.task_alt_rounded : Icons.notifications_none_rounded), size: 20, color: col),
            ),
            if (open > 0 || fixed > 0) ...[
              const SizedBox(width: 4),
              Text(open > 0 ? '$open' : '✓', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: col)),
            ],
          ]),
        ),
      ),
    );
  }

  /// The notifications under the bell: open problems with their reason, fix and place,
  /// and the fixed ones ticked green.
  Widget _bellPanel() {
    if (!_bellOpen) return const SizedBox.shrink();
    final open = [for (final t in _tracked.values) if (!t.fixed) t]..sort((a, b) => (a.issue.error == b.issue.error) ? a.order - b.order : (a.issue.error ? -1 : 1));
    final done = [for (final t in _tracked.values) if (t.fixed) t];
    Widget card(WiringIssue it) {
      final col = it.error ? CC.red : CC.amber;
      final ex = _expanded.contains(it.title);
      final sel = _issueSel == it.title;
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF111C3A),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: col.withValues(alpha: sel ? 1 : 0.6), width: sel ? 2 : 1),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => ex ? _expanded.remove(it.title) : _expanded.add(it.title)),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 8, 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(it.error ? Icons.error_outline_rounded : Icons.info_outline_rounded, color: col, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(it.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                    const SizedBox(height: 3),
                    Text(it.why, maxLines: ex ? 14 : 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, height: 1.5, color: CC.text)),
                    if (it.fix.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('الحل: ${it.fix}', maxLines: ex ? 14 : 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, height: 1.5, color: CC.green, fontWeight: FontWeight.w600)),
                    ],
                    Row(children: [
                      TextButton.icon(
                        onPressed: () => setState(() {
                          _issueSel = sel ? null : it.title;
                          if (!sel) _bellOpen = false;
                        }),
                        icon: Icon(Icons.my_location_rounded, size: 16, color: sel ? col : CC.muted),
                        label: Text(sel ? 'إلغاء التعليم' : 'وريني مكانها', style: TextStyle(fontSize: 12, color: sel ? col : CC.muted)),
                        style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                      ),
                      if (!ex && it.why.length + it.fix.length > 80) Text('المس للتفاصيل', style: TextStyle(fontSize: 11, color: CC.muted.withValues(alpha: 0.8))),
                    ]),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.6),
      decoration: BoxDecoration(
        color: const Color(0xF50B1430),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        boxShadow: const [BoxShadow(color: Color(0x99000000), blurRadius: 24)],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 4, 4),
          child: Row(children: [
            const Icon(Icons.notifications_rounded, size: 20, color: CC.text),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                  open.isEmpty
                      ? (done.isEmpty ? 'مفيش مشكلات في التوصيل' : 'كل المشكلات اتصلّحت ✓')
                      : '${open.length} ${open.length == 1 ? 'مشكلة مفتوحة' : 'مشكلات مفتوحة'}${done.isEmpty ? '' : ' · ${done.length} اتصلّحت'}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
            ),
            IconButton(onPressed: () => setState(() => _bellOpen = false), icon: const Icon(Icons.close_rounded, size: 20, color: CC.muted), visualDensity: VisualDensity.compact),
          ]),
        ),
        Flexible(
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 4), shrinkWrap: true, children: [
            if (open.isEmpty && done.isEmpty)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('لما يكون فيه غلط في التوصيل هيظهر هنا بسببه وحلّه، والجرس هينوّر.', style: TextStyle(color: CC.muted, fontSize: 12.5)),
              ),
            for (final t in open) card(t.issue),
            for (final t in done)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(color: CC.green.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: CC.green.withValues(alpha: 0.4))),
                child: Row(children: [
                  const Icon(Icons.check_circle_rounded, color: CC.green, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(t.issue.title,
                        style: const TextStyle(fontSize: 13, color: CC.muted, decoration: TextDecoration.lineThrough, decorationColor: CC.muted)),
                  ),
                  const Text('اتصلّحت', style: TextStyle(fontSize: 12, color: CC.green, fontWeight: FontWeight.w700)),
                ]),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: Wrap(spacing: 4, children: [
            if (done.isNotEmpty)
              TextButton.icon(
                onPressed: () => setState(() => _tracked.removeWhere((_, t) => t.fixed)),
                icon: const Icon(Icons.cleaning_services_rounded, size: 16),
                label: const Text('شيل اللي اتصلّح', style: TextStyle(fontSize: 12)),
              ),
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: doc.toJsonString()));
                _toast('اتنسخ التصميم كنص: الصقه في رسالة عشان نراجع التوصيل بالظبط.');
              },
              icon: const Icon(Icons.copy_all_rounded, size: 16),
              label: const Text('نسخ التصميم للمراجعة', style: TextStyle(fontSize: 12)),
            ),
          ]),
        ),
      ]),
    );
  }

  void _handle(List<SimEvent> evs) {
    final a = AudioService.instance;
    for (final e in evs) {
      switch (e.t) {
        case 'kon':
          a.sfx(e.data['type'] == 'kc' ? 'contactor_pull_in' : 'relay_click');
        case 'koff':
          a.sfx(e.data['type'] == 'kc' ? 'contactor_drop_out' : 'relay_click');
        case 'tsw':
          a.sfx('timer_tick');
        case 'short':
          a.sfx('short_circuit_bang');
          final sh = sim?.short;
          if (sh != null) _sparkAt(sh);
          _toast('قصر كهربائي! فصل ${e.id ?? 'المصدر الرئيسي'}. الأسلاك الحمراء الوامضة هي مسار القصر، والسلك اللي اتحرق عزله اسودّ: شيله وركّب سلك جديد.');
        case 'trip':
          if (e.data['why'] != 'short') a.sfx('mcb_trip');
        case 'mainTrip':
          _toast('قصر لم يفصله أي قاطع، فانقطعت التغذية الرئيسية.');
        case 'oltrip':
          a.sfx('overload_trip');
          _toast('فصل ${e.id} بسبب زيادة الحمل. ابحث عن السبب، ثم أعد الضبط.');
        case 'olhot':
          _toast('الأوفرلود ما زال ساخنًا. انتظر قليلًا.');
        case 'burn':
        case 'mburn':
        case 'pop':
          a.sfx('short_circuit_bang');
          if (e.id != null) _burn(e.id!);
          _toast(e.t == 'mburn'
              ? 'احترق المحرك ${e.id}: عمل على فاز ناقص بدون حماية أوفرلود.'
              : 'احترق ${e.id} لأنه وُصّل على جهد أعلى من جهده. استبدله من الخصائص.');
        case 'motor':
          final m = e.data['mode'], p = e.data['prev'];
          if ((m == 'star' || m == 'delta' || m == 'run') && p == 'off') a.sfx('motor_start');
          if (m == 'off' && (p == 'star' || p == 'delta' || p == 'run')) a.sfx('motor_stop');
          if (m == 'single') {
            a.sfx('motor_strain');
            _toast(sim?.byId(e.id ?? '')?.type == 'motor1'
                ? 'المحرك ${e.id} يطنّ ولا يدور: ملف التقويم (المكثف) Z1-Z2 غير موصّل.'
                : 'فقد فاز: المحرك ${e.id} يطنّ ولا يدور.');
          }
        case 'chatter':
          a.sfx('relay_click');
          // a coil that keeps dropping out arcs on its contacts, like the real thing
          final cp = e.id == null ? null : doc.byId(e.id!);
          if (cp != null) {
            final r = cp.rect;
            fx.add(LabFx('spark', Offset(r.left + r.width * 0.35, r.top + r.height * 0.15), _clock, e.id.hashCode + 7));
            fx.add(LabFx('spark', Offset(r.left + r.width * 0.65, r.top + r.height * 0.85), _clock, e.id.hashCode + 11));
            HapticFeedback.heavyImpact();
            if (!_ticker.isActive) _ticker.start();
          }
          // the reason stays in the problems panel until the wiring is fixed
          _refreshIssues(force: true);
      }
    }
  }

  /// the panel buttons of the running circuit: (id, type, label)
  List<(String, String, String)> _panelButtons(Lab l) => [
        for (final c in l.comps)
          if (c.type == 'pb_no' || c.type == 'pb_nc') (c.id, c.type, (c.p['lb'] as String?) ?? ''),
      ];

  /// the local buttons of machine [p] and the panel button each one presses (null: none)
  List<String?> _localTargets(Placed p) {
    final l = sim;
    final roles = localRoles(p.d.machine);
    if (l == null || roles.isEmpty) return const [];
    final bs = _panelButtons(l);
    return [for (final r in roles) localButtonTarget(r, bs)];
  }

  /// the local button of machine [p] under [mm], if any
  int? _localAt(Placed p, Offset mm) {
    final panel = kLocalPanel[p.d.machine];
    if (panel != null && !kLocalButtons.containsKey(p.d.machine)) {
      final (spots, r) = MachinePainter.localSpots(p.rect.size * kPx, panel.length);
      final at = (mm - p.rect.topLeft) * kPx;
      for (var i = 0; i < spots.length; i++) {
        if ((spots[i] - at).distance < r * 1.6) return i;
      }
      return null;
    }
    final sp = MachineSprites.of(p.d.machine ?? '');
    final lb = kLocalButtons[p.d.machine] ?? const [];
    if (sp == null || lb.isEmpty) return null;
    final size = p.rect.size * kPx;
    final scene = MachinePainter.spriteScene(size);
    final at = (mm - p.rect.topLeft) * kPx;
    int? best;
    var bd = 22.0; // px: a finger-sized target around a small button
    for (var i = 0; i < lb.length; i++) {
      final o = scene.topLeft + spriteToCanvas(sp, scene.size, sp.px(lb[i].x, lb[i].y, lb[i].z));
      final d = (o - at).distance;
      if (d < bd) {
        bd = d;
        best = i;
      }
    }
    return best;
  }

  void _runPress(Placed? p, int pointer, bool down, [Offset? mm]) {
    final l = sim;
    if (l == null) return;
    if (down && p != null) {
      final c = l.byId(p.id);
      switch (p.d.engine) {
        case 'sup':
          if (p.p['sw'] == true) {
            AudioService.instance.sfx('estop_latch');
            l.actuate(p.id, 'mcb');
            _toast(l[p.id].s.on ? 'مفتاح العزل ${p.id} على وضع التشغيل I.' : 'مفتاح العزل ${p.id} على وضع الفصل 0.');
          }
        case 'pb_no':
        case 'pb_nc':
        case 'ls':
          _pressBy[pointer] = p.id;
          AudioService.instance.sfx('pushbutton_click');
          l.actuate(p.id, p.d.engine == 'ls' ? 'ls' : 'press', true);
        case 'estop':
          AudioService.instance.sfx('estop_latch');
          l.actuate(p.id, 'estop');
        case 'sel':
          AudioService.instance.sfx('selector_detent');
          l.actuate(p.id, 'sel');
        case 'mcb1':
        case 'mcb2':
        case 'mcb3':
        case 'mcb4':
        case 'rccb':
        case 'fuse':
        case 'mpcb':
          AudioService.instance.sfx(c != null && c.s.on ? 'mcb_trip' : 'mcb_on');
          l.actuate(p.id, 'mcb');
        case 'ol':
          _olSheet(p.id);
        case 'motor':
        case 'motor1':
          l.actuate(p.id, 'load');
          _toast(l[p.id].s.load ? 'تم تحميل المحرك بحمل زائد.' : 'رُفع الحمل الزائد عن المحرك.');
        case 'mach':
          final i = mm == null ? null : _localAt(p, mm);
          if (i != null) {
            // the machine's own control station presses the panel button it doubles
            final id = _localTargets(p)[i];
            AudioService.instance.sfx('pushbutton_click');
            if (id == null) {
              _toast('الزرار ده على الماكينة نفسها، ومحتاج زرار في اللوحة يقابله (تشغيل أو إيقاف).');
            } else {
              _pressBy[pointer] = id;
              l.actuate(id, 'press', true);
            }
            break;
          }
          final pl = l.plants[p.id];
          if (pl != null) pl.tap(0.25, 0.5); // put a part / box on the machine
          if (p.p['kind'] == 'tank') {
            l.actuate(p.id, 'valve');
            _toast(l[p.id].s.valve ? 'فُتح محبس التصريف: الخزان يفرغ.' : 'أُغلق محبس التصريف.');
          }
      }
      // the problems panel shows at once what this press brought out
      _refreshIssues(force: true);
    } else if (!down) {
      final id = _pressBy.remove(pointer);
      if (id != null) {
        final c = l.byId(id);
        l.actuate(id, c?.type == 'ls' ? 'ls' : 'press', false);
      }
    }
    _handle(l.drain());
    setState(() {});
  }

  // --------------------------------------------------------------- sheets
  void _olSheet(String id) {
    showModalBottomSheet<void>(
      context: context,
      // see-through: the motor and its heat bar stay in sight while the setting changes
      barrierColor: Colors.transparent,
      builder: (ctx) => StreamBuilder<int>(
        stream: Stream.periodic(const Duration(milliseconds: 200), (i) => i),
        builder: (ctx, _) => StatefulBuilder(builder: (ctx, set) {
        final c = sim?.byId(id);
        final p = doc.byId(id);
        if (p == null) return const SizedBox();
        final setA = (c?.num_('set') ?? (p.p['set'] as num?)?.toDouble() ?? 8.5);
        final heat = ((c?.s.heat ?? 0) / 150).clamp(0.0, 1.0).toDouble();
        final tripped = c?.s.trip ?? false;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${p.d.nameAr} $id', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(c == null ? 'شغّل التغذية لترى التيار والحرارة.' : 'تيار المحرك الآن: ${c.s.current.toStringAsFixed(1)} أمبير · الضبط ${setA.toStringAsFixed(1)} أمبير',
                style: const TextStyle(color: CC.muted)),
            if (c != null) ...[
              const SizedBox(height: 10),
              Row(children: [
                Text(tripped ? 'فصل!' : 'الحرارة ${(heat * 100).round()}٪',
                    style: TextStyle(fontWeight: FontWeight.w800, color: tripped ? CC.red : heatColor(heat))),
                const SizedBox(width: 10),
                Expanded(child: HeatBar(tripped ? 1 : heat, height: 10)),
              ]),
              const SizedBox(height: 4),
              Text(
                  tripped
                      ? 'الأوفرلود فصل: نقطة 95-96 فتحت والكونتاكتور سقط. استنى لحد ما يبرد واضغط RESET.'
                      : (c.s.current > setA * 1.05 ? 'التيار أعلى من الضبط: البايمتال بيسخن، ولو استمر هيفصل.' : 'التيار في حدود الضبط: مفيش سخونة زيادة.'),
                  style: TextStyle(fontSize: 12.5, color: tripped ? CC.red : CC.text2, height: 1.5)),
            ],
            const SizedBox(height: 14),
            Text('ضبط التيار: ${setA.toStringAsFixed(1)} أمبير', style: const TextStyle(fontWeight: FontWeight.w700)),
            Slider(
              min: 4,
              max: 14,
              divisions: 40,
              value: setA.clamp(4.0, 14.0).toDouble(),
              onChanged: (v) {
                p.p['set'] = v;
                c?.p['set'] = v;
                set(() {});
                setState(() {});
                _persist();
              },
            ),
            const Text('اضبطه على تيار لوحة المحرك (8.5 أمبير). الأقل يفصل بلا سبب، والأعلى يلغي الحماية.',
                style: TextStyle(fontSize: 12.5, color: CC.muted, height: 1.6)),
            const SizedBox(height: 14),
            if (p.d.engine == 'ol')
              Row(children: [
                Expanded(
                    child: OutlinedButton(
                        onPressed: c == null
                            ? null
                            : () {
                                sim!.actuate(id, 'oltest');
                                _handle(sim!.drain());
                                set(() {});
                              },
                        child: const Text('TEST اختبار'))),
                const SizedBox(width: 10),
                Expanded(
                    child: FilledButton(
                        onPressed: c == null
                            ? null
                            : () {
                                sim!.actuate(id, 'olreset');
                                _handle(sim!.drain());
                                set(() {});
                              },
                        child: const Text('RESET إعادة ضبط'))),
              ]),
          ]),
        );
      }),
      ),
    );
  }

  void _propsSheet(Placed p) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        void upd(String k, Object v) {
          _snapshot();
          p.p[k] = v;
          set(() {});
          _changed();
        }

        Widget chips(String k, List<(Object, String)> opts) => Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (v, t) in opts)
                ChoiceChip(label: Text(t), selected: (p.p[k] ?? p.d.params[k]) == v, onSelected: (_) => upd(k, v)),
            ]);
        final e = p.d.engine;
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, 24 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${p.d.nameAr} · ${doc.label(p)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            _nameField(p, ctx, set),
            if (p.def == 'aux') ...[
              const SizedBox(height: 10),
              const Text('مركّب على الكونتاكتور', style: TextStyle(color: CC.text2)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final k in doc.parts.where((q) => q.d.engine == 'kc'))
                  ChoiceChip(
                    label: Text(k.id, textDirection: TextDirection.ltr),
                    selected: p.attach == k.id,
                    onSelected: (_) {
                      if (p.attach == k.id) return;
                      _linkAux(p, k);
                      set(() {});
                    },
                  ),
                if (doc.parts.every((q) => q.d.engine != 'kc')) const Text('أضف كونتاكتور الأول.', style: TextStyle(color: CC.muted)),
              ]),
            ],
            if (!p.structural && p.d.attachTo == null) ...[
              const SizedBox(height: 12),
              Row(children: [
                const Text('حجم المكوّن', style: TextStyle(color: CC.text2)),
                const Spacer(),
                Text('${(p.scale * 100).round()}%', textDirection: TextDirection.ltr, style: const TextStyle(color: CC.text2, fontFamily: CC.mono)),
              ]),
              Row(children: [
                IconButton(onPressed: () => _resize(p, p.scale - 0.1, set), icon: const Icon(Icons.remove_circle_outline_rounded)),
                Expanded(
                  child: Slider(min: 0.5, max: 2.0, divisions: 15, value: p.scale, onChanged: (v) => _resize(p, v, set, snapshot: false), onChangeStart: (_) => _snapshot()),
                ),
                IconButton(onPressed: () => _resize(p, p.scale + 0.1, set), icon: const Icon(Icons.add_circle_outline_rounded)),
              ]),
            ],
            const SizedBox(height: 4),
            if (p.p['burnt'] == true) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: panelBox(color: const Color(0xFF2A0E14), border: CC.red, radius: 14),
                child: const Text('هذا المكوّن محترق ولن يعمل. ابحث عن سبب الحريق في التوصيل أو في جهد الملف قبل الاستبدال.',
                    style: TextStyle(height: 1.6)),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  _replace(p);
                },
                icon: const Icon(Icons.build_rounded),
                label: const Text('استبدال بمكوّن جديد'),
              ),
              const SizedBox(height: 14),
            ],
            if (e == 'kc' || e == 'relay') ...[
              const Text('جهد الملف', style: TextStyle(color: CC.text2)),
              const SizedBox(height: 6),
              chips('coilV', [(24.0, '24 فولت'), (110.0, '110 فولت'), (220.0, '220 فولت'), (380.0, '380 فولت')]),
            ],
            if (e == 'lamp') ...[
              const Text('جهد اللمبة', style: TextStyle(color: CC.text2)),
              const SizedBox(height: 6),
              chips('V', [(24.0, '24 فولت'), (220.0, '220 فولت')]),
            ],
            if (e == 'timer') ...[
              const Text('نوع التأخير', style: TextStyle(color: CC.text2)),
              const SizedBox(height: 6),
              chips('mode', [('on', 'تأخير التوصيل ON-DELAY'), ('off', 'تأخير الفصل OFF-DELAY')]),
            ],
            if (e == 'counter') ...[
              Text('العدد المضبوط: ${((p.p['N'] ?? p.d.params['N']) as num).round()} نبضة', style: const TextStyle(color: CC.text2)),
              Slider(min: 1, max: 20, divisions: 19, value: ((p.p['N'] ?? p.d.params['N']) as num).toDouble(), onChanged: (v) => upd('N', v.round())),
            ],
            if (e == 'timer' || e == 'tsd' || e == 'ptimer') ...[
              const SizedBox(height: 12),
              Text('الزمن: ${((p.p['T'] ?? p.d.params['T']) as num).toStringAsFixed(0)} ثانية', style: const TextStyle(color: CC.text2)),
              Slider(min: 1, max: 30, divisions: 29, value: ((p.p['T'] ?? p.d.params['T']) as num).toDouble(), onChanged: (v) => upd('T', v)),
            ],
            if (e == 'ol' || e == 'mpcb') ...[
              Text('ضبط التيار: ${((p.p['set'] ?? 8.5) as num).toStringAsFixed(1)} أمبير', style: const TextStyle(color: CC.text2)),
              Slider(min: 4, max: 14, divisions: 40, value: ((p.p['set'] ?? 8.5) as num).toDouble(), onChanged: (v) => upd('set', v)),
            ],
            if (e == 'mach' && p.p['kind'] != 'press') ...[
              const Text('المحرك الذي يقود الآلة', style: TextStyle(color: CC.text2)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in doc.parts.where((q) => q.d.engine == 'motor' || q.d.engine == 'motor1'))
                  ChoiceChip(label: Text(m.id, textDirection: TextDirection.ltr), selected: p.p['motor'] == m.id, onSelected: (_) => upd('motor', m.id)),
              ]),
              if (!doc.parts.any((q) => q.d.engine == 'motor' || q.d.engine == 'motor1'))
                const Text('أضف محركًا من المكتبة أولًا.', style: TextStyle(color: CC.muted)),
            ],
            if (e == 'mach') ...[
              const SizedBox(height: 10),
              Text(
                  switch (p.p['kind']) {
                    'sort' =>
                      'المحرك بيدوّر السير وعليه كراتين معدن وبلاستيك. B1 فوتوسل آخر السير، B2 حساس حثي بيشوف المعدن قدام البستم، B3 البستم راجع، B4 البستم طالع. ملف صمام البستم Y1 على A1-A2 (230 فولت). اضغط على الماكينة وهي شغالة عشان تحط كرتونة.',
                    'press' =>
                      'ملف الصمام Y1 على A1-A2 (230 فولت) بينزّل الذراع، ولما يتفصل الياي بيرجّعها. B1 الذراع فوق، B2 الذراع تحت، B3 فوتوسل القطعة موجودة. اضغط على المكبس وهو شغال عشان تحط قطعة.',
                    'fill' =>
                      'المحرك بيدوّر السير وعليه زجاجات فاضية. B1 فوتوسل الزجاجة تحت البزبوز، B2 حساس إن الزجاجة اتملت، وصمام التعبئة Y1 على A1-A2 (230 فولت).',
                    'tank' => 'الطلمبة تملأ الخزان والمحبس يفرّغه. العوامة S1 تعمل عند 20% والعوامة S2 عند 85%. اضغط على الخزان أثناء التشغيل لفتح المحبس أو غلقه.',
                    'lift' => 'المصعد يتحرك بين ثلاثة أدوار، وفي كل دور مفتاح يعمل عند وصول الكابينة. اتجاه دوران المحرك يحدد الصعود أو النزول.',
                    'hoist' => 'الونش يرفع وينزل الحمل. S1 مفتاح الحد الأسفل وS2 مفتاح الحد الأعلى.',
                    'belt' => 'المحرك بيدوّر السير، والكراتين بتيجي من ترابيزة التغذية وبتقف على ترابيزة الرولات في الآخر. B1 فوتوسل بيشوف كرتونة مستنية في آخر السير. اضغط على السير وهو شغال عشان تحط كرتونة.',
                    'fan' => 'مروحة شفط في حيطة المصنع، والمحرك بيدوّر الريش. مفيهاش حساسات: التحكم كله من الضواغط.',
                    'gate' => 'البوابة بتتزق على قضيب أرضي. اتجاه المحرك الأمامي بيفتحها. S1 مفتاح نهاية الشوط وهي مقفولة، وS2 وهي مفتوحة. والكشاف البرتقالي بينور وهي بتتحرك.',
                    _ => 'العربة تتحرك يمينًا ويسارًا حسب اتجاه دوران المحرك. S1 عند النهاية اليسرى وS2 عند النهاية اليمنى.',
                  },
                  style: const TextStyle(color: CC.muted, height: 1.6)),
              if (kPlants3d.contains(p.p['kind'])) ...[
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    setState(() => _view3d = p.id);
                  },
                  icon: const Icon(Icons.view_in_ar_rounded),
                  label: const Text('شوف الماكينة مجسمة 3D وهي شغالة'),
                ),
              ],
            ],
            if (e == 'motor1') ...[
              Text('التيار الاسمي: ${((p.p['In'] ?? 4.0) as num).toStringAsFixed(1)} أمبير', style: const TextStyle(color: CC.text2)),
              Slider(min: 1, max: 12, divisions: 22, value: ((p.p['In'] ?? 4.0) as num).toDouble(), onChanged: (v) => upd('In', v)),
            ],
            if (e == 'motor') ...[
              const Text('توصيلة صندوق الأطراف', style: TextStyle(color: CC.text2)),
              const SizedBox(height: 6),
              chips('links', [('delta', 'دلتا (قناطر رأسية)'), ('star', 'ستار (قنطرة أفقية)'), ('none', 'بدون قناطر (ستار دلتا)')]),
              const SizedBox(height: 12),
              Text('تيار اللوحة الاسمية: ${((p.p['In'] ?? 8.5) as num).toStringAsFixed(1)} أمبير', style: const TextStyle(color: CC.text2)),
              Slider(min: 2, max: 20, divisions: 36, value: ((p.p['In'] ?? 8.5) as num).toDouble(), onChanged: (v) => upd('In', v)),
            ],
            if (p.structural) ...[
              Text('الطول: ${p.len.round()} ملم', style: const TextStyle(color: CC.text2)),
              Slider(
                  min: 60,
                  max: doc.plateW,
                  value: p.len.clamp(60.0, doc.plateW).toDouble(),
                  onChanged: (v) {
                    p.p['len'] = v.roundToDouble();
                    set(() {});
                    _changed();
                  }),
            ],
            const SizedBox(height: 8),
            Text('الأطراف: ${p.d.termPos().keys.map(p.d.printed).join('  ·  ')}', style: const TextStyle(fontSize: 12.5, color: CC.muted)),
          ]),
        );
      }),
    );
  }

  void _colorSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(selWire != null ? 'لون السلك المختار' : 'لون الأسلاك الجديدة', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 10, children: [
            if (selWire == null)
              _ColorDot(label: 'تلقائي حسب الطرف', color: null, selected: color == 'auto', onTap: () {
                setState(() => color = 'auto');
                Navigator.pop(ctx);
              }),
            for (final c in kWireColors)
              _ColorDot(
                  label: c.nameAr,
                  color: c,
                  selected: selWire != null ? doc.wires[selWire!].color == c.key : color == c.key,
                  onTap: () {
                    if (selWire != null) {
                      _snapshot();
                      doc.wires[selWire!].color = c.key;
                      _changed();
                    } else {
                      setState(() => color = c.key);
                    }
                    Navigator.pop(ctx);
                  }),
          ]),
        ]),
      ),
    );
  }

  /// make the mounting plate longer or wider for more parts
  void _plateSheet() {
    if (!_editable()) return;
    _snapshot();
    var touched = false;
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final m = doc.minPlate();
        void size(double w, double h) {
          touched = true;
          doc.resizePlate(w, h);
          _changed();
          set(() {});
        }

        Widget row(String label, double v, double min, double max, void Function(double) on) => Row(children: [
              SizedBox(width: 64, child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600))),
              IconButton(onPressed: () => on(v - 100), icon: const Icon(Icons.remove_circle_outline_rounded)),
              Expanded(
                child: Slider(min: min, max: max, value: v.clamp(min, max).toDouble(), divisions: ((max - min) / 10).round(), onChanged: on),
              ),
              IconButton(onPressed: () => on(v + 100), icon: const Icon(Icons.add_circle_outline_rounded)),
              SizedBox(width: 64, child: Text('${v.round()} مم', textAlign: TextAlign.center, style: const TextStyle(color: CC.text2))),
            ]);

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('مقاس لوحة التركيب', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              const Text('كبّر اللوحة عشان تركّب مكونات أكتر. مش هتقدر تصغّرها أقل من المكونات اللي عليها.',
                  style: TextStyle(fontSize: 12.5, color: CC.muted, height: 1.5)),
              const SizedBox(height: 8),
              row('الطول', doc.plateH, math.min(m.height, 300), kMaxPlate, (v) => size(doc.plateW, v)),
              row('العرض', doc.plateW, math.min(m.width, 300), kMaxPlate, (v) => size(v, doc.plateH)),
            ]),
          ),
        );
      }),
    ).then((_) {
      if (!touched && _undo.isNotEmpty) _undo.removeLast();
      if (touched) _fit();
    });
  }

  void _moreSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.save_outlined, color: CC.accentSoft),
              title: const Text('حفظ وفتح المشاريع'),
              subtitle: const Text('احفظ ورقة العمل باسم وارجع لها في أي وقت', style: TextStyle(color: CC.muted)),
              onTap: () {
                Navigator.pop(ctx);
                showProjectsSheet(context, kind: 'panel', suggestedName: 'لوحة ${DateTime.now().day}/${DateTime.now().month}', current: doc.toJsonString, onOpen: (j, n) {
                  if (running) _power();
                  _snapshot();
                  doc = LabDoc.fromJsonString(j);
                  _tracked.clear();
                  fault = null;
                  _changed();
                  _fit();
                });
              }),
          ListTile(
              leading: const CcIcon(CcIcons.lab, color: CC.accentSoft),
              title: const Text('مثال محلول: تشغيل مباشر DOL'),
              subtitle: const Text('لوحة كاملة موصّلة للمقارنة والتجربة', style: TextStyle(color: CC.muted)),
              onTap: () {
                Navigator.pop(ctx);
                if (!_editable()) return;
                _snapshot();
                doc = dolTemplate();
                _tracked.clear();
                fault = null;
                _changed();
                _fit();
              }),
          ListTile(
              leading: const CcIcon(CcIcons.reset, color: CC.accentSoft),
              title: const Text('ورقة عمل جديدة فارغة'),
              subtitle: const Text('لوحة تركيب بقضيبي أوميجا، وكل التوصيل عليك', style: TextStyle(color: CC.muted)),
              onTap: () {
                Navigator.pop(ctx);
                if (!_editable()) return;
                _snapshot();
                doc = emptyPanel();
                _tracked.clear();
                fault = null;
                _changed();
                _fit();
              }),
          ListTile(
              leading: const Icon(Icons.auto_fix_high_rounded, color: CC.accentSoft),
              title: const Text('تنسيق الأسلاك'),
              subtitle: const Text('يرتب كل الأسلاك بزوايا قايمة حوالين المكونات وجنب بعض زي اللوحة الحقيقية', style: TextStyle(color: CC.muted)),
              onTap: () {
                Navigator.pop(ctx);
                _tidyWires();
              }),
          ListTile(
              leading: const Icon(Icons.layers_clear_rounded, color: CC.red),
              title: const Text('مسح كل الأسلاك'),
              subtitle: const Text('المكونات تفضل مكانها وتبدأ التوصيل من الأول', style: TextStyle(color: CC.muted)),
              onTap: () {
                Navigator.pop(ctx);
                _clearWires();
              }),
          ListTile(
              leading: const Icon(Icons.assignment_turned_in_rounded, color: CC.gold),
              title: const Text('امتحان الأعطال'),
              subtitle: const Text('لوحة موصّلة فيها أعطال مخفية ووقت ودرجة من 100، أو امتحان بكود من المدرّب', style: TextStyle(color: CC.muted)),
              onTap: () {
                Navigator.pop(ctx);
                _openExamMenu();
              }),
          ListTile(
              leading: const CcIcon(CcIcons.warning, color: CC.gold),
              title: const Text('مولّد الأعطال'),
              subtitle: const Text('عطل مخفي في لوحتك: ابحث عنه بالقياس وأصلحه', style: TextStyle(color: CC.muted)),
              onTap: () {
                Navigator.pop(ctx);
                _startFault();
              }),
          ListTile(
              leading: const CcIcon(CcIcons.list, color: CC.accentSoft),
              title: const Text('سجل الأعطال'),
              onTap: () {
                Navigator.pop(ctx);
                showFaultHistory(context);
              }),
        ]),
      ),
    );
  }

  // --------------------------------------------------------------- exam
  void _startExam() {
    final spec = widget.exam!;
    if (spec.circuitDef == null) {
      _toast('هذا الامتحان يحتاج نسخة أحدث من التطبيق.');
      return;
    }
    _demoWired = true; // the trainee's saved lab is left alone
    tidyWires(doc);
    final faults = pickFaults(doc, spec.faults, spec.seed);
    if (faults.isEmpty) {
      _toast('تعذّر تجهيز أعطال لهذه الدائرة. اختر دائرة أخرى.');
      return;
    }
    setState(() => examRun = ExamRun(spec, widget.examName, faults));
    _examTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final r = examRun;
      if (!mounted || r == null || r.finished) return;
      setState(() => r.seconds++);
      if (r.left == 0) _finishExam(timeUp: true);
    });
    AudioService.instance.sfx('warning_alert');
    _toast(
        'بدأ الامتحان: ${faults.length == 1 ? 'عطل واحد مخفي' : '${faults.length} أعطال مخفية'}، والزمن ${spec.minutes} دقيقة. شغّل اللوحة واضغط الضواغط وقِس، ثم حدّد كل عطل من الزر الأصفر بالأعلى.',
        seconds: 8);
  }

  void _examPanel() {
    final r = examRun;
    if (r == null || r.finished) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => ExamSheet(run: r, doc: doc, onChange: () => setState(() {}), onFinish: () => _finishExam(timeUp: false)),
    );
  }

  void _finishExam({required bool timeUp}) {
    final r = examRun;
    if (r == null || r.finished) return;
    _examTimer?.cancel();
    if (running) _power();
    setState(() => r.finished = true);
    r.record(doc);
    AudioService.instance.sfx(r.score >= 50 ? 'success_fanfare' : 'warning_alert');
    if (timeUp) Navigator.of(context).popUntil((route) => route is! PopupRoute);
    showExamResult(context, r, doc, timeUp: timeUp);
  }

  void _openExamMenu() {
    showExamMenu(context, onStart: (spec, name) {
      if (running) _power();
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LabPage(exam: spec, examName: name)));
    });
  }

  // --------------------------------------------------------------- faults
  void _startFault() {
    if (running) _power();
    final f = FaultSession.create(doc);
    if (f == null) {
      _toast('اللوحة صغيرة جدًا على مولّد الأعطال. ابدأ بالمثال الجاهز أو وصّل دائرة كاملة.');
      return;
    }
    setState(() => fault = f);
    AudioService.instance.sfx('warning_alert');
    _toast('تم إدخال عطل مخفي. شغّل اللوحة ولاحظ العَرَض، ثم حدّد مكان العطل.');
  }

  void _faultPanel() {
    final f = fault;
    if (f == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => FaultSheet(
        session: f,
        doc: doc,
        onSolved: () {
          setState(() => fault = null);
          if (running) _power();
        },
      ),
    );
  }

  // --------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    if (!ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      body: Stack(children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: const BoxDecoration(color: Color(0xFF070C1A)),
            child: RepaintBoundary(child: CustomPaint(painter: _DotGrid(tc.value))),
          ),
        ),
        Positioned.fill(
          child: InteractiveViewer(
            transformationController: tc,
            constrained: false,
            minScale: 0.08,
            maxScale: 6,
            panEnabled: dragId == null && _wireFrom == null && _bendWire == null,
            scaleEnabled: dragId == null && _wireFrom == null && _bendWire == null,
            boundaryMargin: const EdgeInsets.all(2400),
            onInteractionUpdate: (_) => setState(() {}),
            child: SizedBox(
              width: doc.totalW * kPx,
              height: doc.plateH * kPx,
              child: Stack(clipBehavior: Clip.none, children: [
                Positioned.fill(child: RepaintBoundary(child: CustomPaint(isComplex: true, painter: PlatePainter(doc, selPart)))),
                for (final p in _drawOrder())
                  if (!p.structural) _partWidget(p),
                if (doc.mech.isNotEmpty) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: InterlockPainter(doc)))),
                // the wires themselves: a layer of its own, repainted only when they change
                if (!_hideWiring) Positioned.fill(
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        isComplex: true,
                        painter: WirePainter(doc: doc, selectedWire: selWire, nets: _hideLive ? null : sim?.nets, still: true),
                      ),
                    ),
                  ),
                ),
                if (!_hideWiring) Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: WirePainter(
                        doc: doc,
                        selectedWire: selWire,
                        nets: _hideLive ? null : sim?.nets,
                        phase: _phase,
                        pending: pending,
                        flows: _hideLive ? const {} : flows,
                        flash: flash,
                        drag: (_wireFrom != null && _wireTo != null && doc.termPos(_wireFrom!) != null)
                            ? (doc.termPos(_wireFrom!)!, (_wireSnap == null ? null : doc.termPos(_wireSnap!)) ?? _wireTo!, doc.termUp(_wireFrom!))
                            : null,
                        dragColor: color == 'auto' && _wireFrom != null ? _autoColor(_wireFrom!, _wireSnap ?? _wireFrom!) : (color == 'auto' ? 'rd' : color),
                      ),
                    ),
                  ),
                ),
                if (_cab && _coverAnim.value > 0)
                  Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: DuctCoverPainter(doc.ductRects, Curves.easeInOut.transform(_coverAnim.value))))),
                if (!_hideWiring) Positioned.fill(
                    child: IgnorePointer(
                        child: CustomPaint(
                            painter: TermPainter(doc, pending ?? _wireFrom, !running && !meter, _hiddenTerms(),
                                probeRed: probeRed, probeBlack: probeBlack, target: _wireSnap, nets: _hideLive ? null : sim?.nets, alarm: _alarmTerms(), phase: _phase)))),
                if (!running && selWire != null && selWire! < doc.wires.length && doc.termPos(doc.wires[selWire!].a) != null && doc.termPos(doc.wires[selWire!].b) != null)
                  Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _BendHandles(_routeOf(doc.wires[selWire!]), doc.wires[selWire!].pts.isEmpty ? _curveMid(selWire!) : null)))),
                if (fx.isNotEmpty) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: FxPainter(fx, _clock)))),
                if (_cab && _doorAnim.value > 0.001) ..._doorLayer(),
                Positioned.fill(
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: _down,
                    onPointerMove: _move,
                    onPointerUp: _up,
                    onPointerCancel: _cancel,
                  ),
                ),
              ]),
            ),
          ),
        ),
        if (showUi) ..._overlays(context) else _restoreButton(),
        if (_view3d != null) _machine3d(context),
        if (_touch && _wireFrom != null && _wireTo != null && _wireScreen != null) _loupe(context),
      ]),
    );
  }

  /// a magnifier above the finger while a wire is dragged on a touch screen, so the
  /// terminal under the fingertip can be seen
  Widget _loupe(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    final f = box == null ? _wireScreen! : box.globalToLocal(_wireScreen!);
    const d = 124.0, lift = 104.0;
    final sz = MediaQuery.sizeOf(context);
    // above the finger, or below it near the top of the screen
    final up = f.dy - lift - d / 2 > 8;
    final cy = up ? f.dy - lift : f.dy + lift;
    final cx = f.dx.clamp(d / 2 + 4, sz.width - d / 2 - 4).toDouble();
    return Positioned(
      left: cx - d / 2,
      top: cy - d / 2,
      child: IgnorePointer(
        child: RawMagnifier(
          size: const Size(d, d),
          magnificationScale: 2.2,
          focalPointOffset: Offset(f.dx - cx, f.dy - cy),
          decoration: MagnifierDecoration(
            shape: CircleBorder(side: BorderSide(color: _wireSnap != null ? const Color(0xFF32E37A) : const Color(0xFF4FD8FF), width: 3)),
            shadows: const [BoxShadow(color: Color(0x88000000), blurRadius: 14, offset: Offset(0, 4))],
          ),
        ),
      ),
    );
  }

  /// a floating window with the machine in 3D, moving with the panel's circuit
  Widget _machine3d(BuildContext context) {
    final id = _view3d!;
    final p = doc.byId(id);
    final kind = p?.d.machine;
    if (p == null || kind == null || !kPlants3d.contains(kind)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _view3d = null);
      });
      return const SizedBox.shrink();
    }
    final pl = sim?.plants[id] ?? (_idlePlants[id] ??= makeLabPlant(kind)!);
    final mq = MediaQuery.of(context);
    final sz = mq.size;
    final w = math.min(420.0, sz.width - 24), h = w * 0.62;
    final p0 = _view3dPos ?? Offset(sz.width - w - 12, mq.padding.top + 70);
    final pos = Offset(p0.dx.clamp(0.0, math.max(0.0, sz.width - w)).toDouble(), p0.dy.clamp(0.0, math.max(0.0, sz.height - h - 60)).toDouble());
    return Positioned(
      left: pos.dx,
      top: pos.dy,
      width: w,
      child: Glass(
        radius: 20,
        tint: const Color(0xEE0A1228),
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (e) => setState(() => _view3dPos = pos + e.delta),
            child: Row(children: [
              const Icon(Icons.drag_indicator_rounded, size: 18, color: CC.muted),
              const SizedBox(width: 4),
              Expanded(child: Text('${p.id} · ${plantByKey(kind)!.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
              IconButton(
                  tooltip: 'اقفل', visualDensity: VisualDensity.compact, onPressed: () => setState(() => _view3d = null), icon: const Icon(Icons.close_rounded, size: 20)),
            ]),
          ),
          SizedBox(
            height: h,
            child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: _web3d
                    ? Machine3D(plant: pl, io: sim?.machIo(id), frame: _frame3d)
                    : CustomPaint(painter: machineFlatPainter(pl, sim?.machIo(id), _frame3d), size: Size(w - 20, h))),
          ),
          const SizedBox(height: 6),
          Text(running ? 'الماكينة شغالة مع دايرة اللوحة' : 'شغّل التغذية عشان الماكينة تتحرك مع دايرتك',
              style: TextStyle(color: running ? CC.green : CC.muted, fontSize: 12.5)),
          if (pl.count.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(spacing: 6, runSpacing: 4, children: [
                for (final e in pl.count.entries)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: const Color(0x223D8BFF), borderRadius: BorderRadius.circular(10)),
                    child: Text('${e.key}: ${e.value}', style: const TextStyle(fontSize: 12)),
                  ),
              ]),
            ),
        ]),
      ),
    );
  }

  /// the 3D page runs on the platforms with a web view (Android, Windows)
  static final bool _web3d = !kIsWeb && (Platform.isAndroid || Platform.isWindows);
  String? _view3d;
  Offset? _view3dPos;
  int get _frame3d => (_clock * Perf.simFps).round();

  Widget _partWidget(Placed p) {
    final sel = p.id == selPart || p.id == dragId;
    final sz = p.baseSize;
    final c = sim?.byId(p.id);
    final children = <Widget>[];
    final mk = p.d.machine;
    if (mk != null) {
      children.add(Positioned.fill(
          child: CustomPaint(
              painter: MachinePainter(mk,
                  x: c?.s.mx ?? (mk == 'cart' ? 0.5 : (mk == 'tank' ? 0.1 : 0.0)),
                  sw: c?.s.ms ?? const [false, false, false, false],
                  plant: kLabPlants.contains(mk) ? (sim?.plants[p.id] ?? (_idlePlants[p.id] ??= makeLabPlant(mk)!)) : null,
                  io: sim?.machIo(p.id),
                  coil: c != null && c.s.v > 230 * 0.6,
                  sprite: MachineSprites.of(mk),
                  run: () {
                    final m = c == null ? null : sim?.byId((p.p['motor'] as String?) ?? '');
                    return m != null && m.s.spd > 0.05 && (m.s.mode == 'star' || m.s.mode == 'delta' || m.s.mode == 'run');
                  }(),
                  valve: c?.s.valve ?? true,
                  motor: (p.p['motor'] as String?) ?? '',
                  local: [for (final id in _localTargets(p)) id != null && (sim?.byId(id)?.s.pr ?? false)],
                  phase: _phase))));
    } else if (p.d.side.isNotEmpty) {
      final lw = kLug * kPx;
      children
        ..add(Positioned.fill(child: CustomPaint(painter: SideLugPainter([p.d.printed(p.d.side[0]), p.d.printed(p.d.side[1])]))))
        ..add(Positioned(
            left: lw,
            right: lw,
            top: 0,
            bottom: 0,
            child: () {
              final img = Image.asset(p.d.info?.asset ?? '', fit: BoxFit.contain, filterQuality: FilterQuality.medium);
              // a blue pilot lamp: the green lens with green and blue swapped
              if (p.d.engine == 'lamp' && p.p['col'] == 'b') {
                return ColorFiltered(
                    colorFilter: const ColorFilter.matrix([1, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 0]), child: img);
              }
              return img;
            }()));
    } else if (p.d.engine == 'motor' || p.d.engine == 'motor1') {
      children
        ..add(Positioned.fill(child: CustomPaint(painter: MotorPlatePainter((p.p['links'] ?? 'none') as String, single: p.d.engine == 'motor1'))))
        ..add(Positioned(
          left: 0,
          right: 0,
          top: (MotorPlate.plateY + MotorPlate.plateH + 6) * kPx,
          bottom: 0,
          child: Image.asset(p.d.info?.asset ?? 'assets/panel/motor.webp', fit: BoxFit.contain, filterQuality: FilterQuality.medium),
        ));
    } else if (p.d.sprite == 'overload_base') {
      children.add(Positioned.fill(child: _overloadBase()));
    } else {
      children.add(Positioned.fill(child: Image.asset(p.d.info?.asset ?? '', fit: BoxFit.fill, filterQuality: FilterQuality.medium)));
    }
    if (p.d.engine == 'vm' || p.d.engine == 'am') {
      // the needle follows the reading (the voltage across it, or its line current)
      final v = c == null
          ? 0.0
          : (p.d.engine == 'vm' ? (sim?.nets?.vAcross('${p.id}.X1', '${p.id}.X2') ?? 0.0) : c.s.current);
      final max = ((p.p['max'] ?? p.d.params['max']) as num).toDouble();
      children.add(Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: MeterDialPainter(v, max, p.d.engine == 'vm' ? 'V' : 'A')))));
    }
    if (c != null) children.addAll(_liveOverlay(p, c));
    if (p.p['burnt'] == true) children.addAll(_burntOverlay(p));
    // id label
    children.add(Positioned(
      left: 0,
      right: 0,
      bottom: -11 * kPx,
      child: Center(
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: 2.2 * kPx, vertical: 0.2 * kPx),
          decoration: BoxDecoration(color: const Color(0xFFF5D547), borderRadius: BorderRadius.circular(1.5 * kPx), boxShadow: const [BoxShadow(color: Color(0x40000000), offset: Offset(0, 1.5))]),
          child: Text('-${doc.label(p)}', textDirection: TextDirection.ltr, style: TextStyle(fontSize: 5.6 * kPx, fontWeight: FontWeight.w800, color: const Color(0xFF15181B), height: 1.2)),
        ),
      ),
    ));
    if (_snapHost?.id == p.id) {
      children.add(Positioned.fill(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: CC.green, width: 3),
              borderRadius: BorderRadius.circular(6),
              boxShadow: glow(CC.green, 1.0),
            ),
          ),
        ),
      ));
    }
    if (sel) {
      children.add(Positioned.fill(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: _blocked && p.id == dragId ? CC.red : CC.amber, width: 3),
              borderRadius: BorderRadius.circular(6),
              boxShadow: glow(_blocked && p.id == dragId ? CC.red : CC.amber, 0.9),
            ),
          ),
        ),
      ));
    }
    final k = p.scale;
    final body = Stack(clipBehavior: Clip.none, children: children);
    return Positioned(
      left: p.x * kPx,
      top: p.y * kPx,
      width: sz.width * k * kPx,
      height: sz.height * k * kPx,
      // each part in a layer of its own: a running motor or machine repaints only
      // itself, not every lamp glow and label on the plate with it
      child: IgnorePointer(
        child: RepaintBoundary(
          child: k == 1.0
              ? body
              : Transform.scale(
                  scale: k,
                  alignment: Alignment.topLeft,
                  child: OverflowBox(
                      alignment: Alignment.topLeft,
                      minWidth: sz.width * kPx,
                      maxWidth: sz.width * kPx,
                      minHeight: sz.height * kPx,
                      maxHeight: sz.height * kPx,
                      child: body),
                ),
        ),
      ),
    );
  }

  /// scorch marks and a red tag on a burnt part
  List<Widget> _burntOverlay(Placed p) => [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3 * kPx),
              gradient: RadialGradient(
                center: const Alignment(0, -0.35),
                radius: 0.9,
                colors: [const Color(0xE6120D0A), const Color(0x99201610), const Color(0x00201610)],
                stops: const [0, 0.45, 1],
              ),
            ),
          ),
        ),
        Positioned(
          top: -11 * kPx,
          left: -20 * kPx,
          right: -20 * kPx,
          child: Center(
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 2.6 * kPx, vertical: 0.3 * kPx),
              decoration: BoxDecoration(color: CC.red, borderRadius: BorderRadius.circular(3 * kPx), boxShadow: glow(CC.red, 0.8)),
              child: Text('محترق', style: TextStyle(fontSize: 5.4 * kPx, fontWeight: FontWeight.w800, color: Colors.white, height: 1.25)),
            ),
          ),
        ),
      ];

  /// the stand-alone overload: its input terminal row on top (the output row drawn again,
  /// relabelled 1/L1 3/L2 5/L3), then the overload body without its copper fingers
  Widget _overloadBase() => LayoutBuilder(builder: (context, box) {
        final k = box.maxWidth / OverloadBase.srcW;
        Widget band(double from, double to, double at) => Positioned(
              left: 0,
              right: 0,
              top: at * k,
              height: (to - from) * k,
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  maxHeight: OverloadBase.srcH * k,
                  minHeight: OverloadBase.srcH * k,
                  child: Transform.translate(
                    offset: Offset(0, -from * k),
                    child: Image.asset('assets/panel/overload.webp', width: box.maxWidth, height: OverloadBase.srcH * k, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                  ),
                ),
              ),
            );
        return Stack(clipBehavior: Clip.none, children: [
          band(OverloadBase.body, OverloadBase.srcH, OverloadBase.rowH),
          band(OverloadBase.y0, OverloadBase.y1, 0),
          // the copied row still says 2/T1…: cover it with the input names
          Positioned(
            left: 14 * k,
            top: 124 * k,
            width: 286 * k,
            height: 32 * k,
            child: ColoredBox(
              color: const Color(0xFFE5E5E5),
              child: Stack(children: [
                for (final (x, t) in const [(60.0, '1/L1'), (148.0, '3/L2'), (236.0, '5/L3')])
                  Positioned(
                    left: (x - 14 - 30) * k,
                    width: 60 * k,
                    top: 0,
                    bottom: 0,
                    child: Center(child: Text(t, style: TextStyle(fontSize: 19 * k, color: const Color(0xFF6E7480), height: 1))),
                  ),
              ]),
            ),
          ),
        ]);
      });

  List<Widget> _liveOverlay(Placed p, Comp c) {
    final sz = p.baseSize;
    if (p.p['burnt'] == true && !p.d.engine.startsWith('motor')) return const [];
    Widget badge(String t, Color col) => Positioned(
          top: -11 * kPx,
          left: -20 * kPx,
          right: -20 * kPx,
          child: Center(
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 2.6 * kPx, vertical: 0.3 * kPx),
              decoration: BoxDecoration(color: col, borderRadius: BorderRadius.circular(3 * kPx), boxShadow: glow(col, 0.8)),
              child: Text(t, style: TextStyle(fontSize: 5.4 * kPx, fontWeight: FontWeight.w800, color: Colors.white, height: 1.25)),
            ),
          ),
        );
    switch (p.d.engine) {
      case 'sup':
        if (p.p['sw'] != true) return const [];
        return [badge(c.s.on ? 'I · ON' : 'O · OFF', c.s.on ? const Color(0xFF1FA463) : const Color(0xFF59657A))];
      case 'lamp':
        final lit = c.s.v > (c.num_('V') * 0.6) && !c.s.dead && c.s.fault != 'lamp_dead';
        if (!lit) return const [];
        if (p.p['snd'] == 'siren') {
          final on = (_phase * 6) % 1 < 0.5;
          return [
            Positioned(
                left: -14 * kPx,
                right: -14 * kPx,
                top: -14 * kPx,
                bottom: -14 * kPx,
                child: IgnorePointer(child: CustomPaint(painter: SirenPainter(_phase)))),
            Positioned(
              left: kLug * kPx,
              right: kLug * kPx,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFFFF3B30).withValues(alpha: on ? 0.45 : 0.1),
                    boxShadow: [BoxShadow(color: const Color(0xFFFF3B30).withValues(alpha: on ? 0.9 : 0.2), blurRadius: 50, spreadRadius: 8)],
                  ),
                ),
              ),
            ),
          ];
        }
        final col = switch (p.p['col'] ?? p.d.params['col']) {
          'r' => const Color(0xFFFF3B30),
          'y' => const Color(0xFFFFC21A),
          'b' => const Color(0xFF3D8BFF),
          _ => const Color(0xFF2FE07A)
        };
        // face-on lens in the middle between the two lugs
        final lens = (sz.width - 2 * kLug) * 0.62 * kPx;
        return [
          Positioned(
            left: (sz.width * kPx - lens) / 2,
            top: (sz.height * kPx - lens) / 2,
            width: lens,
            height: lens,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [Colors.white.withValues(alpha: 0.95), col, col.withValues(alpha: 0.85)], stops: const [0, 0.45, 1]),
                  boxShadow: [BoxShadow(color: col.withValues(alpha: 0.85), blurRadius: 60, spreadRadius: 12), BoxShadow(color: col.withValues(alpha: 0.6), blurRadius: 16)],
                ),
              ),
            ),
          ),
        ];
      case 'kc':
      case 'relay':
        if (c.s.forced) return [badge('يدوي · ON', const Color(0xFF3D8BFF))];
        if (c.s.chat) return [badge('رفرفة!', CC.red)];
        return [badge(c.s.on ? 'ON' : (c.s.hum ? 'HUM' : 'OFF'), c.s.on ? const Color(0xFF1FA463) : (c.s.hum ? CC.red : const Color(0xFF59657A)))];
      case 'timer':
      case 'tsd':
        final tm = c.num_('T');
        final txt = c.s.on ? '${math.min(c.s.el, tm).toStringAsFixed(1)} / ${tm.toStringAsFixed(0)} ث' : 'OFF';
        return [badge(txt, c.s.on ? CC.amber : const Color(0xFF59657A))];
      case 'counter':
        final n = c.num_('N').round();
        return [badge(c.s.rst ? 'RESET' : '${c.s.cnt} / $n', c.s.sw ? const Color(0xFF1FA463) : (c.s.cnt > 0 ? CC.amber : const Color(0xFF59657A)))];
      case 'phr':
        return [badge(c.s.on ? 'OK' : 'FAULT', c.s.on ? const Color(0xFF1FA463) : CC.red)];
      case 'ptimer':
        final tm = c.num_('T');
        return [badge(c.s.sw ? 'تم · ${tm.toStringAsFixed(0)} ث' : (c.s.el > 0 ? '${c.s.el.toStringAsFixed(1)} / ${tm.toStringAsFixed(0)} ث' : 'OFF'), c.s.sw ? const Color(0xFF1FA463) : (c.s.el > 0 ? CC.amber : const Color(0xFF59657A)))];
      case 'vm':
        final v = sim?.nets?.vAcross('${p.id}.X1', '${p.id}.X2') ?? 0;
        return [badge('${v.toStringAsFixed(0)} V', v > 1 ? const Color(0xFF1FA463) : const Color(0xFF59657A))];
      case 'am':
        return [badge('${c.s.current.toStringAsFixed(1)} A', c.s.current > 0.05 ? const Color(0xFF1FA463) : const Color(0xFF59657A))];
      case 'kwh':
        return [badge('${c.s.el.toStringAsFixed(4)} kWh · ${(c.s.current / 1000).toStringAsFixed(2)} kW', c.s.current > 1 ? const Color(0xFF1FA463) : const Color(0xFF59657A))];
      case 'tower':
        final n = sim?.nets;
        final k = sz.width * kPx / 472; // sprite pixels → screen
        Widget seg(String t, double y0, double y1, Color col) {
          final on = n != null && n.vAcross('${p.id}.$t', '${p.id}.N') > 150;
          if (!on) return const SizedBox.shrink();
          return Positioned(
            left: 36 * k,
            width: 400 * k,
            top: y0 * k,
            height: (y1 - y0) * k,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6 * k),
                  gradient: LinearGradient(colors: [col.withValues(alpha: 0.75), Colors.white.withValues(alpha: 0.85), col.withValues(alpha: 0.75)]),
                  boxShadow: [BoxShadow(color: col.withValues(alpha: 0.9), blurRadius: 60, spreadRadius: 10)],
                ),
              ),
            ),
          );
        }
        return [
          seg('R', 82, 356, const Color(0xFFFF3B30)),
          seg('Y', 380, 648, const Color(0xFFFFB020)),
          seg('G', 676, 944, const Color(0xFF2FE07A)),
        ];
      case 'mcb1':
      case 'mcb2':
      case 'mcb3':
      case 'mcb4':
      case 'rccb':
      case 'fuse':
      case 'mpcb':
        return [badge(c.s.trip ? 'TRIP' : (c.s.on ? 'I · ON' : 'O · OFF'), c.s.trip ? CC.red : (c.s.on ? const Color(0xFF1FA463) : const Color(0xFF59657A)))];
      case 'ol':
        final h = (c.s.heat / 150).clamp(0.0, 1.0).toDouble();
        return [
          badge(c.s.trip ? 'TRIP' : '${c.num_('set').toStringAsFixed(1)} A${h > 0.05 ? ' · ${(h * 100).round()}٪' : ''}',
              c.s.trip ? CC.red : (h > 0.05 ? heatColor(h) : const Color(0xFF59657A))),
        ];
      case 'pb_no':
      case 'pb_nc':
      case 'estop':
        final down = c.type == 'estop' ? c.s.lat : c.s.pr;
        if (!down) return const [];
        final cap = (sz.width - 2 * kLug) * 0.7 * kPx;
        return [
          Positioned(
              left: (sz.width * kPx - cap) / 2,
              top: (sz.height * kPx - cap) / 2,
              width: cap,
              height: cap,
              child: IgnorePointer(
                child: DecoratedBox(
                    decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: 0.35), border: Border.all(color: CC.amber, width: 0.8 * kPx))),
              )),
          badge('مضغوط', CC.amber),
        ];
      case 'motor':
      case 'motor1':
        final run = c.s.mode == 'star' || c.s.mode == 'delta' || c.s.mode == 'run';
        final spin = run || c.s.spd > 0.02
            ? [
                Positioned.fill(
                    child: IgnorePointer(
                        child: CustomPaint(painter: MotorRunPainter(c.s.ang, c.s.dir == 0 ? 1 : c.s.dir, c.s.spd, const Offset(8, 122))))),
              ]
            : const <Widget>[];
        final mode = {
              'off': 'STOPPED',
              'star': 'RUN · STAR',
              'delta': 'RUN · DELTA',
              'run': 'RUN',
              'single': c.type == 'motor1' ? 'HUM · NO START' : 'PHASE LOSS',
              'over': 'OVERVOLT',
              'dead': 'BURNT'
            }[c.s.mode] ??
            c.s.mode;
        final bad = c.s.mode == 'single' || c.s.mode == 'over' || c.s.mode == 'dead';
        final heat = (c.s.heat / 150).clamp(0.0, 1.0).toDouble();
        return [
          ...spin,
          // the motor's temperature under it: green → yellow → orange → red
          Positioned(
            left: 4 * kPx,
            right: 4 * kPx,
            bottom: -9 * kPx,
            height: 6.5 * kPx,
            child: IgnorePointer(
              child: Row(children: [
                Text('🌡', style: TextStyle(fontSize: 5 * kPx, height: 1)),
                SizedBox(width: 1.5 * kPx),
                Expanded(child: HeatBar(heat, height: 3 * kPx)),
                SizedBox(width: 1.5 * kPx),
                Text('${(heat * 100).round()}٪',
                    textDirection: TextDirection.ltr, style: TextStyle(fontSize: 4.6 * kPx, color: heatColor(heat), fontWeight: FontWeight.w800, height: 1)),
              ]),
            ),
          ),
          if (heat > 0.6)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6 * kPx),
                    boxShadow: [BoxShadow(color: heatColor(heat).withValues(alpha: (heat - 0.6) * 1.4), blurRadius: 40, spreadRadius: 2)],
                  ),
                ),
              ),
            ),
          Positioned(
            right: 4 * kPx,
            bottom: 6 * kPx,
            child: Container(
              padding: EdgeInsets.all(2.2 * kPx),
              decoration: BoxDecoration(color: const Color(0xE60A1228), borderRadius: BorderRadius.circular(3 * kPx), border: Border.all(color: bad ? CC.red : (run ? CC.green : CC.line2))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                Text(mode, style: TextStyle(fontSize: 7 * kPx, fontWeight: FontWeight.w800, color: bad ? CC.red : (run ? CC.green : CC.text2))),
                Text('${(c.s.spd * 1450).round()} rpm · ${c.s.current.toStringAsFixed(1)} A',
                    textDirection: TextDirection.ltr,
                    style: TextStyle(fontSize: 5.4 * kPx, color: CC.text2, fontFamily: CC.mono)),
                if (c.s.load) Text('حمل زائد', style: TextStyle(fontSize: 5.4 * kPx, color: CC.gold, fontWeight: FontWeight.w700)),
                if (run) Text(c.s.dir == 1 ? '↻' : '↺', style: TextStyle(fontSize: 9 * kPx, color: CC.cyan, height: 1)),
              ]),
            ),
          ),
          Positioned(
            left: 2 * kPx,
            top: 58 * kPx,
            child: Transform.rotate(
              angle: c.s.ang * math.pi / 180,
              child: Icon(Icons.toys, size: 26 * kPx, color: run ? CC.cyan : CC.muted),
            ),
          ),
        ];
    }
    return const [];
  }

  // --------------------------------------------------------------- overlays
  Widget _restoreButton() => Positioned(
        top: MediaQuery.of(context).padding.top + 10,
        left: 12,
        child: Glass(
          radius: 22,
          child: IconButton(
            tooltip: 'إظهار الأدوات',
            onPressed: () => setState(() => showUi = true),
            icon: const Icon(Icons.unfold_more_rounded, color: CC.text),
          ),
        ),
      );

  List<Widget> _overlays(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final bottom = MediaQuery.of(context).padding.bottom;
    final selP = selPart == null ? null : doc.byId(selPart!);
    return [
      // top bar
      Positioned(
        top: top + 10,
        left: 12,
        right: 12,
        child: Row(children: [
          Glass(
            radius: 22,
            child: IconButton(onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_forward_rounded, color: CC.text), tooltip: 'رجوع'),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Glass(
              radius: 22,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: running ? CC.green : CC.muted, boxShadow: running ? glow(CC.green) : null),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _cab && pending == null && _wireFrom == null && flash.isEmpty
                        ? _cabStatus()
                        : pending != null
                        ? 'اختر الطرف الثاني للسلك (حرّك الشاشة براحتك) · اضغط نفس الطرف للإلغاء'
                        : running
                            ? (flash.isNotEmpty
                                ? 'قصر كهربائي! افصل التغذية وصحّح التوصيل'
                                : 'الوهج = عليه جهد بس (أحمر L1 · أصفر L2 · أزرق L3) · الشرطات المتحركة = تيار ماشي فعلًا · اضغط على الكونتاكتور بصباعك لاختبار القدرة')
                            : _wireFrom != null
                                ? 'اسحب إلى الطرف الآخر ثم اترك…'
                                : _inExam
                                    ? 'امتحان: شغّل واضغط الضواغط وقِس، ثم حدّد كل عطل من الزر الأصفر'
                                : ex != null
                                    ? 'تمرين: وصّل حسب المخطط، ثم افحص التوصيل وشغّل'
                                    : 'اسحب من طرف لطرف أو اضغط طرفين للتوصيل · اضغط مطولًا على المكون لتحريكه، والمحدد يتحرك فورًا',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                ),
                if (running || _tracked.isNotEmpty) _bell(),
                if (_inExam)
                  TextButton.icon(
                    onPressed: _examPanel,
                    icon: const CcIcon(CcIcons.warning, color: CC.gold, size: 18),
                    label: Text('${examRun!.leftText} · ${examRun!.found.length}/${examRun!.faults.length}',
                        style: TextStyle(color: examRun!.left < 60 ? CC.red : CC.gold, fontFamily: CC.mono)),
                  ),
                if (fault != null)
                  TextButton.icon(
                    onPressed: _faultPanel,
                    icon: const CcIcon(CcIcons.warning, color: CC.gold, size: 18),
                    label: Text(fault!.clockText(), style: const TextStyle(color: CC.gold, fontFamily: CC.mono)),
                  ),
              ]),
            ),
          ),
          const SizedBox(width: 8),
          Glass(
            radius: 22,
            child: IconButton(
                onPressed: () => setState(() {
                      showUi = false;
                      libOpen = false;
                    }),
                icon: const Icon(Icons.fullscreen_rounded, color: CC.text),
                tooltip: 'إخفاء الأدوات'),
          ),
        ]),
      ),
      // notifications under the bell: open only when the user asks
      Positioned(top: top + 70, left: 12, right: 12, child: _bellPanel()),
      // library drawer
      AnimatedPositioned(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        top: top + 70,
        bottom: bottom + 96,
        right: libOpen ? 12 : -340,
        width: 320,
        child: _library(),
      ),
      if (meter) _meterPanel(bottom),
      if (_drawPanel(bottom) case final w?) w,
      if (ex != null) _schemPanel(top, bottom),
      // bottom toolbar
      Positioned(
        left: 12,
        right: 12,
        bottom: bottom + 12,
        child: Center(
          child: Glass(
            radius: 30,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (_cab) ..._cabTools(),
                if (ex != null) _tool(Icons.schema_outlined, 'المخطط والمهام', () => setState(() => schemOpen = !schemOpen), active: schemOpen),
                if (ex != null && !_shut) _tool(Icons.fact_check_outlined, 'فحص التوصيل', _checkWiring),
                if (!_cab) _tool(Icons.add_rounded, 'المكونات', () => setState(() => libOpen = !libOpen), active: libOpen),
                if (!_shut) _colorTool(),
                if (!_shut) _tool(Icons.link_rounded, _chain ? 'توصيل متتابع: يعمل' : 'توصيل متتابع', () {
                  setState(() => _chain = !_chain);
                  SharedPreferences.getInstance().then((p) => p.setBool('lab_chain', _chain));
                  _toast(_chain
                      ? 'التوصيل المتتابع شغّال: كل سلك جديد يبدأ من آخر طرف وصلت له. اضغط نفس الطرف لإيقاف السلسلة.'
                      : 'التوصيل المتتابع متوقف.');
                }, active: _chain),
                _PowerButton(on: running, onTap: _power),
                if (!_shut) _tool(Icons.speed_rounded, 'جهاز القياس', () => setState(() {
                      meter = !meter;
                      pending = null;
                      if (!meter) {
                        probeRed = null;
                        probeBlack = null;
                      }
                    }), active: meter),
                _tool(Icons.zoom_in_rounded, 'تكبير', () => _zoomBy(1.4)),
                _tool(Icons.zoom_out_rounded, 'تصغير', () => _zoomBy(1 / 1.4)),
                _tool(Icons.center_focus_strong_rounded, 'ملء الشاشة', _fit),
                if (!_cab) _tool(Icons.aspect_ratio_rounded, 'مقاس اللوحة', _plateSheet),
                if (!_shut) _tool(Icons.undo_rounded, 'تراجع', _undo.isEmpty ? null : _undoAct),
                if (!_shut) _tool(Icons.redo_rounded, 'إعادة', _redo.isEmpty ? null : _redoAct),
                if (selP != null && !_shut) _tool(Icons.tune_rounded, 'الخصائص', () => _propsSheet(selP)),
                if (selWire != null && selWire! < doc.wires.length && doc.wires[selWire!].pts.isNotEmpty)
                  _tool(Icons.gesture_rounded, 'رجّع السلك منحني تلقائي', () {
                    _snapshot();
                    doc.wires[selWire!].pts = [];
                    _changed();
                  }),
                if ((selP != null || selWire != null) && !_shut) _tool(Icons.delete_outline_rounded, 'حذف', _deleteSel, danger: true),
                if (doc.wires.isNotEmpty && !_cab) _tool(Icons.auto_fix_high_rounded, 'تنسيق الأسلاك', _tidyWires),
                if (doc.wires.isNotEmpty && !_shut && !doc.ducted) _tool(Icons.layers_clear_rounded, 'مسح كل الأسلاك', _clearWires, danger: true),
                _tool(Icons.more_horiz_rounded, 'المزيد', _moreSheet),
              ]),
            ),
          ),
        ),
      ),
    ];
  }

  Widget _meterPanel(double bottom) {
    final (value, note) = _reading();
    return Positioned(
      left: 12,
      bottom: bottom + 92,
      child: Glass(
        radius: 22,
        tint: const Color(0xF0141A22),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: SizedBox(
          width: 250,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              const Icon(Icons.speed_rounded, color: Color(0xFFF5C518), size: 20),
              const SizedBox(width: 6),
              Text(running ? 'جهد V~' : 'توصيل Ω', style: const TextStyle(color: Color(0xFFF5C518), fontWeight: FontWeight.w700)),
              const Spacer(),
              InkWell(
                  onTap: () => setState(() {
                        probeRed = null;
                        probeBlack = null;
                      }),
                  child: const Icon(Icons.restart_alt_rounded, color: CC.muted, size: 20)),
            ]),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: const Color(0xFF9FB59A), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF2A2F35), width: 3)),
              child: Text(value,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontFamily: CC.mono, fontSize: 30, fontWeight: FontWeight.w700, color: Color(0xFF1C2420))),
            ),
            const SizedBox(height: 6),
            Text(note, style: const TextStyle(fontSize: 12.5, color: CC.text2, height: 1.5)),
            if (!running)
              const Text('اللوحة مفصولة: القياس بالأوم آمن. شغّل التغذية لقياس الجهد.', style: TextStyle(fontSize: 11.5, color: CC.muted, height: 1.5)),
          ]),
        ),
      ),
    );
  }

  Widget _tool(IconData i, String tip, VoidCallback? onTap, {bool active = false, bool danger = false}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: IconButton(
          tooltip: tip,
          onPressed: onTap,
          style: IconButton.styleFrom(backgroundColor: active ? const Color(0x333D8BFF) : null),
          icon: Icon(i, color: onTap == null ? CC.line2 : (danger ? CC.red : (active ? CC.amber : CC.text)), size: 26),
        ),
      );

  Widget _colorTool() {
    final w = selWire != null && selWire! < doc.wires.length ? wireColor(doc.wires[selWire!].color) : (color == 'auto' ? null : wireColor(color));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkResponse(
        onTap: _colorSheet,
        radius: 26,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: w?.color,
            gradient: w == null ? const SweepGradient(colors: [Color(0xFF8D5A3B), Color(0xFF262A30), Color(0xFF8E959C), Color(0xFF2F7FE0), Color(0xFFE53935), Color(0xFF8D5A3B)]) : null,
            border: Border.all(color: Colors.white.withValues(alpha: 0.7), width: 2),
          ),
          child: w == null ? const Center(child: Text('A', style: TextStyle(fontWeight: FontWeight.w800, color: Colors.white))) : null,
        ),
      ),
    );
  }

  Widget _library() {
    final q = query.trim();
    return Glass(
      radius: 24,
      tint: const Color(0xE60A1228),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: TextField(
            onChanged: (v) => setState(() => query = v),
            decoration: const InputDecoration(
              hintText: 'ابحث في المكونات',
              prefixIcon: Icon(Icons.search_rounded, color: CC.muted),
              isDense: true,
            ),
          ),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(8, 0, 8, 12), children: [
            for (final cat in kLabCategories)
              if (q.isEmpty || cat.parts.any((k) => kLabParts[k]!.nameAr.contains(q)))
                Theme(
                  data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    initiallyExpanded: q.isNotEmpty || cat == kLabCategories.first,
                    tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: Container(width: 10, height: 10, decoration: BoxDecoration(shape: BoxShape.circle, color: Color(cat.color))),
                    title: Text(cat.nameAr, style: const TextStyle(fontWeight: FontWeight.w700)),
                    trailing: Text('${cat.parts.length}', style: const TextStyle(color: CC.muted)),
                    children: [
                      for (final k in cat.parts)
                        if (q.isEmpty || kLabParts[k]!.nameAr.contains(q)) _libItem(kLabParts[k]!),
                    ],
                  ),
                ),
          ]),
        ),
      ]),
    );
  }

  Widget _libItem(LabPartDef d) {
    Widget thumb;
    if (kStructural.contains(d.key)) {
      thumb = const Icon(Icons.horizontal_rule_rounded, color: CC.text2);
    } else if (d.machine != null) {
      final f = d.frame;
      thumb = FittedBox(child: SizedBox(width: f.width * kPx, height: f.height * kPx, child: CustomPaint(painter: MachinePainter(d.machine!, sprite: MachineSprites.of(d.machine!)))));
    } else {
      thumb = Image.asset(d.info?.asset ?? '', fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.memory_rounded, color: CC.muted));
    }
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        _addPart(d.key);
        AudioService.instance.sfx('ui_tap');
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(children: [
          SizedBox(width: 54, height: 54, child: thumb),
          const SizedBox(width: 10),
          Expanded(child: Text(d.nameAr, style: const TextStyle(fontSize: 14))),
          const Icon(Icons.add_circle_outline_rounded, color: CC.accentSoft, size: 20),
        ]),
      ),
    );
  }
}

class _PowerButton extends StatelessWidget {
  final bool on;
  final VoidCallback onTap;
  const _PowerButton({required this.on, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: InkResponse(
        onTap: onTap,
        radius: 32,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: on ? const [Color(0xFFFF7A7A), Color(0xFFD7263D)] : const [Color(0xFF4BE39A), Color(0xFF16A35B)]),
            boxShadow: glow(on ? CC.red : CC.green, 1.1),
          ),
          child: Icon(on ? Icons.stop_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 32),
        ),
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  final String label;
  final WireColor? color;
  final bool selected;
  final VoidCallback onTap;
  const _ColorDot({required this.label, required this.color, required this.selected, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 96,
        padding: const EdgeInsets.all(8),
        decoration: panelBox(color: selected ? CC.amberBg : CC.surface, border: selected ? CC.amber : CC.line, radius: 14),
        child: Column(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color?.color,
              gradient: color == null
                  ? const SweepGradient(colors: [Color(0xFF8D5A3B), Color(0xFF262A30), Color(0xFF8E959C), Color(0xFF2F7FE0), Color(0xFFE53935), Color(0xFF8D5A3B)])
                  : (color!.stripe != null ? LinearGradient(colors: [color!.color, color!.stripe!, color!.color, color!.stripe!]) : null),
              border: Border.all(color: Colors.white54, width: 1.5),
            ),
          ),
          const SizedBox(height: 6),
          Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, height: 1.3)),
        ]),
      ),
    );
  }
}

class _DotGrid extends CustomPainter {
  final Matrix4 m;
  _DotGrid(this.m) : _key = Object.hashAll(m.storage);
  final int _key; // the view's pan and zoom when this was made
  @override
  void paint(Canvas c, Size size) {
    final s = m.getMaxScaleOnAxis();
    final step = math.max(18.0, 40 * s * kPx / 4);
    final tx = m.getTranslation().x % step, ty = m.getTranslation().y % step;
    final p = Paint()..color = const Color(0x22A9C8FF);
    for (var x = tx; x < size.width; x += step) {
      for (var y = ty; y < size.height; y += step) {
        c.drawCircle(Offset(x, y), 1.1, p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotGrid old) => old._key != _key;
}

/// the selected wire's grips: a dot on each corner and a bar across each leg's middle
/// (a free curve shows one grip in its middle)
class _BendHandles extends CustomPainter {
  final List<Offset> route;
  final Offset? curveMid; // set when the wire is still a free curve
  _BendHandles(this.route, this.curveMid);

  @override
  void paint(Canvas c, Size size) {
    final fill = Paint()..color = const Color(0xFFFFFFFF);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = const Color(0xFF3D8BFF);
    void grip(Offset o, double r) {
      c.drawCircle(o * kPx, r, fill);
      c.drawCircle(o * kPx, r, ring);
    }

    if (curveMid != null) {
      grip(curveMid!, 9);
      return;
    }
    for (var i = 1; i < route.length - 1; i++) {
      grip(route[i], 7.5);
    }
    for (var i = 0; i < route.length - 1; i++) {
      if ((route[i + 1] - route[i]).distance > 12) grip((route[i] + route[i + 1]) / 2, 8);
    }
  }

  @override
  bool shouldRepaint(covariant _BendHandles old) => true;
}

/// a wiring problem the lab has found, and whether it has been fixed since
class _Tracked {
  WiringIssue issue;
  final int order;
  bool fixed = false;
  _Tracked(this.issue, this.order);
}


/// green → yellow → orange → red as [t] goes 0 → 1
Color heatColor(double t) {
  const stops = [Color(0xFF2FE07A), Color(0xFFFFD21A), Color(0xFFFF8A00), Color(0xFFFF3B30)];
  final x = (t.clamp(0.0, 1.0) * 3);
  final i = x.floor().clamp(0, 2);
  return Color.lerp(stops[i], stops[i + 1], x - i)!;
}

/// a thin bar filling with heat, coloured by how hot it is
class HeatBar extends StatelessWidget {
  final double value, height;
  const HeatBar(this.value, {super.key, this.height = 8});
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: SizedBox(
          height: height,
          child: Stack(fit: StackFit.expand, children: [
            const ColoredBox(color: Color(0x66101828)),
            FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: value.clamp(0.0, 1.0),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [const Color(0xFF2FE07A), heatColor(value * 0.5), heatColor(value)]),
                ),
              ),
            ),
          ]),
        ),
      );
}
