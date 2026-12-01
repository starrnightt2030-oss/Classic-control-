import 'build_stamp.dart';

/// App identity shown in the intro, «عن التطبيق» and exported sheets.
class AppInfo {
  static const brandEn = 'Control Academy';
  static const brandAr = 'أكاديمية التحكم الكهربائي';
  static const product = 'Classic Control Lab';
  static const version = '2.3.0';
  static const build = 'نسخة تجريبية';

  /// CI build number: the stamp the build wrote into build_stamp.dart (a code-push patch
  /// brings its own), or `--dart-define=APP_BUILD=N` from older builds; 0 in development
  static const buildNumber = kBuildStamp != 0 ? kBuildStamp : int.fromEnvironment('APP_BUILD');

  /// the build whose APK is installed (Shorebird release): code-push patches for it come
  /// without a new APK. 0 when the APK was not built as a Shorebird release
  static const apkBase = int.fromEnvironment('APK_BASE');
  static const developer = 'Mohamed-Eldawly';
  static const logo = 'assets/images/logo_small.webp';
}
