import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:test/test.dart';

import 'support/git_repo.dart';

void main() {
  late ScratchProject folder;

  setUp(() async => folder = await ScratchProject.create(git: false));
  tearDown(() => folder.dispose());

  test('reads Flutter run configurations from both launch.json files', () {
    folder
      ..write('.sofluffy/lumide/launch.json', r'''
{
  "version": 1,
  "configurations": [
    {
      "name": "Dev",
      "provider": "lumide_flutter.flutter",
      "config": {
        "target": "${workspaceFolder}/lib/main_dev.dart",
        "flavor": "dev",
        "toolArgs": ["--dart-define", "API=dev", "--dart-define-from-file=env/dev.json"]
      }
    },
    { "name": "Server", "provider": "lumide_serverpod.serverpod", "config": {} }
  ]
}
''')
      ..write('.vscode/launch.json', r'''
{
  // VS Code allows comments
  "configurations": [
    {
      "name": "Prod",
      "type": "dart",
      "request": "launch",
      "program": "lib/main.dart",
      "toolArgs": ["--flavor", "prod", "-D", "API=prod"],
    },
    { "name": "Tests", "type": "dart", "request": "launch", "program": "test/app_test.dart" },
  ],
}
''');

    final profiles = BuildProfile.read(folder.root);

    expect(profiles.map((profile) => profile.name), ['Default', 'Dev', 'Prod']);
    expect(profiles[1].arguments, [
      '--flavor',
      'dev',
      '--target',
      'lib/main_dev.dart',
      '--dart-define=API=dev',
      '--dart-define-from-file=env/dev.json',
    ]);
    expect(profiles[2].arguments, [
      '--flavor',
      'prod',
      '--dart-define=API=prod',
    ]);
    expect(
        profiles[1].summary,
        'flavor dev · lib/main_dev.dart · defines API · '
        'defines from env/dev.json');
  });

  test('a build that matches one already listed appears once', () {
    folder.write('.vscode/launch.json', '''
{"configurations": [
  {"name": "Main", "type": "dart", "request": "launch", "program": "lib/main.dart"}
]}
''');

    expect(BuildProfile.read(folder.root).map((profile) => profile.name), [
      'Default',
    ]);
  });

  test('a run configuration of another app in the folder is left out', () {
    folder.write('.vscode/launch.json', r'''
{"configurations": [
  {"name": "Other", "type": "dart", "request": "launch",
   "program": "${workspaceFolder}/../other/lib/main.dart"}
]}
''');

    expect(BuildProfile.read(folder.root), [BuildProfile.standard]);
  });

  test('keeps the build through JSON, and fills in a flavor', () {
    const profile = BuildProfile(
      name: 'Dev',
      target: 'lib/main_dev.dart',
      dartDefines: ['API=dev'],
    );

    final restored = BuildProfile.fromJson(profile.toJson());

    expect(restored?.sameBuild(profile), isTrue);
    expect(profile.withFlavor('dev').flavor, 'dev');
    expect(
      const BuildProfile(name: 'Prod', flavor: 'prod').withFlavor('dev').flavor,
      'prod',
    );
  });

  test('strips comments and trailing commas outside strings', () {
    expect(
      stripJsonComments('{"a": "http://x", /* b */ "c": [1,],}'),
      '{"a": "http://x",  "c": [1]}',
    );
  });
}
