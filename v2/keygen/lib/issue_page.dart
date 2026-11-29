// Issue a code: paste the customer's WhatsApp message (device, name and phone are picked
// out of it) or type the device on the keypad, choose the plan, sign, send on WhatsApp.
import 'package:cc_license/cc_license.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'net.dart';
import 'store.dart';
import 'widgets.dart';

class IssuePage extends StatefulWidget {
  final VoidCallback onIssued;
  const IssuePage({super.key, required this.onIssued});
  @override
  State<IssuePage> createState() => IssuePageState();
}

class IssuePageState extends State<IssuePage> {
  final st = Store.instance;
  final _device = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _days = TextEditingController();
  Plan _plan = Plan.trial;
  bool _keypad = false, _busy = false;
  Issue? _done;

  @override
  void initState() {
    super.initState();
    _days.text = '${st.settings.trialDays}';
    _amount.text = '0';
  }

  void prefill(Subscriber s, {required bool trial}) {
    setState(() {
      _done = null;
      _device.text = s.device;
      _name.text = s.name;
      _phone.text = s.phone;
      _setPlan(trial ? Plan.trial : (s.current.trial ? Plan.y1 : s.current.plan));
    });
  }

  void _setPlan(Plan p) {
    _plan = p;
    if (p == Plan.trial) {
      _days.text = '${st.settings.trialDays}';
      _amount.text = '0';
    } else {
      final v = st.settings.prices[p] ?? 0;
      _amount.text = '${v % 1 == 0 ? v.toInt() : v}';
    }
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text ?? '';
    final dev = findDevice(t);
    final (n, p) = findNamePhone(t);
    if (dev == null) {
      if (mounted) toast(context, 'لم أجد رقم جهاز في النص المنسوخ (الشكل XXXXX-XXXXX).', bad: true);
      return;
    }
    setState(() {
      _done = null;
      _device.text = dev;
      if (n != null) _name.text = n;
      if (p != null) _phone.text = p;
      // a payment message names the plan: pick it
      for (final pl in Plan.paid) {
        if (t.contains('اشتراك ${pl.nameAr}')) _setPlan(pl);
      }
      if (t.contains('التجربة المجانية')) _setPlan(Plan.trial);
    });
  }

  String? get _deviceError {
    if (_device.text.isEmpty) return null;
    return parseDevice(_device.text) == null ? 'رقم الجهاز 10 حروف وأرقام: XXXXX-XXXXX' : null;
  }

  Subscriber? get _known {
    final b = parseDevice(_device.text);
    return b == null ? null : st.subscriber(formatDevice(b));
  }

  Future<void> _issue() async {
    final b = parseDevice(_device.text);
    if (b == null) {
      toast(context, 'أدخل رقم جهاز صحيحًا', bad: true);
      return;
    }
    final days = int.tryParse(_days.text) ?? st.settings.trialDays;
    if (_plan == Plan.trial && (days < 1 || days > 90)) {
      toast(context, 'مدة التجربة من 1 إلى 90 يومًا', bad: true);
      return;
    }
    setState(() => _busy = true);
    final i = await st.issue(
        device: formatDevice(b), plan: _plan, trialDays: days, name: _name.text, phone: _phone.text, amount: num.tryParse(_amount.text) ?? 0, note: _note.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _done = i;
    });
    widget.onIssued();
  }

  String _message(Issue i) {
    final what = i.trial ? 'كود التجربة المجانية' : 'كود تفعيل اشتراك ${i.plan.nameAr}';
    final until = i.expiry == null ? 'صالح مدى الحياة' : 'صالح حتى ${ymd(i.expiry!)}';
    return 'أهلًا ${i.name.isEmpty ? '' : i.name}،\nهذا $what لتطبيق Control Academy على جهازك (${i.device})، $until.\n'
        'انسخ الكود التالي كاملًا، ثم افتح التطبيق وسيُلصق تلقائيًا، واضغط «تفعيل»:\n\n${i.code}';
  }

  Future<void> _send(Issue i) async {
    final n = waNumber(i.phone);
    final url = n.isEmpty ? 'https://wa.me/?text=${Uri.encodeComponent(_message(i))}' : 'https://wa.me/$n?text=${Uri.encodeComponent(_message(i))}';
    final ok = await Net.openUrl(url);
    if (!ok && mounted) copy(context, _message(i), 'الرسالة: الصقها في واتساب');
  }

  void _reset() => setState(() {
        _done = null;
        _device.clear();
        _name.clear();
        _phone.clear();
        _note.clear();
        _setPlan(Plan.trial);
      });

  @override
  Widget build(BuildContext context) {
    final known = _known;
    final now = DateTime.now();
    final start = parseDevice(_device.text) == null ? now : st.startFor(formatDevice(parseDevice(_device.text)!), _plan, now.toUtc());
    final DateTime? until = switch (_plan) {
      Plan.trial => now.add(Duration(days: int.tryParse(_days.text) ?? st.settings.trialDays)),
      Plan.life => null,
      _ => addMonths(start, _plan.months),
    };
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('إصدار كود', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
      const SizedBox(height: 12),
      if (_done != null) ...[_result(_done!), const SizedBox(height: 12)],
      Section(title: 'العميل', icon: Icons.person_rounded, trailing: TextButton.icon(onPressed: _paste, icon: const Icon(Icons.content_paste_go_rounded), label: const Text('الصق رسالته')), children: [
        Directionality(
          textDirection: TextDirection.ltr,
          child: TextField(
            controller: _device,
            readOnly: _keypad,
            showCursor: true,
            onChanged: (_) => setState(() => _done = null),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[2-9A-Za-z\-]')), LengthLimitingTextInputFormatter(11)],
            textCapitalization: TextCapitalization.characters,
            style: const TextStyle(fontFamily: K.mono, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 2),
            decoration: InputDecoration(
              labelText: 'رقم الجهاز',
              hintText: 'XXXXX-XXXXX',
              errorText: _deviceError,
              prefixIcon: IconButton(
                  tooltip: _keypad ? 'لوحة النظام' : 'لوحة الأكواد',
                  icon: Icon(_keypad ? Icons.keyboard_rounded : Icons.dialpad_rounded, color: K.gold),
                  onPressed: () => setState(() => _keypad = !_keypad)),
            ),
          ),
        ),
        if (_keypad) ...[const SizedBox(height: 10), DeviceKeypad(c: _device, onChanged: () => setState(() => _done = null))],
        if (known != null) ...[
          const SizedBox(height: 8),
          Text(
              'عميل معروف: ${known.name.isEmpty ? 'بلا اسم' : known.name} · ${known.current.plan.nameAr} · '
              '${known.current.expiry == null ? 'مدى الحياة' : (known.daysLeft(now)! > 0 ? 'يتبقى ${known.daysLeft(now)} يومًا' : 'منتهٍ منذ ${ymd(known.current.expiry!)}')}',
              style: const TextStyle(color: K.gold)),
        ],
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: TextField(controller: _name, decoration: const InputDecoration(labelText: 'الاسم'))),
          const SizedBox(width: 10),
          Expanded(
              child: TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(labelText: 'رقم واتساب العميل'))),
        ]),
      ]),
      const SizedBox(height: 12),
      Section(title: 'نوع الكود', icon: Icons.workspace_premium_rounded, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final p in Plan.values)
            ChoiceChip(
              selected: _plan == p,
              onSelected: (_) => setState(() {
                _done = null;
                _setPlan(p);
              }),
              label: Text(p.nameAr),
            ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          if (_plan == Plan.trial)
            Expanded(
                child: TextField(
                    controller: _days,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(labelText: 'مدة التجربة (أيام)'))),
          if (_plan != Plan.trial)
            Expanded(
                child: TextField(controller: _amount, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'المبلغ المدفوع (${st.settings.currency})'))),
          const SizedBox(width: 10),
          Expanded(child: TextField(controller: _note, decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)'))),
        ]),
        const SizedBox(height: 10),
        Text(
            until == null
                ? 'صالح مدى الحياة على هذا الجهاز.'
                : 'صالح حتى ${ymd(until)}${_plan != Plan.trial && start.isAfter(now.toUtc().add(const Duration(minutes: 1))) ? ' (يبدأ من نهاية اشتراكه الحالي ${ymd(start)})' : ''}.',
            style: const TextStyle(color: K.text2)),
      ]),
      const SizedBox(height: 14),
      FilledButton.icon(
        style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16), backgroundColor: K.gold, foregroundColor: Colors.black),
        onPressed: _busy || parseDevice(_device.text) == null ? null : _issue,
        icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.vpn_key_rounded),
        label: Text(_plan == Plan.trial ? 'إصدار كود التجربة' : 'إصدار كود التفعيل', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      ),
      const SizedBox(height: 30),
    ]);
  }

  Widget _result(Issue i) => Card(
        color: const Color(0xFF0F2A1E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: K.green)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Icon(Icons.check_circle_rounded, color: K.green),
              const SizedBox(width: 8),
              Expanded(
                  child: Text('${i.trial ? 'كود تجربة' : 'كود ${i.plan.nameAr}'} لـ ${i.name.isEmpty ? i.device : i.name} — ${i.expiry == null ? 'مدى الحياة' : 'حتى ${ymd(i.expiry!)}'}',
                      style: const TextStyle(fontWeight: FontWeight.w800))),
            ]),
            const SizedBox(height: 10),
            SelectableText(i.code, textDirection: TextDirection.ltr, style: const TextStyle(fontFamily: K.mono, fontSize: 12.5)),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: K.wa), onPressed: () => _send(i), icon: const Icon(Icons.send_rounded), label: const Text('إرسال واتساب')),
              OutlinedButton.icon(onPressed: () => copy(context, i.code, 'الكود'), icon: const Icon(Icons.copy_rounded), label: const Text('نسخ الكود')),
              OutlinedButton.icon(onPressed: () => copy(context, _message(i), 'الرسالة'), icon: const Icon(Icons.message_rounded), label: const Text('نسخ الرسالة')),
              TextButton.icon(onPressed: _reset, icon: const Icon(Icons.add_rounded), label: const Text('كود جديد')),
            ]),
          ]),
        ),
      );
}
