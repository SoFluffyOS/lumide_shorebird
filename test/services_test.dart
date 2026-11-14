import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/git_repo.dart';

void main() {
  group('doctor', () {
    late ScratchProject folder;

    setUp(() async {
      folder = await ScratchProject.create(git: false);
      folder
        ..write('android/app/src/main/AndroidManifest.xml', '''
<manifest>
    <application android:label="app">
    </application>
</manifest>
''')
        ..write('ios/Runner.xcodeproj/project.pbxproj', '''
// !\$*UTF8*\$!
{
  FLUTTER_BUILD_NUMBER = 3;
}
''');
    });
    tearDown(() => folder.dispose());

    test('puts each issue on the file and line it names', () {
      final report = DoctorReport.from({
        'validators': [
          {
            'name': 'AndroidManifest.xml files contain INTERNET permission',
            'ok': false,
            'issues': [
              {
                'severity': 'error',
                'message': 'android/app/src/main/AndroidManifest.xml is '
                    'missing the INTERNET permission.',
              },
            ],
          },
          {
            'name': 'Xcode project',
            'ok': true,
            'issues': [
              {
                'severity': 'warning',
                'message': 'ios/Runner.xcodeproj/project.pbxproj overrides '
                    'FLUTTER_ build setting(s): FLUTTER_BUILD_NUMBER.',
              },
            ],
          },
          {
            'name': 'shorebird.yaml found in pubspec.yaml assets',
            'ok': false,
            'issues': [
              {
                'severity': 'error',
                'message': 'No shorebird.yaml found in pubspec.yaml assets',
              },
            ],
          },
          {
            'name': 'Shorebird is up-to-date',
            'ok': true,
            'issues': [
              {'severity': 'warning', 'message': 'A new version is available.'},
            ],
          },
        ],
      }, folder.root);

      final manifest = report.diagnostics[p.join(
        folder.root,
        'android/app/src/main/AndroidManifest.xml',
      )];
      expect(manifest?.single.startLine, 1);
      expect(manifest?.single.severity, LumideDiagnosticSeverity.error);
      final xcode = report.diagnostics[p.join(
        folder.root,
        'ios/Runner.xcodeproj/project.pbxproj',
      )];
      expect(xcode?.single.startLine, 2);
      expect(xcode?.single.severity, LumideDiagnosticSeverity.warning);
      expect(report.unplaced, ['A new version is available.']);
      expect(report.count, 3);
    });
  });

  group('release tags', () {
    test('tries the common names for a version, flavor ones too', () {
      final candidates =
          ReleasesService.tagCandidates('1.2.0+5', flavor: 'dev');

      expect(candidates.take(4), [
        'v1.2.0+5',
        '1.2.0+5',
        'release/1.2.0+5',
        'release-1.2.0+5',
      ]);
      expect(candidates, containsAll(['dev-v1.2.0+5', 'v1.2.0', '1.2.0-5']));
    });

    test('finds the tag the repository has', () async {
      final repo = await ScratchProject.create();
      addTearDown(repo.dispose);
      repo.write('a.txt', 'a');
      await repo.commit('One');
      await repo.run(['tag', 'v1.2.0']);

      expect(await ReleasesService.findTag(repo.git, '1.2.0+5'), 'v1.2.0');
      expect(await ReleasesService.findTag(repo.git, '2.0.0+1'), isNull);
    });
  });

  group('account', () {
    test('a token signs in, as in CI', () {
      final account = ShorebirdAccount.read(
        environment: {'SHOREBIRD_TOKEN': 'sb_api_x', 'HOME': '/nowhere'},
        operatingSystem: 'linux',
      );

      expect(account?.fromToken, isTrue);
    });

    test('reads the email from the stored login', () async {
      final home = await io.Directory.systemTemp.createTemp('home_');
      addTearDown(() => home.deleteSync(recursive: true));
      final folder = ShorebirdAccount.configFolder(
        environment: {'HOME': home.path},
        operatingSystem: 'macos',
      );
      expect(
          folder, p.join(home.path, 'Library/Application Support/shorebird'));

      io.File(p.join(folder ?? '', 'credentials-v2.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '{"accessToken":"a","refreshToken":"r","email":"me@example.com"}',
        );

      final account = ShorebirdAccount.read(
        environment: {'HOME': home.path},
        operatingSystem: 'macos',
      );
      expect(account?.label, 'me@example.com');
      expect(
        ShorebirdAccount.read(
          environment: {'HOME': '${home.path}/other'},
          operatingSystem: 'macos',
        ),
        isNull,
      );
    });

    test('follows XDG on Linux and APPDATA on Windows', () {
      expect(
        ShorebirdAccount.configFolder(
          environment: {'HOME': '/home/me', 'XDG_CONFIG_HOME': '/xdg'},
          operatingSystem: 'linux',
        ),
        '/xdg/shorebird',
      );
      expect(
        ShorebirdAccount.configFolder(
          environment: {'HOME': '/home/me'},
          operatingSystem: 'linux',
        ),
        '/home/me/.config/shorebird',
      );
    });
  });

  group('apps to set up', () {
    late ScratchProject folder;

    setUp(() async => folder = await ScratchProject.create(git: false));
    tearDown(() => folder.dispose());

    test('a Flutter app is one, a Dart package is not', () {
      folder
        ..write('app/pubspec.yaml',
            'name: app\ndependencies:\n  flutter:\n    sdk: flutter\n')
        ..write('app/lib/main.dart', 'void main() {}\n')
        ..write('app/android/build.gradle', '')
        ..write('pkg/pubspec.yaml', 'name: pkg\n')
        ..write('pkg/lib/main.dart', 'void main() {}\n');

      expect(ShorebirdProject.isFlutterApp('${folder.root}/app'), isTrue);
      expect(ShorebirdProject.isFlutterApp('${folder.root}/pkg'), isFalse);
    });

    test('the status bar invites to get started, with no text', () {
      folder
        ..write('pubspec.yaml', 'name: corner\n')
        ..write('lib/main.dart', '');
      final snapshot = StatusSnapshot(
        project: ShorebirdProject(folder.root),
        installed: false,
        account: null,
        flavor: null,
        patchability: const Patchability(),
      );

      expect(snapshot.text, '');
      expect(snapshot.tooltip, contains('Click to get started'));
    });
  });

  group('Android SDK', () {
    test('passes ANDROID_HOME only when neither variable is set', () async {
      final home = await io.Directory.systemTemp.createTemp('home_');
      addTearDown(() => home.deleteSync(recursive: true));
      io.Directory(p.join(home.path, 'Library/Android/sdk/platform-tools'))
          .createSync(recursive: true);

      expect(
        AndroidSdk.environment(
          environment: {'HOME': home.path},
          operatingSystem: 'macos',
        ),
        {'ANDROID_HOME': p.join(home.path, 'Library/Android/sdk')},
      );
      expect(
        AndroidSdk.environment(
          environment: {'HOME': home.path, 'ANDROID_SDK_ROOT': '/sdk'},
          operatingSystem: 'macos',
        ),
        isEmpty,
      );
      expect(
        AndroidSdk.environment(
          environment: {'HOME': '${home.path}/nobody'},
          operatingSystem: 'macos',
        ),
        isEmpty,
      );
    });

    test("takes flutter config's android-sdk first", () async {
      final home = await io.Directory.systemTemp.createTemp('home_');
      addTearDown(() => home.deleteSync(recursive: true));
      final custom = p.join(home.path, 'sdks', 'android');
      io.Directory(p.join(custom, 'platforms')).createSync(recursive: true);
      io.File(p.join(home.path, '.config', 'flutter', 'settings'))
        ..createSync(recursive: true)
        ..writeAsStringSync('{"android-sdk": "$custom"}');

      expect(
        AndroidSdk.locate(
          environment: {'HOME': home.path},
          operatingSystem: 'linux',
        ),
        custom,
      );
    });
  });

  group('terminal', () {
    test('quotes what needs quoting', () {
      expect(
        TerminalRunner.commandLine(
          executable: '/Users/me/.shorebird/bin/shorebird',
          arguments: ['preview', '--release-version', '1.2.0+5'],
          workingDirectory: "/Users/me/My App's",
          windows: false,
        ),
        "cd '/Users/me/My App'\\''s' && /Users/me/.shorebird/bin/shorebird "
        'preview --release-version 1.2.0+5',
      );
    });

    test('sets variables for the command only', () {
      expect(
        TerminalRunner.commandLine(
          executable: 'shorebird',
          arguments: ['init'],
          workingDirectory: '/app',
          environment: {'ANDROID_HOME': '/Users/me/Library/Android/sdk'},
          windows: false,
        ),
        'cd /app && ANDROID_HOME=/Users/me/Library/Android/sdk shorebird init',
      );
    });
  });

  group('patch diagnostics', () {
    late ScratchProject folder;

    setUp(() async {
      folder = await ScratchProject.create(git: false);
      folder
        ..write('pubspec.yaml', '''
name: corner
dependencies:
  camera: ^0.10.0
''')
        ..write('pubspec.lock', 'packages:\n  path_provider:\n    x: y\n');
    });
    tearDown(() => folder.dispose());

    test('mark changed files, and plugins where they are declared', () {
      final project = ShorebirdProject(folder.root);
      final baseline = Baseline(
        appId: 'abc',
        version: '1.2.0+5',
        source: BaselineSource.gitRef,
        ref: 'v1.2.0+5',
        fingerprint: const Fingerprint({}),
        createdAt: DateTime(2026),
      );

      final diagnostics = PatchabilityService.diagnosticsFor(
        project,
        Patchability(
          baseline: baseline,
          changes: const [
            FingerprintChange(
              kind: ChangeKind.native,
              type: ChangeType.changed,
              name: 'ios/Podfile',
            ),
            FingerprintChange(
              kind: ChangeKind.native,
              type: ChangeType.removed,
              name: 'ios/Old.swift',
            ),
            FingerprintChange(
              kind: ChangeKind.plugin,
              type: ChangeType.changed,
              name: 'camera',
              before: '0.10.5 (hosted)',
              after: '0.11.0 (hosted)',
            ),
            FingerprintChange(
              kind: ChangeKind.plugin,
              type: ChangeType.added,
              name: 'path_provider',
            ),
          ],
        ),
      );

      String uri(String path) => Uri.file(p.join(folder.root, path)).toString();
      expect(diagnostics.keys, {
        uri('ios/Podfile'),
        uri('pubspec.yaml'),
        uri('pubspec.lock'),
      });
      expect(
        diagnostics[uri('pubspec.yaml')]?.single.message,
        'camera has native code and changed (0.10.5 → 0.11.0) since release '
        "1.2.0+5. A patch can't ship it: release a new version.",
      );
      expect(diagnostics[uri('pubspec.yaml')]?.single.startLine, 2);
      expect(
        PatchabilityService.declaringPackage(project, 'camera_android'),
        'camera',
      );
      expect(
        PatchabilityService.declaringPackage(project, 'path_provider'),
        isNull,
      );
      expect(diagnostics[uri('pubspec.lock')]?.single.startLine, 1);
    });
  });
}
