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
الكونسول ما بيعملش تطبيقات بنفسه، التطبيق بيتعمل بـ `shorebird init`. وده بيشتغل في CI في الـ workflow اللي اسمه `v2-shorebird-init.yml`:
1. في console.shorebird.dev ادخل على المنظمة ← Settings (أو Members) ← **Service accounts** ← Create service account. سمّيه GitHub Actions، واختار له دور **App Manager** (عشان يقدر يعمل التطبيق).
2. تحت API keys اضغط Create key، وانسخ المفتاح.
3. في GitHub: الريبو ← Settings ← Secrets and variables ← Actions ← New repository secret، باسم `SHOREBIRD_TOKEN` والقيمة المفتاح. **المفتاح ما يتكتبش في الشات ولا في الريبو.**
4. شغّل workflow «v2 code push setup (once)» (اتعمل في 2026-12-01، والـ app_id في `v2/app/shorebird.yaml`).
5. أول بناء بعد كده هيبقى **release** (APK جديد لازم يتثبّت مرة واحدة)، وبعده أي تعديل في الكود بيوصل كباتش صغير.


## Older bases (2026-12-03)
- Base 79 was forced (`tool/native_epoch.txt`) so the downloadable APK carries the trial key. Phones on base 76 would then
  need the whole APK, so each patch build also patches the releases in `tool/extra_patch_bases.txt` (same native side),
  and update.json lists them in `shorebird.alsoPatched`; `UpdateInfo.patchesBase` treats them like `patchOf`.
- Empty `extra_patch_bases.txt` when a real native change makes a new release.
- Update notes: a commit paragraph starting «للمستخدم:» is what the update screen shows (Arabic); otherwise the first paragraph.
