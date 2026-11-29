// Publishing the signed payment settings where the app reads them (a GitHub release
// asset), and opening WhatsApp links.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class Net {
  Net._();
  static const _ch = MethodChannel('cc/native');
  static const tag = 'license-config', asset = 'license_config.json';

  static Future<bool> openUrl(String url) async {
    try {
      if (Platform.isAndroid) return await _ch.invokeMethod<bool>('openUrl', {'url': url}) ?? false;
      if (Platform.isWindows) {
        await Process.run('rundll32', ['url.dll,FileProtocolHandler', url]);
        return true;
      }
      if (Platform.isLinux) {
        await Process.run('xdg-open', [url]);
        return true;
      }
    } catch (_) {}
    return false;
  }

  static Future<(int, dynamic)> _call(String method, Uri url, String token, {List<int>? body, String type = 'application/json'}) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final r = await c.openUrl(method, url);
      r.headers.set('Authorization', 'Bearer $token');
      r.headers.set('Accept', 'application/vnd.github+json');
      r.headers.set('User-Agent', 'cc-keygen');
      r.headers.set('X-GitHub-Api-Version', '2022-11-28');
      if (body != null) {
        r.headers.contentType = ContentType.parse(type);
        r.contentLength = body.length;
        r.add(body);
      }
      final res = await r.close();
      final text = await res.transform(utf8.decoder).join();
      return (res.statusCode, text.isEmpty ? null : jsonDecode(text));
    } finally {
      c.close();
    }
  }

  /// puts [fileText] as license_config.json on the release «license-config» of [repo];
  /// null when it worked, else what went wrong (Arabic)
  static Future<String?> publishConfig({required String repo, required String token, required String fileText}) async {
    if (token.trim().isEmpty) return 'أدخل مفتاح GitHub (Token) أولًا.';
    try {
      final api = 'https://api.github.com/repos/$repo';
      var (code, rel) = await _call('GET', Uri.parse('$api/releases/tags/$tag'), token);
      if (code == 401) return 'مفتاح GitHub غير صحيح أو انتهت صلاحيته.';
      if (code == 404) {
        (code, rel) = await _call('POST', Uri.parse('$api/releases'), token,
            body: utf8.encode(jsonEncode({
              'tag_name': tag,
              'name': 'إعدادات التفعيل (السعر وأرقام الدفع)',
              'body': 'ملف موقّع يقرأه التطبيق ليعرض أسعار الاشتراك وأرقام الدفع والتواصل. يُنشر من مولّد الأكواد.',
              'prerelease': true,
              'make_latest': 'false',
            })));
        if (code != 201) return 'تعذّر إنشاء الإصدار على GitHub ($code). تأكد أن للمفتاح صلاحية Contents: Read and write.';
      } else if (code != 200) {
        return 'تعذّر الوصول إلى GitHub ($code).';
      }
      final id = (rel as Map)['id'];
      for (final a in (rel['assets'] as List? ?? const [])) {
        if ((a as Map)['name'] == asset) await _call('DELETE', Uri.parse('$api/releases/assets/${a['id']}'), token);
      }
      final (up, _) = await _call('POST', Uri.parse('https://uploads.github.com/repos/$repo/releases/$id/assets?name=$asset'), token, body: utf8.encode(fileText));
      if (up != 201) return 'تعذّر رفع الملف ($up).';
      return null;
    } on SocketException {
      return 'لا يوجد اتصال بالإنترنت.';
    } catch (e) {
      return 'خطأ: $e';
    }
  }
}
