# التحديث السريع (Code Push) زي تطبيق الرفيق

## الفكرة
- **الرفيق** تطبيق ويب (Capacitor): بينزّل ملفات الويب اللي اتغيّرت بس (`@capgo/capacitor-updater`).
- **الكلاسيك كنترول** تطبيق Flutter: المقابل هنا هو **Shorebird Code Push**. لو اللي اتغيّر كود Dart بس، الموبايل بينزّل «باتش» صغير بدل APK كامل (حوالي 190 ميجا). الباتش بيتنزّل في الخلفية ويشتغل لما التطبيق يتقفل ويتفتح تاني.
- **المحتوى** (الدروس والتسجيلات والمجسمات): بينزل من الأول ملف ملف من غير APK (`packs.dart`).
- **ويندوز**: بينزّل الملفات اللي اتغيّرت بس من الأول (`tool/win_patch.py`).

## إزاي CI بيقرر (`tool/shorebird_plan.py`)
- **off**: مفيش سر `SHOREBIRD_TOKEN` أو مفيش `v2/app/shorebird.yaml`. بيبني APK عادي زي الأول.
- **release**: «البصمة الأصلية» اتغيّرت (pubspec والإضافات، تعديلات المنصات، الصور والخطوط المدمجة، ملف الـ workflow، نسخة Flutter)، أو لسه مفيش release. بيعمل APK جديد يبقى هو الأساس (`APK_BASE`).
- **patch**: كود Dart بس اللي اتغيّر من آخر release. بيعمل `shorebird patch` من غير APK. والـ `update.json` بيقول `shorebird.patchOf = base`، ورابط الـ APK بيشاور على release الأساس.
- لو أي خطوة من خطوات Shorebird فشلت، البناء بيرجع لـ APK عادي لوحده.
- رقم النسخة جوه البرنامج بقى في `lib/build_stamp.dart` (بيكتبه CI)، لأن `--dart-define` لازم يفضل زي ما هو بين الـ release والباتشات.
- التطبيق (`update_service.dart`): لو الـ APK المتثبّت هو الأساس، مش بيطلب APK. بينزّل الباتش (`shorebird_code_push`) ويقول «اقفل التطبيق وافتحه».

## المطلوب مرة واحدة (صاحب التطبيق)
1. ادخل https://console.shorebird.dev وسجّل دخول (مجاني لحد 5000 تثبيت باتش في الشهر).
2. اعمل App جديد باسم Classic Control، وانسخ الـ `app_id` بتاعه. الـ app_id مش سر، ويتكتب في `v2/app/shorebird.yaml`:
   ```yaml
   app_id: <app_id>
   auto_update: true
   ```
3. من Account → API Keys اعمل مفتاح جديد، وحطه في GitHub: Settings → Secrets and variables → Actions → New secret باسم `SHOREBIRD_TOKEN`. **المفتاح ما يتكتبش في الشات ولا في الريبو.**
4. أول بناء بعد كده هيبقى **release** (APK جديد لازم يتثبّت مرة واحدة). وبعده أي تعديل في الكود بيوصل كباتش صغير.
