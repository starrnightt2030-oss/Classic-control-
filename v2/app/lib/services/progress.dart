// The certificate path: which panel exercises the trainee finished on their own (all
// tasks done, wired without showing the solution) and the best troubleshooting exam.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PathLevel {
  final String title, about;
  final List<String> circuits; // exercise ids; empty = the troubleshooting exam
  const PathLevel(this.title, this.about, this.circuits);
}

const kExamPass = 70;

const kPathLevels = [
  PathLevel('المستوى 1 · الأساسيات', 'التشغيل المباشر والإمساك الذاتي والتحكم من أكثر من مكان', ['c_dol', 'c_2loc', 'c_2start', 'c_2hand']),
  PathLevel('المستوى 2 · المؤقتات والعدادات', 'تأخير التوصيل والفصل، وإنارة السلم، ومنع إعادة التشغيل، والعداد',
      ['c_ondelay', 'c_offdelay', 'c_stair', 'c_fan_after', 'c_restart_lock', 'c_count']),
  PathLevel('المستوى 3 · أكثر من محرك', 'التتابع بالشروط وبالمؤقتات', ['c_seq_on', 'c_seq_off', 'c_seq_time', 'c_seq_swap', 'c_seq3']),
  PathLevel('المستوى 4 · عكس الحركة', 'العكس بالضواغط وبمفاتيح نهاية الشوط والحركة الترددية', ['c_rev', 'c_rev_semi', 'c_rev_auto', 'c_rev_timer']),
  PathLevel('المستوى 5 · ستار دلتا', 'بدء المحركات الكبيرة في اتجاه واحد وفي اتجاهين', ['c_sd', 'c_sd2']),
  PathLevel('المستوى 6 · امتحان الأعطال', 'اجتز امتحان أعطال بدرجة $kExamPass أو أكثر', []),
];

class Progress extends ChangeNotifier {
  Progress._();
  static final instance = Progress._();
  static const _key = 'cc.progress.v1';

  final Map<String, String> done = {}; // exercise id → date finished
  int bestExam = 0;
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    final p = await SharedPreferences.getInstance();
    final j = jsonDecode(p.getString(_key) ?? '{}') as Map<String, dynamic>;
    done.addAll(((j['done'] as Map<String, dynamic>?) ?? const {}).map((k, v) => MapEntry(k, '$v')));
    bestExam = (j['exam'] as num?)?.toInt() ?? 0;
    _loaded = true;
    notifyListeners();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode({'done': done, 'exam': bestExam}));
    notifyListeners();
  }

  /// true when this finish is new
  Future<bool> finish(String exercise) async {
    await load();
    if (done.containsKey(exercise)) return false;
    done[exercise] = DateTime.now().toIso8601String().substring(0, 10);
    await _save();
    return true;
  }

  Future<void> exam(int score) async {
    await load();
    if (score <= bestExam) return;
    bestExam = score;
    await _save();
  }

  bool levelDone(PathLevel l) => l.circuits.isEmpty ? bestExam >= kExamPass : l.circuits.every(done.containsKey);

  /// a level opens when the one before it is done
  bool levelOpen(int i) => i == 0 || levelDone(kPathLevels[i - 1]);

  bool get allDone => kPathLevels.every(levelDone);

  int get stepsDone => kPathLevels.fold(0, (a, l) => a + (l.circuits.isEmpty ? (bestExam >= kExamPass ? 1 : 0) : l.circuits.where(done.containsKey).length));
  int get stepsAll => kPathLevels.fold(0, (a, l) => a + (l.circuits.isEmpty ? 1 : l.circuits.length));
}
