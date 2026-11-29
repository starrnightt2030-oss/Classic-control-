import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class K {
  static const bg = Color(0xFF060A16);
  static const top = Color(0xFF101A3A);
  static const card = Color(0xFF0F1833);
  static const card2 = Color(0xFF16224A);
  static const line = Color(0xFF233463);
  static const text = Color(0xFFEAF1FF);
  static const text2 = Color(0xFFC3D0EA);
  static const muted = Color(0xFF8798BF);
  static const gold = Color(0xFFF5B83D);
  static const blue = Color(0xFF3D8BFF);
  static const green = Color(0xFF35E08A);
  static const red = Color(0xFFFF5A64);
  static const orange = Color(0xFFFF9F43);
  static const wa = Color(0xFF1FA463);
  static const mono = 'monospace';

  static ThemeData theme() {
    final base = ThemeData(brightness: Brightness.dark, useMaterial3: true, colorSchemeSeed: gold);
    return base.copyWith(
      scaffoldBackgroundColor: bg,
      cardTheme: const CardThemeData(color: card, elevation: 0, margin: EdgeInsets.zero, shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(18)), side: BorderSide(color: line))),
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))), isDense: true),
      appBarTheme: const AppBarTheme(backgroundColor: Colors.transparent, elevation: 0, centerTitle: false),
    );
  }
}

void toast(BuildContext context, String msg, {bool bad = false}) {
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: bad ? K.red : K.card2, behavior: SnackBarBehavior.floating));
}

void copy(BuildContext context, String text, String what) {
  Clipboard.setData(ClipboardData(text: text));
  toast(context, 'تم نسخ $what');
}

class Section extends StatelessWidget {
  final String title;
  final IconData? icon;
  final List<Widget> children;
  final Widget? trailing;
  const Section({super.key, required this.title, this.icon, required this.children, this.trailing});

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              if (icon != null) ...[Icon(icon, color: K.gold, size: 20), const SizedBox(width: 8)],
              Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
              if (trailing != null) trailing!,
            ]),
            const SizedBox(height: 12),
            ...children,
          ]),
        ),
      );
}

/// the PIN keypad: big digits, no system keyboard
class PinPad extends StatelessWidget {
  final String value;
  final int max;
  final ValueChanged<String> onChanged;
  final VoidCallback? onDone;
  const PinPad({super.key, required this.value, required this.onChanged, this.onDone, this.max = 8});

  @override
  Widget build(BuildContext context) {
    Widget key(String t, {IconData? icon, VoidCallback? on}) => Padding(
          padding: const EdgeInsets.all(6),
          child: SizedBox(
            width: 76,
            height: 64,
            child: FilledButton.tonal(
              style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)), backgroundColor: K.card2),
              onPressed: on ?? () => value.length < max ? onChanged(value + t) : null,
              child: icon != null ? Icon(icon, size: 26) : Text(t, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
            ),
          ),
        );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 0; i < max; i++)
            Container(
              margin: const EdgeInsets.all(6),
              width: 16,
              height: 16,
              decoration: BoxDecoration(shape: BoxShape.circle, color: i < value.length ? K.gold : Colors.transparent, border: Border.all(color: i < 4 ? K.gold : K.line, width: 2)),
            ),
        ]),
        const SizedBox(height: 14),
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Row(mainAxisSize: MainAxisSize.min, children: [for (final t in row) key(t)]),
        Row(mainAxisSize: MainAxisSize.min, children: [
          key('', icon: Icons.backspace_outlined, on: value.isEmpty ? null : () => onChanged(value.substring(0, value.length - 1))),
          key('0'),
          key('', icon: Icons.check_rounded, on: value.length >= 4 ? onDone : null),
        ]),
      ]),
    );
  }
}

/// the device-code keypad: only the 32 characters a device code can have
class DeviceKeypad extends StatelessWidget {
  final TextEditingController c;
  final VoidCallback onChanged;
  const DeviceKeypad({super.key, required this.c, required this.onChanged});

  static const chars = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';

  void _type(String t) {
    var raw = c.text.replaceAll('-', '');
    if (raw.length >= 10) return;
    raw += t;
    c.text = raw.length > 5 ? '${raw.substring(0, 5)}-${raw.substring(5)}' : raw;
    onChanged();
  }

  void _back() {
    var raw = c.text.replaceAll('-', '');
    if (raw.isEmpty) return;
    raw = raw.substring(0, raw.length - 1);
    c.text = raw.length > 5 ? '${raw.substring(0, 5)}-${raw.substring(5)}' : raw;
    onChanged();
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.ltr,
        child: Wrap(alignment: WrapAlignment.center, spacing: 6, runSpacing: 6, children: [
          for (final ch in chars.split(''))
            SizedBox(
              width: 44,
              height: 44,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(padding: EdgeInsets.zero, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), side: const BorderSide(color: K.line)),
                onPressed: () => _type(ch),
                child: Text(ch, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17, fontFamily: K.mono)),
              ),
            ),
          SizedBox(
            width: 94,
            height: 44,
            child: FilledButton.tonal(onPressed: _back, child: const Icon(Icons.backspace_outlined)),
          ),
          SizedBox(
            width: 94,
            height: 44,
            child: FilledButton.tonal(
                onPressed: () {
                  c.clear();
                  onChanged();
                },
                child: const Text('مسح')),
          ),
        ]),
      );
}

class StatCard extends StatelessWidget {
  final String label, value;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;
  const StatCard({super.key, required this.label, required this.value, required this.icon, required this.color, this.onTap});

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              CircleAvatar(backgroundColor: color.withValues(alpha: 0.15), child: Icon(icon, color: color)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: color)),
                  Text(label, style: const TextStyle(color: K.muted, fontSize: 12.5)),
                ]),
              ),
            ]),
          ),
        ),
      );
}
