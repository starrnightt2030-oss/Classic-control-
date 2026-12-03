// The lock screen: ask for the free trial on WhatsApp, pay for a plan, paste the code.
// LicenseGate puts it over the whole app while there is no valid code.
import 'package:cc_license/cc_license.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_info.dart';
import '../ui/theme.dart';
import 'license_service.dart';
import 'native.dart';

/// wraps the app (MaterialApp.builder): the app while the licence is valid, the lock
/// screen otherwise; a reminder bar in the last days of a code
class LicenseGate extends StatefulWidget {
  final Widget child;
  const LicenseGate({super.key, required this.child});

  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate> {
  final lic = LicenseService.instance;
  bool _renew = false, _hideBar = false;

  /// the trial notice: once each time the app starts
  bool _notice = true;

  @override
  void initState() {
    super.initState();
    lic.addListener(_changed);
  }

  @override
  void dispose() {
    lic.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  @override
  Widget build(BuildContext context) {
    if (!lic.enabled) return widget.child;
    final locked = !lic.ready || !lic.open;
    final left = lic.daysLeft;
    final showNotice = !locked && !_renew && _notice && lic.state == LicenseState.trial;
    final showBar = !locked && !showNotice && !_hideBar && left != null && left <= 3;
    return Stack(children: [
      Offstage(offstage: locked, child: TickerMode(enabled: !locked && !_renew && !showNotice, child: widget.child)),
      if (showBar)
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: SafeArea(
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Material(
                color: CC.goldBg,
                child: InkWell(
                  onTap: () => setState(() => _renew = true),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                    child: Row(children: [
                      const Icon(Icons.timer_outlined, color: CC.gold, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(
                              '${lic.code!.trial ? 'الفترة المجانية' : 'اشتراكك'}: ${left <= 0 ? 'ينتهي اليوم' : 'يتبقى $left ${left == 1 ? 'يوم' : 'أيام'}'} — اضغط للتجديد',
                              style: const TextStyle(color: CC.gold, fontSize: 13, fontWeight: FontWeight.w700))),
                      IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() => _hideBar = true),
                          icon: const Icon(Icons.close_rounded, size: 18, color: CC.gold)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      if (showNotice)
        Positioned.fill(
          child: Overlay(initialEntries: [
            OverlayEntry(
                builder: (_) => TrialNotice(
                      onContinue: () => setState(() => _notice = false),
                      onSubscribe: () => setState(() {
                        _notice = false;
                        _renew = true;
                      }),
                    )),
          ]),
        ),
      if (locked || _renew)
        Positioned.fill(
          // its own overlay: the lock screen sits above the app's navigator
          child: Overlay(initialEntries: [
            OverlayEntry(
                builder: (_) => LockPage(
                    onClose: locked ? null : () => setState(() => _renew = false))),
          ]),
        ),
    ]);
  }
}

/// shown each time the app starts during the free trial: days left, how to subscribe
class TrialNotice extends StatelessWidget {
  final VoidCallback onContinue, onSubscribe;
  const TrialNotice({super.key, required this.onContinue, required this.onSubscribe});

  @override
  Widget build(BuildContext context) {
    final lic = LicenseService.instance;
    final cfg = lic.config;
    final left = lic.daysLeft ?? 0;
    final days = left <= 0 ? 'تنتهي اليوم' : 'يتبقى منها $left ${left == 1 ? 'يوم' : (left == 2 ? 'يومان' : (left <= 10 ? 'أيام' : 'يومًا'))}';
    final until = lic.code?.expiry;
    String money(num v) => '${v % 1 == 0 ? v.toInt() : v} ${cfg.currency}';
    final wa = cfg.whatsapp.replaceAll(RegExp(r'\D'), '');
    Widget line(IconData icon, String label, String value) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            Icon(icon, size: 18, color: CC.accentSoft),
            const SizedBox(width: 8),
            Text('$label: ', style: const TextStyle(color: CC.text2)),
            Expanded(
                child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(value, textAlign: TextAlign.right, style: const TextStyle(fontFamily: CC.mono, fontWeight: FontWeight.w800)))),
            IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'نسخ',
                onPressed: () => Clipboard.setData(ClipboardData(text: value)),
                icon: const Icon(Icons.copy_rounded, size: 18)),
          ]),
        );
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0xCC03060F),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Glass(
                  radius: 24,
                  tint: const Color(0xF20C1530),
                  padding: const EdgeInsets.all(20),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const Icon(Icons.card_giftcard_rounded, size: 52, color: CC.gold),
                    const SizedBox(height: 8),
                    const Text('أنت تستخدم النسخة التجريبية المجانية', textAlign: TextAlign.center, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(days, textAlign: TextAlign.center, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: CC.gold)),
                    if (until != null)
                      Text('حتى ${until.toLocal().year}/${until.toLocal().month}/${until.toLocal().day}', textAlign: TextAlign.center, style: const TextStyle(color: CC.muted)),
                    const SizedBox(height: 8),
                    const Text('كل المميزات مفتوحة لك طوال الفترة التجريبية. ولمتابعة الاستخدام بعدها اطلب نسختك الكاملة:',
                        textAlign: TextAlign.center, style: TextStyle(color: CC.text2, height: 1.6)),
                    const Divider(height: 24, color: CC.line),
                    if (cfg.prices.isNotEmpty) ...[
                      Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                        for (final p in Plan.paid)
                          if (cfg.prices[p] != null)
                            Chip(label: Text('${p.nameAr}: ${money(cfg.prices[p]!)}'), backgroundColor: CC.surface2, side: const BorderSide(color: CC.line2)),
                      ]),
                      const SizedBox(height: 10),
                    ],
                    if (wa.isNotEmpty) line(Icons.chat_rounded, 'واتساب', cfg.whatsapp),
                    if (cfg.instapay.isNotEmpty) line(Icons.account_balance_rounded, 'إنستا باي', cfg.instapay),
                    for (final w in cfg.wallets) line(Icons.account_balance_wallet_rounded, w.name, w.number),
                    if (cfg.note.isNotEmpty) Text(cfg.note, textAlign: TextAlign.center, style: const TextStyle(color: CC.text2, height: 1.5)),
                    const SizedBox(height: 14),
                    Row(children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1FA463), padding: const EdgeInsets.symmetric(vertical: 13)),
                          onPressed: wa.isEmpty
                              ? onSubscribe
                              : () => Native.openUrl(lic.whatsappUrl('السلام عليكم، أريد الاشتراك في النسخة الكاملة من تطبيق ${AppInfo.brandEn}.\nرقم الجهاز: ${lic.deviceText}')),
                          icon: const Icon(Icons.chat_rounded),
                          label: const Text('اطلب النسخة الكاملة', style: TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 13)),
                          onPressed: onSubscribe,
                          icon: const Icon(Icons.vpn_key_rounded),
                          label: const Text('لدي كود تفعيل'),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 6),
                    TextButton(onPressed: onContinue, child: const Text('متابعة التجربة', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                    Text('رقم جهازك: ${lic.deviceText}', textAlign: TextAlign.center, style: const TextStyle(color: CC.muted, fontSize: 12)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class LockPage extends StatefulWidget {
  /// null while the app is locked (nothing to go back to)
  final VoidCallback? onClose;
  const LockPage({super.key, this.onClose});

  @override
  State<LockPage> createState() => _LockPageState();
}

class _LockPageState extends State<LockPage> with WidgetsBindingObserver {
  final lic = LicenseService.instance;
  final _code = TextEditingController();
  final _name = TextEditingController();
  Plan _plan = Plan.y1;
  String? _msg;
  bool _ok = false, _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    lic.addListener(_changed);
    _fromClipboard();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    lic.removeListener(_changed);
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // back from WhatsApp with the code copied: put it in the field
    if (s == AppLifecycleState.resumed) _fromClipboard();
  }

  Future<void> _fromClipboard() async {
    try {
      final d = await Clipboard.getData(Clipboard.kTextPlain);
      final t = d?.text ?? '';
      final m = RegExp(r'CC1-[A-Za-z0-9_\-]{100,120}').firstMatch(t.replaceAll(RegExp(r'\s'), ''));
      if (m != null && _code.text.trim() != m.group(0)) setState(() => _code.text = m.group(0)!);
    } catch (_) {}
  }

  Future<void> _activate() async {
    setState(() => _busy = true);
    final err = await lic.activate(_code.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = err == null;
      _msg = err ?? 'تم التفعيل بنجاح. شكرًا لك!';
    });
    if (err == null && widget.onClose != null) widget.onClose!();
  }

  void _copy(String t, String what) {
    Clipboard.setData(ClipboardData(text: t));
    setState(() {
      _ok = true;
      _msg = 'تم نسخ $what';
    });
  }

  Future<void> _wa(String text) async {
    if (lic.config.whatsapp.replaceAll(RegExp(r'\D'), '').isEmpty) {
      setState(() {
        _ok = false;
        _msg = 'رقم التواصل لم يُحمَّل بعد. اتصل بالإنترنت ثم أعد المحاولة.';
      });
      await lic.refreshConfig();
      return;
    }
    final ok = await Native.openUrl(lic.whatsappUrl(text));
    if (!ok && mounted) {
      _copy(text, 'نص الرسالة: أرسله إلى ${lic.config.whatsapp} على واتساب');
    }
  }

  String get _nameLine => _name.text.trim().isEmpty ? '' : '\nالاسم: ${_name.text.trim()}';

  @override
  Widget build(BuildContext context) {
    final s = lic.state;
    final cfg = lic.config;
    final paidView = widget.onClose != null || s == LicenseState.trialEnded || s == LicenseState.expired || s == LicenseState.trial || s == LicenseState.active;
    final (IconData icon, Color col, String title, String sub) = switch (s) {
      LicenseState.none when !lic.ready => (Icons.hourglass_top_rounded, CC.amber, 'جارٍ التحقق…', ''),
      LicenseState.none => (Icons.waving_hand_rounded, CC.amber, 'مرحبًا بك في ${AppInfo.brandEn}',
          'لتشغيل التطبيق احصل على التجربة المجانية (${LicenseService.trialMaxDays} أيام) بضغطة واحدة، أو اطلب الكود عبر واتساب ثم الصقه بالأسفل. الكود يعمل على هذا الجهاز فقط.'),
      LicenseState.trialEnded => (Icons.lock_clock_rounded, CC.gold, 'انتهت الفترة المجانية',
          'نتمنى أن يكون التطبيق قد أفادك. لمتابعة الاستخدام اختر الاشتراك المناسب، وحوّل المبلغ، ثم أرسل صورة التحويل على واتساب ليصلك كود التفعيل.'),
      LicenseState.expired => (Icons.lock_rounded, CC.gold, 'انتهى اشتراكك', 'جدّد اشتراكك لتعود إلى كل المحتوى. حوّل المبلغ وأرسل صورة التحويل على واتساب ليصلك كود التجديد.'),
      LicenseState.clock => (Icons.schedule_rounded, CC.red, 'تاريخ الجهاز غير صحيح',
          'يبدو أن تاريخ الجهاز أو وقته قد أُعيد إلى الوراء. اضبط التاريخ والوقت على «تلقائي» ثم اضغط «إعادة الفحص».'),
      _ => (Icons.workspace_premium_rounded, CC.green, 'تجديد الاشتراك', 'اختر مدة التجديد، وحوّل المبلغ، ثم أرسل صورة التحويل على واتساب.'),
    };
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: CC.bg,
        body: Container(
          decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [CC.bgTop, CC.bg])),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (widget.onClose != null)
                      Align(alignment: AlignmentDirectional.centerEnd, child: IconButton(onPressed: widget.onClose, icon: const Icon(Icons.close_rounded))),
                    Icon(icon, size: 56, color: col),
                    const SizedBox(height: 10),
                    Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: CC.text)),
                    if (sub.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(sub, textAlign: TextAlign.center, style: const TextStyle(color: CC.text2, height: 1.6)),
                    ],
                    const SizedBox(height: 18),
                    if (!lic.ready)
                      const Center(child: CircularProgressIndicator())
                    else ...[
                      _deviceBox(),
                      const SizedBox(height: 14),
                      if (s == LicenseState.clock)
                        FilledButton.icon(onPressed: lic.check, icon: const Icon(Icons.refresh_rounded), label: const Text('إعادة الفحص'))
                      else if (!paidView)
                        _trialBox()
                      else
                        _payBox(cfg),
                      const SizedBox(height: 14),
                      _codeBox(),
                      if (_msg != null) ...[
                        const SizedBox(height: 10),
                        Text(_msg!, textAlign: TextAlign.center, style: TextStyle(color: _ok ? CC.green : CC.red, fontWeight: FontWeight.w700, height: 1.5)),
                      ],
                    ],
                    const SizedBox(height: 18),
                    Text('${AppInfo.brandEn} · ${AppInfo.brandAr}', textAlign: TextAlign.center, style: const TextStyle(color: CC.muted, fontSize: 12)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _deviceBox() => Glass(
        radius: 18,
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(children: [
          const Icon(Icons.smartphone_rounded, color: CC.accentSoft),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('رقم جهازك', style: TextStyle(color: CC.muted, fontSize: 12)),
              Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(lic.deviceText, style: const TextStyle(fontFamily: CC.mono, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 2, color: CC.text))),
            ]),
          ),
          IconButton(tooltip: 'نسخ', onPressed: () => _copy(lic.deviceText, 'رقم الجهاز'), icon: const Icon(Icons.copy_rounded)),
        ]),
      );

  Future<void> _getTrial() async {
    setState(() {
      _busy = true;
      _msg = null;
    });
    final err = await lic.requestTrial();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = err == null;
      _msg = err ?? 'تم تفعيل التجربة المجانية لمدة ${LicenseService.trialMaxDays} أيام.';
    });
    if (err == null && widget.onClose != null) widget.onClose!();
  }

  Widget _trialBox() => Glass(
        radius: 18,
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: CC.gold, foregroundColor: const Color(0xFF1C0E00), padding: const EdgeInsets.symmetric(vertical: 14)),
            onPressed: _busy ? null : _getTrial,
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4))
                : const Icon(Icons.bolt_rounded),
            label: const Text('احصل على تجربة مجانية ${LicenseService.trialMaxDays} أيام الآن', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 6),
          const Text('يتطلب اتصالًا بالإنترنت مرة واحدة. تجربة واحدة لكل جهاز.', textAlign: TextAlign.center, style: TextStyle(color: CC.muted, fontSize: 12)),
          const SizedBox(height: 12),
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'اسمك (اختياري)', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF1FA463), padding: const EdgeInsets.symmetric(vertical: 12)),
            onPressed: () => _wa('السلام عليكم، أريد كود التجربة المجانية لتطبيق ${AppInfo.brandEn}.\nرقم الجهاز: ${lic.deviceText}$_nameLine'),
            icon: const Icon(Icons.chat_rounded),
            label: const Text('أو اطلب الكود عبر واتساب', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ]),
      );

  Widget _payBox(LicenseConfig cfg) {
    final price = cfg.prices[_plan];
    String money(num? v) => v == null ? '—' : '${v % 1 == 0 ? v.toInt() : v} ${cfg.currency}';
    return Glass(
      radius: 18,
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('اختر الاشتراك', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final p in Plan.paid)
            if (cfg.prices.isEmpty || cfg.prices.containsKey(p))
              ChoiceChip(
                selected: _plan == p,
                onSelected: (_) => setState(() => _plan = p),
                label: Text('${p.nameAr} · ${money(cfg.prices[p])}'),
              ),
        ]),
        const SizedBox(height: 14),
        Text('المبلغ المطلوب: ${money(price)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: CC.gold)),
        const SizedBox(height: 10),
        if (cfg.instapay.isNotEmpty) _payLine(Icons.account_balance_rounded, 'إنستا باي', cfg.instapay),
        for (final w in cfg.wallets) _payLine(Icons.account_balance_wallet_rounded, w.name, w.number),
        if (cfg.instapay.isEmpty && cfg.wallets.isEmpty)
          const Text('بيانات الدفع لم تُحمَّل بعد. اتصل بالإنترنت أو راسلنا على واتساب.', style: TextStyle(color: CC.muted)),
        if (cfg.note.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(cfg.note, style: const TextStyle(color: CC.text2, height: 1.5)),
        ],
        const SizedBox(height: 12),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'اسمك (اختياري)', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1FA463), padding: const EdgeInsets.symmetric(vertical: 14)),
          onPressed: () => _wa('السلام عليكم، حوّلت مبلغ ${money(price)} لاشتراك ${_plan.nameAr} في تطبيق ${AppInfo.brandEn}.\n'
              'رقم الجهاز: ${lic.deviceText}$_nameLine\n(أرفقت صورة التحويل)'),
          icon: const Icon(Icons.chat_rounded),
          label: const Text('أرسلت المبلغ — أرسل الصورة على واتساب', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
        const SizedBox(height: 6),
        const Text('بعد إرسال صورة التحويل يصلك كود التفعيل على واتساب. انسخه وارجع إلى التطبيق.', textAlign: TextAlign.center, style: TextStyle(color: CC.muted, fontSize: 12.5)),
      ]),
    );
  }

  Widget _payLine(IconData icon, String name, String number) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          Icon(icon, size: 20, color: CC.accentSoft),
          const SizedBox(width: 8),
          Text('$name: ', style: const TextStyle(color: CC.text2)),
          Expanded(
              child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(number, textAlign: TextAlign.right, style: const TextStyle(fontFamily: CC.mono, fontWeight: FontWeight.w800, fontSize: 16)))),
          IconButton(visualDensity: VisualDensity.compact, tooltip: 'نسخ', onPressed: () => _copy(number, 'رقم $name'), icon: const Icon(Icons.copy_rounded, size: 20)),
        ]),
      );

  Widget _codeBox() => Glass(
        radius: 18,
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('كود التفعيل', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 8),
          Directionality(
            textDirection: TextDirection.ltr,
            child: TextField(
              controller: _code,
              minLines: 2,
              maxLines: 4,
              style: const TextStyle(fontFamily: CC.mono, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'CC1-…',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: 'لصق',
                  icon: const Icon(Icons.content_paste_rounded),
                  onPressed: () async {
                    final d = await Clipboard.getData(Clipboard.kTextPlain);
                    if (d?.text != null) setState(() => _code.text = d!.text!.trim());
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: _busy ? null : _activate,
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
            child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('تفعيل', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ]),
      );
}
