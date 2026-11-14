import 'dart:convert';

import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:test/test.dart';

import 'support/git_repo.dart';

const _pubspec = '''
name: corner
version: 1.2.0+5
dependencies:
  flutter:
    sdk: flutter
  camera: ^0.10.0
  intl: ^0.20.0
flutter:
  assets:
    - shorebird.yaml
    - assets/images/
    - assets/data.json
  fonts:
    - family: Nunito
      fonts:
        - asset: fonts/Nunito.ttf
''';

String _lock({String camera = '0.10.5', String intl = '0.20.1'}) => '''
packages:
  camera:
    dependency: "direct main"
    description:
      name: camera
      url: "https://pub.dev"
    source: hosted
    version: "$camera"
  flutter:
    dependency: "direct main"
    description: flutter
    source: sdk
    version: "0.0.0"
  intl:
    dependency: "direct main"
    description:
      name: intl
      url: "https://pub.dev"
    source: hosted
    version: "$intl"
''';

final _plugins = jsonEncode({
  'plugins': {
    'ios': [
      {'name': 'camera', 'native_build': true},
    ],
    'android': [
      {'name': 'camera', 'native_build': true},
    ],
    'web': [
      {'name': 'camera_web', 'native_build': true},
    ],
    'windows': [
      {'name': 'camera_windows', 'native_build': true},
    ],
  },
});

void main() {
  late ScratchProject project;

  Future<void> setUpApp() async {
    project
      ..write('pubspec.yaml', _pubspec)
      ..write('pubspec.lock', _lock())
      ..write('shorebird.yaml', 'app_id: abc\n')
      ..write('.gitignore', '.flutter-plugins-dependencies\nbuild/\n')
      ..write('.flutter-plugins-dependencies', _plugins)
      ..write('lib/main.dart', 'void main() {}\n')
      ..write('ios/Podfile', "platform :ios, '13.0'\n")
      ..write('ios/Runner/AppDelegate.swift', 'import UIKit\n')
      ..write('ios/Flutter/Generated.xcconfig', 'FLUTTER_ROOT=/x\n')
      ..write('ios/Pods/Manifest.lock', 'pods\n')
      ..write('android/app/build.gradle', 'android {}\n')
      ..write('android/local.properties', 'sdk.dir=/x\n')
      ..write(
        'android/app/src/main/java/io/flutter/plugins/'
            'GeneratedPluginRegistrant.java',
        'class G {}\n',
      )
      ..write('assets/images/bird.png', 'png')
      ..write('assets/images/2.0x/bird.png', 'png2')
      ..write('assets/images/raw/notes.txt', 'not bundled')
      ..write('assets/data.json', '{}')
      ..write('fonts/Nunito.ttf', 'font');
    await project.commit('Release 1.2.0+5');
    await project.run(['tag', 'v1.2.0+5']);
  }

  setUp(() async {
    project = await ScratchProject.create();
    await setUpApp();
  });

  tearDown(() => project.dispose());

  FingerprintReader reader() =>
      FingerprintReader(project.root, git: project.git);

  test(
      'takes native files, bundled assets, packages and the plugins of the '
      "app's platforms, not generated files", () async {
    final fingerprint = await reader().read();

    expect(fingerprint.entries.keys, {
      'native:android/app/build.gradle',
      'native:ios/Podfile',
      'native:ios/Runner/AppDelegate.swift',
      'asset:assets/data.json',
      'asset:assets/images/2.0x/bird.png',
      'asset:assets/images/bird.png',
      'asset:fonts/Nunito.ttf',
      'package:camera',
      'package:intl',
    });
    expect(fingerprint.nativePlugins, {'camera'});
  });

  test('a release tag reads the same fingerprint as its clean files', () async {
    final now = await reader().read();
    final tagged = await reader().readAt('v1.2.0+5');

    expect(tagged?.entries, now.entries);
    expect(now.changesSince(tagged ?? now), isEmpty);
  });

  test('a Dart change and a pure Dart package bump can ship as a patch',
      () async {
    final release = await reader().readAt('v1.2.0+5');
    project
      ..write('lib/main.dart', 'void main() { print(1); }\n')
      ..write('pubspec.lock', _lock(intl: '0.20.2'));

    final changes = (await reader().read()).changesSince(release!);

    expect(changes, isEmpty);
  });

  test('native files and plugins need a release first; assets stay out',
      () async {
    final release = await reader().readAt('v1.2.0+5');
    project
      ..write('ios/Podfile', "platform :ios, '14.0'\n")
      ..write('android/app/src/main/kotlin/Main.kt', 'class Main\n')
      ..write('pubspec.lock', _lock(camera: '0.11.0'))
      ..write('assets/images/bird.png', 'new png')
      ..write('ios/Flutter/Generated.xcconfig', 'FLUTTER_ROOT=/y\n');

    final changes = (await reader().read()).changesSince(release!);

    expect(
      [for (final change in changes) (change.kind, change.type, change.label)],
      [
        (
          ChangeKind.native,
          ChangeType.added,
          'android/app/src/main/kotlin/Main.kt (added)',
        ),
        (ChangeKind.native, ChangeType.changed, 'ios/Podfile (changed)'),
        (ChangeKind.plugin, ChangeType.changed, 'camera 0.10.5 → 0.11.0'),
        (
          ChangeKind.asset,
          ChangeType.changed,
          'assets/images/bird.png (changed)',
        ),
      ],
    );
  });

  test('without git, files are hashed the way git hashes them', () async {
    final tracked = await reader().read();

    final plain = await FingerprintReader(project.root).read();

    expect(plain.entries, tracked.entries);
  });

  test('a ref git does not know reads nothing', () async {
    expect(await reader().readAt('v9.9.9'), isNull);
  });

  test('round-trips through JSON', () async {
    final fingerprint = await reader().read();

    final restored = Fingerprint.fromJson(
      jsonDecode(jsonEncode(fingerprint.toJson())),
    );

    expect(restored?.entries, fingerprint.entries);
    expect(restored?.nativePlugins, fingerprint.nativePlugins);
  });

  test('reads an app in a folder of its repository', () async {
    final repo = await ScratchProject.create();
    addTearDown(repo.dispose);
    repo
      ..write('app/corner/pubspec.yaml', _pubspec)
      ..write('app/corner/ios/Podfile', "platform :ios, '13.0'\n")
      ..write('app/corner/assets/data.json', '{}')
      ..write('packages/ui/ios/Other.swift', 'x');
    await repo.commit('Release');
    await repo.run(['tag', 'v1.2.0+5']);
    final app = '${repo.root}/app/corner';
    final reader = FingerprintReader(app, git: ScratchProject.at(app).git);

    final now = await reader.read();
    final tagged = await reader.readAt('v1.2.0+5');

    expect(now.entries.keys, {'native:ios/Podfile', 'asset:assets/data.json'});
    expect(tagged?.entries, now.entries);
  });

  group('changesSince', () {
    test('counts a changed package as native when nothing says otherwise', () {
      const before = Fingerprint({'package:foo': '1.0.0 (hosted)'});
      const after = Fingerprint({'package:foo': '2.0.0 (hosted)'});

      expect(after.changesSince(before).single.kind, ChangeKind.plugin);
    });

    test('a package the release knew as native still counts once removed', () {
      const before = Fingerprint(
        {'package:camera': '1.0.0 (hosted)'},
        nativePlugins: {'camera'},
      );
      const after = Fingerprint({}, nativePlugins: {});

      expect(after.changesSince(before).single.type, ChangeType.removed);
    });
  });
}
