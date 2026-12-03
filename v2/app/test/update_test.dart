import 'package:classic_control/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> rel(String tag, List<String> assets, {bool draft = false}) => {
      'tag_name': tag,
      'draft': draft,
      'assets': [for (final a in assets) {'name': a, 'browser_download_url': 'https://example/$tag/$a'}],
    };

void main() {
  test('the newest build that carries update.json wins', () {
    final got = UpdateService.pickLatest([
      rel('v2-app-build-41', ['ClassicControl-Android.apk']), // before the updater: skipped
      rel('v2-app-build-44', ['update.json']),
      rel('v2-app-build-46', ['update.json'], draft: true),
      rel('v1-build-99', ['update.json']),
      rel('v2-app-build-45', ['update.json', 'ClassicControl-Android.apk']),
    ]);
    expect(got?.$1, 'v2-app-build-45');
    expect(got?.$2, 45);
    expect(got?.$3, 'https://example/v2-app-build-45/update.json');
    expect(UpdateService.pickLatest([rel('v2-app-build-41', ['x.apk'])]), isNull);
  });

  final info = UpdateInfo.fromJson({
    'build': 45,
    'version': '2.4.0',
    'sha': 'abc123',
    'repo': 'o/r',
    'notes': 'machines',
    'android': {'name': 'ClassicControl-Android.apk', 'size': 60000000, 'sha': 'a1'},
    'windows': {
      'name': 'ClassicControl-Windows.zip',
      'size': 40000000,
      'sha': 'w1',
      'patch': {'name': 'ClassicControl-Windows-patch.zip', 'size': 9000000, 'sha': 'p1', 'from': 44, 'files': 6},
    },
    'files': {
      'assets/content/contactor.json': {'sha': 's1', 'size': 1000, 'src': 'v2/content/contactor.json'},
      'assets/audio/contactor/intro.mp3': {'sha': 's2', 'size': 50000, 'src': 'v2/assets/audio/contactor/intro.mp3'},
      'assets/models/contactor.glb': {'sha': 's3', 'size': 900000, 'src': 'v2/assets/models/contactor.glb'},
    },
  }, tag: 'v2-app-build-45');

  test('update.json is read whole', () {
    expect(info.build, 45);
    expect(info.android!.size, 60000000);
    expect(info.windowsPatch!.name, 'ClassicControl-Windows-patch.zip');
    expect(info.patchFrom, 44);
    expect(info.asset('ClassicControl-Android.apk').toString(), 'https://github.com/o/r/releases/download/v2-app-build-45/ClassicControl-Android.apk');
    expect(info.raw('v2/content/contactor.json').toString(), 'https://raw.githubusercontent.com/o/r/abc123/v2/content/contactor.json');
  });

  test('Windows downloads only the changed files when coming from the previous build', () {
    expect(info.windowsFor(44)!.name, 'ClassicControl-Windows-patch.zip');
    expect(info.windowsFor(43)!.name, 'ClassicControl-Windows.zip');
    expect(info.windowsFor(0)!.name, 'ClassicControl-Windows.zip');
  });

  test('a build that only changed content offers no new program', () {
    UpdateInfo build(String code, {String fromCode = ''}) => UpdateInfo.fromJson({
          'build': 47,
          'sha': 'def',
          'code': code,
          'android': {'name': 'ClassicControl-Android.apk', 'size': 60000000, 'sha': 'a2'},
          'windows': {
            'name': 'ClassicControl-Windows.zip',
            'size': 40000000,
            'sha': 'w2',
            'patch': {'name': 'ClassicControl-Windows-patch.zip', 'size': 9000000, 'sha': 'p2', 'from': 46, 'fromCode': fromCode, 'files': 6},
          },
        }, tag: 'v2-app-build-47');
    // same program: lessons and models come as a pack, no APK, no Windows folder
    expect(build('c1').newProgramFor('c1'), isFalse);
    expect(build('c2').newProgramFor('c1'), isTrue);
    // older releases and dev builds carry no hash: always offer as before
    expect(build('').newProgramFor('c1'), isTrue);
    expect(build('c2').newProgramFor(''), isTrue);
    // a PC still on build 44 that skipped content-only builds 45 and 46 has the same
    // program as 46, so the patch made from 46 fits it
    expect(build('c2', fromCode: 'c1').windowsFor(44, 'c1')!.name, 'ClassicControl-Windows-patch.zip');
    expect(build('c2', fromCode: 'c1').windowsFor(44, 'c0')!.name, 'ClassicControl-Windows.zip');
    expect(build('c2').windowsFor(44, '')!.name, 'ClassicControl-Windows.zip');
  });

  test('content packs fetch only what differs', () {
    final have = {'assets/content/contactor.json': 's1', 'assets/models/contactor.glb': 'old'};
    final todo = info.changedFiles(have);
    expect(todo.toSet(), {'assets/audio/contactor/intro.mp3', 'assets/models/contactor.glb'});
    expect(info.sizeOf(todo), 950000);
    expect(info.changedFiles({'assets/content/contactor.json': 's1', 'assets/audio/contactor/intro.mp3': 's2', 'assets/models/contactor.glb': 's3'}), isEmpty);
  });

  test('the Windows updater script waits, unpacks over the folder and reopens', () {
    final s = UpdateService.windowsScript();
    expect(s, contains('Wait-Process -Id \$ProcId'));
    expect(s, contains('Expand-Archive -LiteralPath \$Zip -DestinationPath \$Dest -Force'));
    expect(s, contains('Start-Process -FilePath \$Exe'));
  });

  test('the fixed latest copy points downloads at the build\'s own release', () {
    final i = UpdateService.fromLatest({
      'build': 57,
      'sha': 'abc',
      'android': {'name': 'ClassicControl-Android.apk', 'size': 10, 'sha': ''},
    });
    expect(i.tag, 'v2-app-build-57');
    expect(i.asset('ClassicControl-Android.apk').toString(),
        'https://github.com/starrnightt2030-oss/Classic-control-/releases/download/v2-app-build-57/ClassicControl-Android.apk');
    expect(UpdateService.latestUrl.toString(), endsWith('/releases/download/v2-app-latest/update.json'));
    expect(UpdateService.pickLatest([
      {'tag_name': 'v2-app-latest', 'assets': [{'name': 'update.json', 'browser_download_url': 'x'}]}
    ]), isNull, reason: 'the fixed copy is not a build of its own');
  });

  test('a code patch can also serve an older APK base', () {
    final i = UpdateInfo.fromJson({
      'build': 82, 'version': '2.3.0', 'sha': 'x', 'notes': '', 'repo': 'a/b',
      'shorebird': {'base': 79, 'release': '2.3.0+79', 'patchOf': 79, 'alsoPatched': [76]},
    }, tag: 'v2-app-build-82');
    expect(i.patchesBase(79), isTrue);
    expect(i.patchesBase(76), isTrue);
    expect(i.patchesBase(70), isFalse);
    expect(i.patchesBase(0), isFalse);
  });
}
