import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:test/test.dart';

import 'support/editor_app.dart';

const _version = '1.2.0+5';

/// The newest Shorebird that stops an iOS patch for native changes, one
/// that only warns, and one whose dry run also lists them.
const _stops = '1.6.155';
const _warns = '1.6.158';
const _lists = '1.6.162';

const _skipped = ',"skipped_native_files":{"added":[],'
    '"changed":["Runner.app/Runner"],"removed":[]}';

void main() {
  group('native code after a patch that succeeded', () {
    NativeCheck check(
      String platform,
      String? cliVersion, [
      Map<String, dynamic> data = const {},
    ]) =>
        NativeCheck.of(
          ShorebirdSuccess(data, cliVersion: cliVersion),
          platform,
        );

    test('is the same where Shorebird stops a patch that changes it', () {
      expect(check('android', _lists), NativeCheck.same);
      expect(check('windows', _lists), NativeCheck.same);
      expect(check('ios', _stops), NativeCheck.same);
      expect(check('macos', _stops), NativeCheck.same);
    });

    test('is unknown on iOS and macOS once Shorebird only warns', () {
      for (final platform in ['ios', 'ios-framework', 'macos']) {
        expect(check(platform, _warns), NativeCheck.unknown);
        expect(check(platform, _lists), NativeCheck.unknown);
        expect(check(platform, null), NativeCheck.unknown);
      }
    });

    test('comes from the dry run, once it lists the files', () {
      const dryRun = {'dry_run': true};
      const skipped = {
        'dry_run': true,
        'skipped_native_files': {
          'added': ['a'],
          'changed': ['b'],
          'removed': <String>[],
        },
      };

      expect(check('ios', _warns, dryRun), NativeCheck.unknown);
      expect(check('ios', _lists, dryRun), NativeCheck.same);
      expect(check('ios', _lists, skipped), NativeCheck.changed);
      expect(
        NativeCheck.skippedFiles(const ShorebirdSuccess(skipped)),
        ['a', 'b'],
      );
    });
  });

  group(
    'in the editor',
    () {
      late EditorApp app;
      late ReleaseFlows flows;

      setUp(() async {
        app = await EditorApp.open(
          version: _version,
          files: {
            'shorebird.yaml': 'app_id: abc\n',
            'pubspec.yaml': 'name: app\n',
            'ios/Runner/AppDelegate.swift': 'released',
            'android/app/Main.kt': 'released',
          },
        );
        flows = ReleaseFlows(app.controller);
      });
      tearDown(() => app.dispose());

      /// A release for [platforms] whose [file] changed since, with
      /// Shorebird [cli], whose dry runs answer with [dryRun] in them.
      Future<void> change(
        String file, {
        required List<String> platforms,
        required String cli,
        String dryRun = '',
      }) async {
        String success(String data) =>
            '{"status":"success","data":{$data},"meta":{"version":"$cli"}}';
        final builds = platforms.map((name) => '"$name":{}').join(',');
        app.answer({
          '*releases*list*': success(
            '"releases":[{"id":1,"app_id":"abc","version":"$_version",'
            '"platforms":{$builds}}]',
          ),
          '*channels*list*': success('"channels":[{"name":"stable"}]'),
          '*patch*--dry-run*': success(
            '"dry_run":true,"link_percentage":98.5$dryRun',
          ),
          '*patch*': success('"patches":[{"patch_number":3}]'),
        });
        await app.compareWithTag(_version);
        app.folder.write('app/$file', 'changed since');
        await app.controller.patchability.refresh(app.project, appId: 'abc');
        expect(app.controller.patchability.of(app.project).needsRelease, true);

        app.context.window
          ..onConfirm = ((_) => true)
          ..onQuickPick = (items, placeholder) =>
              items.where((item) => !item.isSeparator).first;
      }

      bool needsRelease() =>
          app.controller.patchability.of(app.project).needsRelease;

      /// What the plugin showed as [kind], or as anything when it's empty.
      String shown(String kind) => [
            for (final shown in app.context.window.shown)
              if (shown.kind.startsWith(kind)) shown.text,
          ].join('\n');

      const swift = 'ios/Runner/AppDelegate.swift';
      const kotlin = 'android/app/Main.kt';

      test('an iOS patch that only warned still needs a release', () async {
        await change(swift, platforms: ['ios'], cli: _lists);

        await flows.patch();

        expect(shown('message'), contains('Patch 3 for $_version'));
        expect(shown('confirm'), contains('On iOS, Shorebird may not stop'));
        expect(shown('confirm'), contains('Check Patch'));
        expect(needsRelease(), isTrue);
      });

      test('an iOS patch a Shorebird that stops let through is Patchable',
          () async {
        await change(swift, platforms: ['ios'], cli: _stops);

        await flows.patch();

        expect(shown('confirm'), contains('stops the patch if they changed'));
        expect(needsRelease(), isFalse);
      });

      test('patching both takes the Android files only', () async {
        await change(kotlin, platforms: ['android', 'ios'], cli: _lists);
        app.folder.write('app/$swift', 'changed since');
        await app.controller.patchability.refresh(app.project, appId: 'abc');

        await flows.patch();

        final patchability = app.controller.patchability.of(app.project);
        expect(patchability.releaseChanges.single.name, swift);
      });

      test('Check Patch names the native files a patch leaves out', () async {
        await change(
          swift,
          platforms: ['ios'],
          cli: _lists,
          dryRun: _skipped,
        );

        await flows.checkPatch();

        expect(shown(''), contains('without it: Runner.app/Runner.'));
        expect(shown(''), isNot(contains('nothing blocks a patch')));
        expect(needsRelease(), isTrue);
      });

      test('a clean Check Patch makes the code Patchable again', () async {
        await change(swift, platforms: ['ios'], cli: _lists);

        await flows.checkPatch();

        expect(
          shown('message info'),
          'iOS: nothing blocks a patch. It shares 98.5% of its code with the '
          'release.',
        );
        expect(needsRelease(), isFalse);
      });

      test("Check Patch says when Shorebird can't tell", () async {
        await change(swift, platforms: ['ios'], cli: _warns);

        await flows.checkPatch();

        expect(shown(''), contains('run Shorebird: Update'));
        expect(needsRelease(), isTrue);
      });
    },
    testOn: '!windows',
  );
}
