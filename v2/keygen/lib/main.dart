// مولّد أكواد التفعيل لتطبيق Control Academy — للمالك فقط.
// It holds the signing key (sealed with a PIN), issues trial and licence codes bound to
// one device, keeps every subscriber, and publishes the price and payment numbers.
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'bio.dart';
import 'issue_page.dart';
import 'pages.dart';
import 'store.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.instance.load();
  runApp(const KeygenApp());
}

class KeygenApp extends StatelessWidget {
  const KeygenApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'مولّد الأكواد',
        debugShowCheckedModeBanner: false,
        theme: K.theme(),
        locale: const Locale('ar', 'EG'),
        supportedLocales: const [Locale('ar', 'EG'), Locale('en')],
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        home: Store.instance.hasKey ? const PinPage() : const SetupPage(),
      );
}

Widget _frame(Widget child) => Container(
      decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [K.top, K.bg])),
      child: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: child)))),
    );

/// first run: a new key with a PIN, or the backup from another device
class SetupPage extends StatefulWidget {
  const SetupPage({super.key});
  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  String _pin = '', _first = '';
  bool _busy = false;
  String? _backup;

  Future<void> _done() async {
    if (_first.isEmpty) {
      setState(() {
        _first = _pin;
        _pin = '';
      });
      return;
    }
    if (_pin != _first) {
      toast(context, 'الرقمان غير متطابقين، أعد المحاولة.', bad: true);
      setState(() {
        _pin = '';
        _first = '';
      });
      return;
    }
    setState(() => _busy = true);
    await Store.instance.createKey(_pin);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const HomePage(firstRun: true)));
  }

  Future<void> _restore() async {
    final f = await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'نسخة احتياطية', extensions: ['json', 'ccbak'])]);
    if (f == null) return;
    setState(() => _backup = null);
    final text = await f.readAsString();
    setState(() {
      _backup = text;
      _pin = '';
    });
  }

  Future<void> _restoreWithPin() async {
    setState(() => _busy = true);
    final err = await Store.instance.restore(_backup!, _pin);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      toast(context, err, bad: true);
      setState(() => _pin = '');
      return;
    }
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const HomePage()));
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: _frame(Column(children: [
            const Icon(Icons.key_rounded, size: 60, color: K.gold),
            const SizedBox(height: 10),
            const Text('مولّد أكواد التفعيل', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text(
                _backup != null
                    ? 'أدخل الرقم السري الذي كانت عليه النسخة الاحتياطية.'
                    : _first.isEmpty
                        ? 'أول تشغيل: اختر رقمًا سريًا (4 إلى 8 أرقام). يُقفَل به مفتاح التوقيع، ولن يعمل المولّد بدونه.'
                        : 'أعد إدخال الرقم السري للتأكيد.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: K.text2, height: 1.6)),
            const SizedBox(height: 20),
            if (_busy)
              const Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator())
            else
              PinPad(value: _pin, onChanged: (v) => setState(() => _pin = v), onDone: _backup != null ? _restoreWithPin : _done),
            const SizedBox(height: 20),
            if (_backup == null && !_busy)
              TextButton.icon(onPressed: _restore, icon: const Icon(Icons.restore_rounded), label: const Text('لدي نسخة احتياطية من جهاز آخر')),
            if (_backup != null && !_busy) TextButton(onPressed: () => setState(() => _backup = null), child: const Text('إلغاء الاستعادة')),
          ])),
        ),
      );
}

/// every start: the PIN opens the key
class PinPage extends StatefulWidget {
  const PinPage({super.key});
  @override
  State<PinPage> createState() => _PinPageState();
}

class _PinPageState extends State<PinPage> {
  String _pin = '';
  bool _busy = false, _bio = false;
  int _wrong = 0;

  @override
  void initState() {
    super.initState();
    _startBio();
  }

  Future<void> _startBio() async {
    final on = await Bio.enabled() && await Bio.available();
    if (!mounted || !on) return;
    setState(() => _bio = true);
    await _useBio();
  }

  Future<void> _useBio() async {
    final pin = await Bio.unlock();
    if (pin == null || !mounted) return;
    _pin = pin;
    await _done(fromBio: true);
  }

  Future<void> _done({bool fromBio = false}) async {
    setState(() => _busy = true);
    final ok = await Store.instance.unlock(_pin);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const HomePage()));
      return;
    }
    if (fromBio) {
      // the PIN kept for the fingerprint no longer opens the key (changed elsewhere)
      await Bio.disable();
      setState(() {
        _busy = false;
        _bio = false;
        _pin = '';
      });
      if (mounted) toast(context, 'أدخل الرقم السري، ثم فعّل البصمة من جديد من الإعدادات.', bad: true);
      return;
    }
    _wrong++;
    setState(() {
      _busy = false;
      _pin = '';
    });
    toast(context, 'الرقم السري غير صحيح', bad: true);
    if (_wrong >= 5) {
      setState(() => _busy = true);
      await Future<void>.delayed(Duration(seconds: 5 * (_wrong - 4)));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: _frame(Column(children: [
            const Icon(Icons.lock_rounded, size: 56, color: K.gold),
            const SizedBox(height: 10),
            const Text('مولّد الأكواد', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
            const SizedBox(height: 6),
            Text(_bio ? 'استخدم البصمة أو أدخل الرقم السري' : 'أدخل الرقم السري', style: const TextStyle(color: K.text2)),
            const SizedBox(height: 20),
            if (_busy) const Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator()) else PinPad(value: _pin, onChanged: (v) => setState(() => _pin = v), onDone: _done),
            if (_bio && !_busy) ...[
              const SizedBox(height: 14),
              FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14)),
                  onPressed: _useBio,
                  icon: const Icon(Icons.fingerprint_rounded, size: 30),
                  label: const Text('الدخول بالبصمة', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            ],
          ])),
        ),
      );
}

class HomePage extends StatefulWidget {
  final bool firstRun;
  const HomePage({super.key, this.firstRun = false});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;
  final _issueKey = GlobalKey<IssuePageState>();

  @override
  void initState() {
    super.initState();
    if (widget.firstRun) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        setState(() => _tab = 3);
        showPublicKeyHelp(context);
      });
    }
  }

  /// opens the issue tab prefilled (renew / extend trial from a subscriber)
  void issueFor(Subscriber s, {required bool trial}) {
    setState(() => _tab = 1);
    WidgetsBinding.instance.addPostFrameCallback((_) => _issueKey.currentState?.prefill(s, trial: trial));
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      DashboardPage(onOpen: (f) => setState(() => _tab = 2), onIssue: () => setState(() => _tab = 1)),
      IssuePage(key: _issueKey, onIssued: () => setState(() {})),
      SubscribersPage(onIssue: issueFor),
      SettingsPage(onChanged: () => setState(() {})),
    ];
    const dest = [
      (Icons.dashboard_rounded, 'اللوحة'),
      (Icons.add_card_rounded, 'إصدار كود'),
      (Icons.people_alt_rounded, 'المشتركون'),
      (Icons.settings_rounded, 'الإعدادات'),
    ];
    final wide = MediaQuery.sizeOf(context).width > 900;
    final body = IndexedStack(index: _tab, children: pages);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [K.top, K.bg])),
          child: SafeArea(
            child: wide
                ? Row(children: [
                    NavigationRail(
                      backgroundColor: Colors.transparent,
                      selectedIndex: _tab,
                      labelType: NavigationRailLabelType.all,
                      leading: const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Icon(Icons.key_rounded, color: K.gold, size: 32)),
                      onDestinationSelected: (i) => setState(() => _tab = i),
                      destinations: [for (final (ic, l) in dest) NavigationRailDestination(icon: Icon(ic), label: Text(l))],
                    ),
                    const VerticalDivider(width: 1, color: K.line),
                    Expanded(child: body),
                  ])
                : body,
          ),
        ),
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: _tab,
                onDestinationSelected: (i) => setState(() => _tab = i),
                destinations: [for (final (ic, l) in dest) NavigationDestination(icon: Icon(ic), label: l)],
              ),
      ),
    );
  }
}
