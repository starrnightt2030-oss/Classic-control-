import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_info.dart';
import 'services/progress.dart';
import 'services/sound.dart';
import 'services/sprites.dart';
import 'theme.dart';
import 'ui/lab/lab_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Progress.i.load();
  Sound.enabled = Progress.i.sound;
  await Sound.init();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(statusBarColor: Colors.transparent, statusBarIconBrightness: Brightness.dark));
  Sprites.i.load();
  runApp(const WiringApp());
}

/// The app is one open lab: design, wire, simulate and save installation circuits.
class WiringApp extends StatelessWidget {
  const WiringApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: AppInfo.nameAr,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        home: const LabPage(),
      );
}
