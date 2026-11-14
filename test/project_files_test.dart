import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:test/test.dart';

void main() {
  group('shorebird.yaml', () {
    test('reads the app ID, flavors and settings', () {
      final yaml = ShorebirdYaml.parse('''
app_id: base-id
flavors:
  dev: dev-id
  prod: prod-id
auto_update: false
''');

      expect(yaml.problems, isEmpty);
      expect(yaml.appIdFor(null), 'base-id');
      expect(yaml.appIdFor('dev'), 'dev-id');
      expect(yaml.appIdFor('staging'), 'base-id');
      expect(yaml.autoUpdate, isFalse);
    });

    test('marks a mistyped key on its line, with the key it meant', () {
      final yaml = ShorebirdYaml.parse('app_id: x\nautoupdate: false\n');

      final problem = yaml.problems.single;
      expect(problem.message, contains('Did you mean auto_update?'));
      expect(
        (problem.startLine, problem.startColumn, problem.endColumn),
        (1, 0, 10),
      );
    });

    test('needs an app ID, and flavors with theirs', () {
      final yaml = ShorebirdYaml.parse('''
flavors:
  dev:
patch_verification: loose
base_url: not a url
''');

      expect(
        yaml.problems.map((problem) => problem.message),
        [
          contains('needs an app_id'),
          contains('Flavor dev needs its app ID'),
          contains('base_url must be'),
          contains('patch_verification must be'),
        ],
      );
    });

    test('says when it is not YAML', () {
      final yaml = ShorebirdYaml.parse('app_id: [x\n');

      expect(yaml.problems.single.message, contains('not valid YAML'));
    });
  });

  group('pubspec.yaml', () {
    const pubspec = '''
name: corner
version: 1.2.0+5
dependencies:
  flutter:
    sdk: flutter
  camera: ^0.10.0
dev_dependencies:
  lints: ^6.0.0
flutter:
  assets:
    - assets/
    - path: assets/dev/
      flavors: [dev]
''';

    test('reads the version, assets and dependency lines', () {
      final parsed = Pubspec.parse(pubspec);

      expect(parsed.version, '1.2.0+5');
      expect(parsed.isFlutter, isTrue);
      expect(parsed.assets, ['assets/', 'assets/dev/']);
      expect(parsed.dependencyLines, {'flutter': 3, 'camera': 5, 'lints': 7});
    });

    test('needs shorebird.yaml in its assets once Shorebird is set up', () {
      final problems = Pubspec.parse(
        pubspec,
        expectShorebirdAsset: true,
      ).problems;

      expect(problems.single.message, startsWith('Add shorebird.yaml'));
      expect(problems.single.startLine, 10);
      expect(problems.single.severity, LumideDiagnosticSeverity.error);
      expect(
        Pubspec.parse(
          pubspec.replaceFirst(
              '- assets/\n', '- assets/\n    - shorebird.yaml\n'),
          expectShorebirdAsset: true,
        ).problems,
        isEmpty,
      );
    });
  });
}
