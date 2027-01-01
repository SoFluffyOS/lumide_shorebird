import 'dart:convert';

import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/editor_app.dart';
import 'support/git_repo.dart';

const _version = '1.2.0+5';

void main() {
  ShorebirdRelease release({
    required bool? supportsAssets,
    List<String> platforms = const ['android', 'ios'],
  }) =>
      ShorebirdRelease(
        id: 1,
        appId: 'abc',
        version: _version,
        platforms: platforms,
        supportsAssets: supportsAssets,
      );

  FingerprintChange asset(
    String name, [
    ChangeType type = ChangeType.changed,
  ]) =>
      FingerprintChange(kind: ChangeKind.asset, type: type, name: name);

  group('a release', () {
    test('says whether its patches carry assets, and an old CLI does not', () {
      ShorebirdRelease? read(String field) => ShorebirdRelease.fromJson(
            jsonDecode(
              '{"id":1,"app_id":"abc","version":"$_version",'
              '"platforms":{"android":{},"macos":{}}$field}',
            ),
          );

      final carries = read(',"supports_assets":true');
      expect(carries?.carriesAssets('android'), isTrue);
      expect(carries?.carriesAssets('macos'), isFalse);
      expect(
        read(',"supports_assets":false')?.carriesAssets('android'),
        isFalse,
      );
      expect(read('')?.supportsAssets, isNull);
    });

    test('is kept as Shorebird listed it, and rewritten only when it changed',
        () async {
      final folder = await ScratchProject.create(git: false);
      addTearDown(folder.dispose);
      final path = p.join(folder.root, 'store.json');
      final store = BaselineStore(path);

      final old = release(supportsAssets: null);
      expect(await store.keepReleases('/app', [old]), isTrue);
      expect(await store.keepReleases('/app', [old]), isFalse);
      final updated = release(supportsAssets: true);
      expect(await store.keepReleases('/app', [updated]), isTrue);

      final reloaded = BaselineStore(path);
      expect(
        reloaded.release('/app', 'abc', _version)?.toJson(),
        updated.toJson(),
      );
      expect(await reloaded.keepReleases('/app', [updated]), isFalse);
      expect(reloaded.release('/app', 'abc', '9.9.9'), isNull);
    });
  });

  group('an asset change', () {
    Patchability compared(
      ShorebirdRelease? release, {
      String yaml = 'app_id: abc\n',
      String pubspec = 'name: app\n',
    }) =>
        Patchability(
          release: release,
          yaml: ShorebirdYaml.parse(yaml),
          pubspec: Pubspec.parse(pubspec),
        );

    test('ships with a patch when the release takes assets', () {
      final patchability = compared(release(supportsAssets: true));

      expect(patchability.ships(asset('a.png')), isTrue);
      expect(patchability.ships(asset('new.png', ChangeType.added)), isTrue);
      expect(patchability.leftOutNote(asset('a.png')), isNull);
    });

    test('stays out of a release that takes none, and says what would help',
        () {
      final older = compared(release(supportsAssets: false));
      final oldCli = compared(release(supportsAssets: null));
      final desktop = compared(
        release(supportsAssets: true, platforms: ['macos']),
      );

      for (final patchability in [older, oldCli, desktop]) {
        expect(patchability.ships(asset('a.png')), isFalse);
      }
      expect(older.leftOutNote(asset('a.png')), contains('Flutter 3.50.2'));
      expect(oldCli.leftOutNote(asset('a.png')), contains('Shorebird: Update'));
      expect(
        desktop.leftOutNote(asset('a.png')),
        contains('Android and iOS only'),
      );
    });

    test('names the platforms when a patch ships it to only some', () {
      final patchability = compared(
        release(supportsAssets: true, platforms: ['android', 'ios', 'macos']),
      );

      expect(patchability.ships(asset('a.png')), isTrue);
      expect(
        patchability.leftOutNote(asset('a.png')),
        'A patch ships it on Android and iOS, not on macOS.',
      );
    });

    test('claims nothing before Shorebird listed the release', () {
      expect(
        compared(null).leftOutNote(asset('a.png')),
        contains('Check Patch'),
      );
    });

    test('of a new font needs a release; a changed font ships', () {
      final patchability = compared(
        release(supportsAssets: true),
        pubspec: '''
name: app
flutter:
  fonts:
    - family: Nunito
      fonts:
        - asset: fonts/Nunito.ttf
''',
      );

      expect(patchability.ships(asset('fonts/Nunito.ttf')), isTrue);
      expect(
        patchability.leftOutNote(asset('fonts/Nunito.ttf', ChangeType.added)),
        contains("can't add a font"),
      );
    });

    test('ignored in shorebird.yaml, or removed, stays out', () {
      final patchability = compared(
        release(supportsAssets: true),
        yaml: 'app_id: abc\nassets:\n  ignore: ["*.mp4"]\n',
      );

      expect(
        patchability.leftOutNote(asset('assets/intro.mp4')),
        contains('shorebird.yaml'),
      );
      expect(patchability.ships(asset('a.png', ChangeType.removed)), isFalse);
    });
  });

  group('shorebird.yaml', () {
    test('takes the keys Shorebird added for assets, crashes and Flutter', () {
      final yaml = ShorebirdYaml.parse('''
app_id: abc
crash_reporting: true
flutter_version: 3.50.4
assets:
  ignore:
    - "*.mp4"
    - assets/maps/**
  warn_size_bytes: 1048576
  max_size_bytes: 5242880
''');

      expect(yaml.problems, isEmpty);
      expect(yaml.ignoredAssets, ['*.mp4', 'assets/maps/**']);
    });

    test('marks what Shorebird would reject under assets', () {
      final yaml = ShorebirdYaml.parse('''
app_id: abc
crash_reporting: maybe
assets:
  ignored: ["*.mp4"]
  max_size_bytes: 5MB
  ignore: "*.mp4"
''');

      expect(yaml.problems.map((problem) => problem.message), [
        contains('crash_reporting must be'),
        contains('Did you mean ignore?'),
        contains('max_size_bytes must be'),
        contains('ignore must be a list'),
      ]);
    });

    test('matches ignore globs the way Shorebird does', () {
      bool ignores(String glob, String asset) =>
          ShorebirdYaml(ignoredAssets: [glob]).ignoresAsset(asset);

      expect(ignores('*.mp4', 'intro.mp4'), isTrue);
      expect(ignores('*.mp4', 'assets/video/intro.mp4'), isTrue);
      expect(ignores('*.mp4', 'assets/intro.mp4.png'), isFalse);
      expect(ignores('assets/maps/**', 'assets/maps/eu/fr.json'), isTrue);
      expect(ignores('assets/maps/**', 'packages/x/assets/maps/a'), isFalse);
      expect(ignores('assets/*.png', 'assets/a.png'), isTrue);
      expect(ignores('assets/*.png', 'assets/2.0x/a.png'), isFalse);
      expect(ignores('assets/**/a.png', 'assets/a.png'), isTrue);
      expect(ignores('assets/**/a.png', 'assets/x/y/a.png'), isTrue);
      expect(ignores('assets/?.png', 'assets/ab.png'), isFalse);
      expect(ignores('', 'a.png'), isFalse);
    });
  });

  group(
    'in the editor',
    () {
      late EditorApp app;

      /// Lists the release with [field] in it.
      void answer(String field) => app.answer({
            '*': '{"status":"success","data":{"releases":[{"id":1,'
                '"app_id":"abc","version":"$_version","platforms":'
                '{"android":{}},"platform_statuses":{"android":"active"}'
                '$field}]},"meta":{"version":"1.6.162"}}',
          });

      setUp(() async {
        app = await EditorApp.open(
          version: _version,
          files: {
            'shorebird.yaml': 'app_id: abc\n',
            'pubspec.yaml': '''
name: app
flutter:
  assets:
    - shorebird.yaml
    - assets/
''',
            'assets/a.png': 'released',
          },
        );
      });
      tearDown(() => app.dispose());

      /// A release picked before the plugin knew about assets, whose asset
      /// changed since.
      Future<void> openWithChangedAsset() async {
        await app.compareWithTag(_version);
        app.folder.write('app/assets/a.png', 'changed since');
        await app.controller.cli.locate();
        await app.controller.refresh(app.project);
      }

      test('an earlier release learns that its patches carry assets', () async {
        answer(',"supports_assets":true');
        await openWithChangedAsset();

        await app.tooltip(contains('1 asset change ships with a patch.'));
        expect(app.context.statusBar.text, 'Patchable');
        expect(app.notes, isEmpty);
      });

      test('updating Shorebird turns the note into a shipped asset', () async {
        answer('');
        await openWithChangedAsset();

        await app.tooltip(contains('1 asset change stays out of a patch.'));
        expect(app.notes.single, contains('Shorebird: Update'));

        answer(',"supports_assets":true');
        await app.controller.shorebirdUpdated();

        await app.tooltip(contains('1 asset change ships with a patch.'));
        expect(app.notes, isEmpty);
      });

      Future<void> patchCleanly() => app.controller.patchability.adoptFiles(
            app.project,
            appId: 'abc',
            version: _version,
            platforms: ['android'],
            everyPlatform: true,
          );

      test('a patch that shipped assets leaves them changed since the release',
          () async {
        answer(',"supports_assets":true');
        await openWithChangedAsset();
        await app.tooltip(contains('ships with a patch'));

        await patchCleanly();

        final patchability = app.controller.patchability.of(app.project);
        expect(patchability.assetChanges.single.name, 'assets/a.png');
      });

      test('a clean patch of a release without assets adopts them', () async {
        answer(',"supports_assets":false');
        await openWithChangedAsset();
        await app.tooltip(contains('stays out of a patch'));

        await patchCleanly();

        final patchability = app.controller.patchability.of(app.project);
        expect(patchability.changes, isEmpty);
      });
    },
    testOn: '!windows',
  );
}
