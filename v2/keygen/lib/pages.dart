// The dashboard, the subscribers list and the settings of the key generator.
import 'dart:convert';
import 'dart:io';

import 'package:cc_license/cc_license.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'bio.dart';
import 'net.dart';
import 'store.dart';
import 'widgets.dart';

String money(num v, String cur) => '${v % 1 == 0 ? v.toInt() : v.toStringAsFixed(2)} $cur';

String leftText(Subscriber s, DateTime now) {
  final d = s.daysLeft(now);
  if (d == null) return 'مدى الحياة';
  if (d <= 0) return 'انتهى ${ymd(s.current.expiry!)}';
  return 'يتبقى $d ${d <= 10 ? 'أيام' : 'يومًا'}';
}

Color statusColor(SubStatus s) => switch (s) { SubStatus.active => K.green, SubStatus.expiring => K.orange, SubStatus.trial => K.blue, SubStatus.expired => K.red };
String statusName(SubStatus s) => switch (s) { SubStatus.active => 'ساري', SubStatus.expiring => 'ينتهي قريبًا', SubStatus.trial => 'تجربة', SubStatus.expired => 'منتهٍ' };

// ------------------------------------------------------------------ dashboard
class DashboardPage extends StatelessWidget {
  final ValueChanged<SubStatus?> onOpen;
  final VoidCallback onIssue;
  const DashboardPage({super.key, required this.onOpen, required this.onIssue});

  @override
  Widget build(BuildContext context) {
    final st = Store.instance;
    final now = DateTime.now();
    final subs = st.subscribers();
    int count(SubStatus s) => subs.where((x) => x.status(now) == s).length;
    final month = st.issues.where((i) => i.issued.toLocal().year == now.year && i.issued.toLocal().month == now.month).fold<num>(0, (a, i) => a + i.amount);
    final total = st.issues.fold<num>(0, (a, i) => a + i.amount);
    final soon = subs.where((s) => s.status(now) == SubStatus.expiring || (s.status(now) == SubStatus.trial && (s.daysLeft(now) ?? 99) <= 2)).toList()
      ..sort((a, b) => (a.daysLeft(now) ?? 9999).compareTo(b.daysLeft(now) ?? 9999));
    final cur = st.settings.currency;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        const Expanded(child: Text('لوحة الاشتراكات', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900))),
        FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: K.gold, foregroundColor: Colors.black), onPressed: onIssue, icon: const Icon(Icons.add_rounded), label: const Text('كود جديد')),
      ]),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth > 700 ? 4 : 2;
        final w = (c.maxWidth - (cols - 1) * 10) / cols;
        final cards = [
          StatCard(label: 'اشتراكات سارية', value: '${count(SubStatus.active) + count(SubStatus.expiring)}', icon: Icons.verified_rounded, color: K.green, onTap: () => onOpen(SubStatus.active)),
          StatCard(label: 'تنتهي خلال 7 أيام', value: '${count(SubStatus.expiring)}', icon: Icons.timer_rounded, color: K.orange, onTap: () => onOpen(SubStatus.expiring)),
          StatCard(label: 'تجارب جارية', value: '${count(SubStatus.trial)}', icon: Icons.science_rounded, color: K.blue, onTap: () => onOpen(SubStatus.trial)),
          StatCard(label: 'منتهية', value: '${count(SubStatus.expired)}', icon: Icons.block_rounded, color: K.red, onTap: () => onOpen(SubStatus.expired)),
          StatCard(label: 'دخل هذا الشهر', value: money(month, cur), icon: Icons.payments_rounded, color: K.gold),
          StatCard(label: 'إجمالي الدخل', value: money(total, cur), icon: Icons.account_balance_rounded, color: K.gold),
          StatCard(label: 'كل الأجهزة', value: '${subs.length}', icon: Icons.devices_rounded, color: K.text2),
          StatCard(label: 'أكواد صادرة', value: '${st.issues.length}', icon: Icons.vpn_key_rounded, color: K.text2),
        ];
        return Wrap(spacing: 10, runSpacing: 10, children: [for (final x in cards) SizedBox(width: w, child: x)]);
      }),
      const SizedBox(height: 16),
      Section(title: 'تحتاج متابعة', icon: Icons.notifications_active_rounded, children: [
        if (soon.isEmpty) const Text('لا توجد اشتراكات أو تجارب تنتهي قريبًا.', style: TextStyle(color: K.muted)),
        for (final s in soon.take(12))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(backgroundColor: statusColor(s.status(now)).withValues(alpha: 0.15), child: Icon(Icons.person_rounded, color: statusColor(s.status(now)))),
            title: Text(s.name.isEmpty ? s.device : s.name),
            subtitle: Text('${s.current.plan.nameAr} · ${leftText(s, now)}'),
            trailing: s.phone.isEmpty
                ? null
                : IconButton(
                    tooltip: 'تذكير على واتساب',
                    icon: const Icon(Icons.chat_rounded, color: K.wa),
                    onPressed: () => Net.openUrl('https://wa.me/${waNumber(s.phone)}?text=${Uri.encodeComponent(remindText(s, now))}')),
          ),
      ]),
    ]);
  }
}

String remindText(Subscriber s, DateTime now) {
  final d = s.daysLeft(now) ?? 0;
  final what = s.current.trial ? 'الفترة المجانية' : 'اشتراكك';
  return 'أهلًا ${s.name}، نذكّرك أن $what في تطبيق Control Academy ${d <= 0 ? 'قد انتهى' : 'ينتهي خلال $d ${d <= 10 ? 'أيام' : 'يومًا'}'}. للتجديد حوّل قيمة الاشتراك وأرسل صورة التحويل هنا.';
}

// ------------------------------------------------------------------ subscribers
class SubscribersPage extends StatefulWidget {
  final void Function(Subscriber s, {required bool trial}) onIssue;
  const SubscribersPage({super.key, required this.onIssue});
  @override
  State<SubscribersPage> createState() => _SubscribersPageState();
}

class _SubscribersPageState extends State<SubscribersPage> {
  SubStatus? _filter;
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final q = _q.trim().toLowerCase();
    final all = Store.instance.subscribers();
    final list = all.where((s) {
      if (_filter != null && s.status(now) != _filter && !(_filter == SubStatus.active && s.status(now) == SubStatus.expiring)) return false;
      if (q.isEmpty) return true;
      return s.name.toLowerCase().contains(q) || s.phone.contains(q) || s.device.toLowerCase().contains(q.replaceAll(' ', ''));
    }).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('المشتركون', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: 10),
          TextField(onChanged: (v) => setState(() => _q = v), decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'بحث بالاسم أو الهاتف أو رقم الجهاز')),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final (f, label) in [(null, 'الكل'), (SubStatus.active, 'سارية'), (SubStatus.expiring, 'تنتهي قريبًا'), (SubStatus.trial, 'تجارب'), (SubStatus.expired, 'منتهية')])
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: ChoiceChip(
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
                      label: Text('$label (${f == null ? all.length : all.where((s) => s.status(now) == f || (f == SubStatus.active && s.status(now) == SubStatus.expiring)).length})')),
                ),
            ]),
          ),
        ]),
      ),
      Expanded(
        child: list.isEmpty
            ? const Center(child: Text('لا يوجد مشتركون هنا بعد.', style: TextStyle(color: K.muted)))
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                itemCount: list.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) => _tile(list[i], now),
              ),
      ),
    ]);
  }

  Widget _tile(Subscriber s, DateTime now) {
    final st = s.status(now);
    final c = statusColor(st);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _details(s),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Container(width: 5, height: 48, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.name.isEmpty ? 'بلا اسم' : s.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 2),
                Text('${s.device}${s.phone.isEmpty ? '' : ' · ${s.phone}'}', style: const TextStyle(color: K.muted, fontSize: 12.5), textDirection: TextDirection.ltr),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: c.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(20)),
                child: Text('${statusName(st)} · ${s.current.plan.nameAr}', style: TextStyle(color: c, fontWeight: FontWeight.w700, fontSize: 12)),
              ),
              const SizedBox(height: 4),
              Text(leftText(s, now), style: const TextStyle(color: K.text2, fontSize: 12.5)),
            ]),
          ]),
        ),
      ),
    );
  }

  Future<void> _details(Subscriber s) async {
    final now = DateTime.now();
    final name = TextEditingController(text: s.name), phone = TextEditingController(text: s.phone);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: K.card,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(s.device, textAlign: TextAlign.center, style: const TextStyle(fontFamily: K.mono, fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: 2)),
              Text('${statusName(s.status(now))} · ${s.current.plan.nameAr} · ${leftText(s, now)} · دفع ${money(s.paid, Store.instance.settings.currency)}',
                  textAlign: TextAlign.center, style: TextStyle(color: statusColor(s.status(now)))),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: TextField(controller: name, decoration: const InputDecoration(labelText: 'الاسم'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: phone, textDirection: TextDirection.ltr, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'واتساب'))),
                IconButton(
                    tooltip: 'حفظ',
                    icon: const Icon(Icons.save_rounded),
                    onPressed: () async {
                      for (final i in s.issues) {
                        await Store.instance.update(i.copyWith(name: name.text.trim(), phone: phone.text.trim()));
                      }
                      if (ctx.mounted) Navigator.pop(ctx);
                      setState(() {});
                    }),
              ]),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: K.gold, foregroundColor: Colors.black),
                    onPressed: () {
                      Navigator.pop(ctx);
                      widget.onIssue(s, trial: false);
                    },
                    icon: const Icon(Icons.autorenew_rounded),
                    label: const Text('تجديد / ترقية')),
                OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      widget.onIssue(s, trial: true);
                    },
                    icon: const Icon(Icons.more_time_rounded),
                    label: const Text('مدة تجريبية جديدة')),
                if (s.phone.isNotEmpty)
                  OutlinedButton.icon(
                      onPressed: () => Net.openUrl('https://wa.me/${waNumber(s.phone)}?text=${Uri.encodeComponent(remindText(s, now))}'),
                      icon: const Icon(Icons.chat_rounded, color: K.wa),
                      label: const Text('تذكير')),
                OutlinedButton.icon(onPressed: () => copy(ctx, s.current.code, 'الكود الحالي'), icon: const Icon(Icons.copy_rounded), label: const Text('نسخ الكود الحالي')),
                TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: K.red),
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                          context: ctx,
                          builder: (d) => AlertDialog(
                                title: const Text('حذف المشترك؟'),
                                content: const Text('يُحذف من السجل فقط. الكود الذي معه يظل يعمل على جهازه حتى نهاية مدته.'),
                                actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('حذف'))],
                              ));
                      if (ok != true) return;
                      await Store.instance.removeDevice(s.device);
                      if (ctx.mounted) Navigator.pop(ctx);
                      setState(() {});
                    },
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: const Text('حذف')),
              ]),
              const SizedBox(height: 14),
              const Text('سجل الأكواد', style: TextStyle(fontWeight: FontWeight.w800)),
              for (final i in s.issues.reversed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(i.trial ? Icons.science_rounded : Icons.workspace_premium_rounded, color: i.trial ? K.blue : K.gold),
                  title: Text('${i.plan.nameAr}${i.amount > 0 ? ' · ${money(i.amount, Store.instance.settings.currency)}' : ''}'),
                  subtitle: Text('صدر ${ymd(i.issued)} · ${i.expiry == null ? 'مدى الحياة' : 'حتى ${ymd(i.expiry!)}'}${i.note.isEmpty ? '' : ' · ${i.note}'}'),
                  trailing: IconButton(icon: const Icon(Icons.copy_rounded, size: 18), onPressed: () => copy(ctx, i.code, 'الكود')),
                ),
            ]),
          ),
        ),
      ),
    );
    setState(() {});
  }
}

// ------------------------------------------------------------------ settings
Future<void> showPublicKeyHelp(BuildContext context) => showDialog<void>(
      context: context,
      builder: (d) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('خطوة مهمة مرة واحدة'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text(
                  'هذا هو المفتاح العام. ليس سرًا، ويحتاجه التطبيق الأساسي ليتحقق من أكوادك:\n'
                  '1) افتح المستودع على GitHub ← Settings ← Secrets and variables ← Actions.\n'
                  '2) New repository secret باسم LICENSE_PUBKEY والقيمة هي المفتاح التالي.\n'
                  '3) وفي تبويب Variables أضف LICENSE_WHATSAPP برقم واتساب التواصل (مثل 2010xxxxxxxx).\n'
                  'من النسخة التالية يصبح التطبيق مقفولًا حتى يُدخل المستخدم كودًا منك.\n\n'
                  'ولا تنسَ «نسخة احتياطية» من الإعدادات: لو ضاع هذا الجهاز بدونها لن تستطيع إصدار أكواد تعمل مع التطبيق.',
                  style: TextStyle(height: 1.6)),
              const SizedBox(height: 10),
              SelectableText(Store.instance.publicKey, textDirection: TextDirection.ltr, style: const TextStyle(fontFamily: K.mono, color: K.gold)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => copy(d, Store.instance.publicKey, 'المفتاح العام'), child: const Text('نسخ المفتاح')),
            FilledButton(onPressed: () => Navigator.pop(d), child: const Text('تم')),
          ],
        ),
      ),
    );

class SettingsPage extends StatefulWidget {
  final VoidCallback onChanged;
  const SettingsPage({super.key, required this.onChanged});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final st = Store.instance;
  late final _wa = TextEditingController(text: st.settings.whatsapp);
  late final _insta = TextEditingController(text: st.settings.instapay);
  late final _cur = TextEditingController(text: st.settings.currency);
  late final _note = TextEditingController(text: st.settings.note);
  late final _token = TextEditingController(text: st.settings.githubToken);
  late final _repo = TextEditingController(text: st.settings.repo);
  late final _trial = TextEditingController(text: '${st.settings.trialDays}');
  late final _prices = {for (final p in Plan.paid) p: TextEditingController(text: '${st.settings.prices[p] ?? ''}')};
  late final List<(TextEditingController, TextEditingController)> _wallets = [
    for (final w in st.settings.wallets) (TextEditingController(text: w.name), TextEditingController(text: w.number))
  ];
  bool _busy = false, _bioCan = false, _bioOn = false;

  @override
  void initState() {
    super.initState();
    () async {
      final can = await Bio.available(), on = await Bio.enabled();
      if (mounted) {
        setState(() {
          _bioCan = can;
          _bioOn = on;
        });
      }
    }();
  }

  Future<void> _toggleBio(bool on) async {
    if (!on) {
      await Bio.disable();
      setState(() => _bioOn = false);
      return;
    }
    String pin = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('أدخل الرقم السري لتفعيل البصمة'),
            content: PinPad(
              value: pin,
              onChanged: (v) => set(() => pin = v),
              onDone: () async {
                final good = await LicenseSigner.unseal(st.sealed!, pin) != null;
                if (d.mounted) Navigator.pop(d, good);
              },
            ),
          ),
        ),
      ),
    );
    if (ok != true) {
      if (ok == false && mounted) toast(context, 'الرقم السري غير صحيح', bad: true);
      return;
    }
    await Bio.enable(pin);
    final back = await Bio.unlock();
    if (back != pin) {
      await Bio.disable();
      if (mounted) toast(context, 'لم يتم التحقق بالبصمة، لم تُفعَّل.', bad: true);
      return;
    }
    if (mounted) {
      setState(() => _bioOn = true);
      toast(context, 'تم تفعيل الدخول بالبصمة');
    }
  }

  Future<void> _save({bool quiet = false}) async {
    final s = st.settings;
    s.whatsapp = waNumber(_wa.text);
    _wa.text = s.whatsapp;
    s.instapay = _insta.text.trim();
    s.currency = _cur.text.trim().isEmpty ? 'جنيه' : _cur.text.trim();
    s.note = _note.text.trim();
    s.githubToken = _token.text.trim();
    s.repo = _repo.text.trim();
    s.trialDays = (int.tryParse(_trial.text) ?? 3).clamp(1, 90);
    s.prices = {
      for (final e in _prices.entries)
        if (num.tryParse(e.value.text) != null) e.key: num.parse(e.value.text)
    };
    s.wallets = [
      for (final (n, v) in _wallets)
        if (v.text.trim().isNotEmpty) Wallet(n.text.trim().isEmpty ? 'محفظة' : n.text.trim(), v.text.trim())
    ];
    await st.save();
    widget.onChanged();
    if (!quiet && mounted) toast(context, 'تم الحفظ');
  }

  Future<void> _publish() async {
    await _save(quiet: true);
    if (st.settings.whatsapp.isEmpty) {
      if (mounted) toast(context, 'أدخل رقم واتساب التواصل أولًا', bad: true);
      return;
    }
    setState(() => _busy = true);
    final text = await st.settings.config().sign(st.signer!);
    final err = await Net.publishConfig(repo: st.settings.repo, token: st.settings.githubToken, fileText: text);
    if (!mounted) return;
    setState(() => _busy = false);
    toast(context, err ?? 'تم النشر. سيأخذ التطبيق الأسعار والأرقام الجديدة عند اتصاله بالإنترنت.', bad: err != null);
  }

  Future<void> _shareFile(String name, String text, String mime) async {
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}${Platform.pathSeparator}$name');
    await f.writeAsBytes(utf8.encode(text));
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final loc = await getSaveLocation(suggestedName: name);
      if (loc == null) return;
      await f.copy(loc.path);
      if (mounted) toast(context, 'تم الحفظ في ${loc.path}');
    } else {
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: mime)], text: name));
    }
  }

  Future<void> _changePin() async {
    String old = '', pin = '';
    int step = 0;
    await showDialog<void>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(step == 0 ? 'الرقم السري الحالي' : 'الرقم السري الجديد'),
            content: PinPad(
              value: step == 0 ? old : pin,
              onChanged: (v) => set(() => step == 0 ? old = v : pin = v),
              onDone: () async {
                if (step == 0) {
                  set(() => step = 1);
                  return;
                }
                final ok = await st.changePin(old, pin);
                if (ok && await Bio.enabled()) await Bio.enable(pin);
                if (!d.mounted) return;
                Navigator.pop(d);
                if (mounted) toast(context, ok ? 'تم تغيير الرقم السري. اعمل نسخة احتياطية جديدة.' : 'الرقم السري الحالي غير صحيح', bad: !ok);
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget field(TextEditingController c, String label, {bool ltr = false, TextInputType? type, bool secret = false}) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextField(controller: c, keyboardType: type, obscureText: secret, textDirection: ltr ? TextDirection.ltr : null, decoration: InputDecoration(labelText: label)),
        );
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        const Expanded(child: Text('الإعدادات', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900))),
        FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save_rounded), label: const Text('حفظ')),
      ]),
      const SizedBox(height: 12),
      Section(title: 'الأسعار والتجربة', icon: Icons.sell_rounded, children: [
        Row(children: [
          Expanded(child: field(_trial, 'مدة التجربة الافتراضية (أيام)', type: TextInputType.number)),
          const SizedBox(width: 10),
          Expanded(child: field(_cur, 'العملة')),
        ]),
        Wrap(spacing: 10, children: [
          for (final p in Plan.paid)
            SizedBox(width: 150, child: field(_prices[p]!, 'سعر ${p.nameAr}', type: TextInputType.number)),
        ]),
        field(_note, 'ملاحظة تظهر للعميل تحت بيانات الدفع (اختياري)'),
      ]),
      const SizedBox(height: 12),
      Section(
          title: 'الدفع والتواصل',
          icon: Icons.account_balance_wallet_rounded,
          trailing: TextButton.icon(
              onPressed: () => setState(() => _wallets.add((TextEditingController(text: 'فودافون كاش'), TextEditingController()))),
              icon: const Icon(Icons.add_rounded),
              label: const Text('محفظة')),
          children: [
            field(_wa, 'رقم واتساب التواصل (يظهر في التطبيق)', ltr: true, type: TextInputType.phone),
            field(_insta, 'عنوان أو رقم إنستا باي', ltr: true),
            for (var i = 0; i < _wallets.length; i++)
              Row(children: [
                Expanded(child: field(_wallets[i].$1, 'اسم المحفظة')),
                const SizedBox(width: 8),
                Expanded(child: field(_wallets[i].$2, 'الرقم', ltr: true, type: TextInputType.phone)),
                IconButton(onPressed: () => setState(() => _wallets.removeAt(i)), icon: const Icon(Icons.remove_circle_outline_rounded, color: K.red)),
              ]),
          ]),
      const SizedBox(height: 12),
      Section(title: 'نشر الإعدادات إلى التطبيق', icon: Icons.cloud_upload_rounded, children: [
        const Text(
            'التطبيق يقرأ الأسعار وأرقام الدفع من ملف موقّع على GitHub. اضغط «نشر» بعد أي تغيير. يحتاج مفتاح GitHub (Fine-grained token) على هذا المستودع بصلاحية Contents: Read and write، ويُحفظ على هذا الجهاز فقط.',
            style: TextStyle(color: K.text2, height: 1.5)),
        const SizedBox(height: 10),
        field(_repo, 'المستودع (owner/repo)', ltr: true),
        field(_token, 'GitHub token', ltr: true, secret: true),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
              onPressed: _busy ? null : _publish,
              icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.publish_rounded),
              label: const Text('نشر')),
          OutlinedButton.icon(
              onPressed: () async {
                await _save(quiet: true);
                await _shareFile('license_config.json', await st.settings.config().sign(st.signer!), 'application/json');
              },
              icon: const Icon(Icons.file_download_rounded),
              label: const Text('تصدير الملف (للرفع يدويًا)')),
        ]),
      ]),
      const SizedBox(height: 12),
      Section(title: 'المفتاح والأمان', icon: Icons.shield_rounded, children: [
        Row(children: [
          const Text('المفتاح العام: ', style: TextStyle(color: K.text2)),
          Expanded(child: Text(st.publicKey, textDirection: TextDirection.ltr, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: K.mono, color: K.gold))),
          IconButton(onPressed: () => showPublicKeyHelp(context), icon: const Icon(Icons.help_outline_rounded)),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.tonalIcon(
              onPressed: () => _shareFile('cc_keygen_backup_${ymd(DateTime.now()).replaceAll('/', '-')}.json', st.backupText(), 'application/json'),
              icon: const Icon(Icons.backup_rounded),
              label: const Text('نسخة احتياطية')),
          FilledButton.tonalIcon(
              onPressed: () => _shareFile('subscribers_${ymd(DateTime.now()).replaceAll('/', '-')}.csv', st.csv(), 'text/csv'),
              icon: const Icon(Icons.table_view_rounded),
              label: const Text('تصدير المشتركين (Excel)')),
          OutlinedButton.icon(onPressed: _changePin, icon: const Icon(Icons.password_rounded), label: const Text('تغيير الرقم السري')),
        ]),
        if (_bioCan)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.fingerprint_rounded, color: K.gold),
            title: const Text('الدخول بالبصمة'),
            subtitle: Text(Platform.isWindows ? 'بصمة أو وجه أو رقم Windows Hello' : 'بصمة الإصبع أو الوجه أو قفل الجهاز', style: const TextStyle(color: K.muted)),
            value: _bioOn,
            onChanged: _toggleBio,
          ),
        const SizedBox(height: 8),
        const Text('النسخة الاحتياطية فيها المفتاح مقفولًا بالرقم السري، وكل المشتركين. احفظها خارج الجهاز (فلاشة أو بريدك). تُستعاد على جهاز جديد من شاشة أول تشغيل.',
            style: TextStyle(color: K.muted, height: 1.5, fontSize: 12.5)),
      ]),
      const SizedBox(height: 30),
    ]);
  }
}
