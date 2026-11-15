import 'dart:io' as io;

import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  const source = '''
name: playground
environment:
  sdk: ^3.14.0
dependencies:
  flutter:
    sdk: flutter
''';

  test('reads the Dart constraint and whether a Dart fits it', () {
    final pubspec = Pubspec.parse(source);

    expect(pubspec.dartConstraint, '^3.14.0');
    expect(pubspec.allowsDart('3.13.7'), isFalse);
    expect(pubspec.allowsDart('3.14.2'), isTrue);
    expect(const Pubspec().allowsDart('3.13.7'), isTrue);
  });

  test("lowers the constraint to a Dart's minor, keeping the quotes", () {
    expect(
      Pubspec.parse(source).withDartFloor(source, '3.13.7'),
      source.replaceFirst('^3.14.0', '^3.13.0'),
    );
    const quoted = "environment:\n  sdk: '>=3.14.0 <4.0.0'\n";
    expect(
      Pubspec.parse(quoted).withDartFloor(quoted, '3.13.7'),
      "environment:\n  sdk: '^3.13.0'\n",
    );
  });

  test("reads the Flutter and Dart in Shorebird's cache", () async {
    final root = await io.Directory.systemTemp.createTemp('shorebird_');
    addTearDown(() => root.deleteSync(recursive: true));
    io.File(p.join(root.path, 'bin', 'internal', 'flutter.version'))
      ..createSync(recursive: true)
      ..writeAsStringSync('abc123\n');
    io.File(
      p.join(root.path, 'bin', 'cache', 'flutter', 'abc123', 'bin', 'cache',
          'flutter.version.json'),
    )
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '{"frameworkVersion": "3.47.9", "dartSdkVersion": "3.13.7"}',
      );
    final executable = io.File(p.join(root.path, 'bin', 'shorebird'))
      ..writeAsStringSync('');

    expect(
      ShorebirdFlutter.resolve(executable.path),
      (flutter: '3.47.9', dart: '3.13.7'),
    );
    expect(ShorebirdFlutter.resolve(executable.path, revision: 'nope'), isNull);
  });

  test('finds the line that says why a build failed', () {
    expect(
      ShorebirdRunner.causeIn([
        'Resolving dependencies...',
        'The current Dart SDK version is 3.13.7.',
        'Because shorebird_playground requires SDK version ^3.14.0, version '
            'solving failed.',
        'Failed to update packages.',
      ]),
      startsWith('Because shorebird_playground requires'),
    );
    expect(
      ShorebirdRunner.causeIn([
        'FAILURE: Build failed with an exception.',
        '* What went wrong:',
        "A problem occurred configuring project ':app'.",
        '> SDK location not found.',
        '* Try:',
      ]),
      "A problem occurred configuring project ':app'. > SDK location not "
      'found.',
    );
    expect(ShorebirdRunner.causeIn(['all good']), isNull);
  });

  test('the next version bumps the build number, else the patch', () {
    expect(Pubspec.nextVersion('1.2.0+5'), '1.2.0+6');
    expect(Pubspec.nextVersion('1.2.0'), '1.2.1');
    expect(Pubspec.nextVersion('2.0.0-beta.1+3'), '2.0.0-beta.1+4');
    expect(Pubspec.nextVersion('not a version'), isNull);

    const source = 'name: app\nversion: 1.0.0+1\n';
    expect(
      Pubspec.parse(source).withVersion(source, '1.0.0+2'),
      'name: app\nversion: 1.0.0+2\n',
    );
  });

  test('the next version skips every version already released', () {
    ShorebirdRelease android(String version) => ShorebirdRelease(
          id: version.hashCode,
          appId: 'app',
          version: version,
          platforms: const ['android'],
          activePlatforms: const {'android'},
        );
    final releases = [android('1.0.0+2'), android('1.0.0+1')];

    expect(
      ReleasesService.takenPlatforms(releases, '1.0.0+1', ['android', 'ios']),
      ['android'],
    );
    expect(
      ReleasesService.nextFreeVersion(releases, '1.0.0+1', ['android']),
      '1.0.0+3',
    );
    expect(
      ReleasesService.nextFreeVersion(releases, '1.0.0+1', ['ios']),
      '1.0.0+2',
    );
    expect(
      ReleasesService.nextFreeVersion(releases, 'not a version', ['android']),
      isNull,
    );
  });
}
