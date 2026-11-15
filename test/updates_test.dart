import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/git_repo.dart';

void main() {
  test('an update is a newer version than the installed one', () {
    expect(
      UpdatesService.newer(current: '1.6.140', latest: '1.6.141'),
      (current: '1.6.140', latest: '1.6.141'),
    );
    expect(UpdatesService.newer(current: '1.6.140', latest: '1.6.140'), isNull);
    expect(UpdatesService.newer(current: '1.6.141', latest: '1.6.140'), isNull);
    expect(UpdatesService.newer(current: '1.6.140', latest: null), isNull);
    expect(UpdatesService.versionIn('name: shorebird_cli\nversion: 1.6.140\n'),
        '1.6.140');
  });

  group('check', () {
    late ScratchProject origin;
    late ScratchProject install;
    late String executable;

    setUp(() async {
      origin = await ScratchProject.create();
      await origin.run(['checkout', '-q', '-b', 'stable']);
      origin.write('packages/shorebird_cli/pubspec.yaml', 'version: 1.6.140\n');
      origin.write('bin/shorebird', '#!/bin/sh\n');
      await origin.commit('1.6.140');

      install = await ScratchProject.create(git: false);
      await install.run(['clone', '-q', '-b', 'stable', origin.root, 'sb']);

      final links = await io.Directory.systemTemp.createTemp('shorebird_bin_');
      addTearDown(() => links.delete(recursive: true));
      executable = p.join(links.path, 'shorebird');
      io.Link(executable).createSync(p.join(install.root, 'sb/bin/shorebird'));
    });

    tearDown(() {
      origin.dispose();
      install.dispose();
    });

    test('finds the version stable has moved to', () async {
      final updates = UpdatesService(_Shell());
      expect(await updates.check(executable), isNull);

      origin.write('packages/shorebird_cli/pubspec.yaml', 'version: 1.6.141\n');
      await origin.commit('1.6.141');

      expect(
        await updates.check(executable),
        (current: '1.6.140', latest: '1.6.141'),
      );
      expect(updates.available?.latest, '1.6.141');
    });

    test('leaves the checkout alone while Shorebird updates it', () async {
      origin.write('packages/shorebird_cli/pubspec.yaml', 'version: 1.6.141\n');
      await origin.commit('1.6.141');
      final updates = UpdatesService(_Shell())..updatingSince = DateTime.now();

      expect(await updates.check(executable), isNull);

      updates.updatingSince = DateTime.now().subtract(
        UpdatesService.updateTimeout,
      );
      expect(await updates.check(executable), isNotNull);
    });

    test('leaves an install off stable alone', () async {
      await ScratchProject.at(p.join(install.root, 'sb'))
          .run(['checkout', '-q', '-b', 'main']);
      origin.write('packages/shorebird_cli/pubspec.yaml', 'version: 1.6.141\n');
      await origin.commit('1.6.141');

      expect(await UpdatesService(_Shell()).check(executable), isNull);
    });
  });
}

/// Runs commands for real, as Lumide's shell does.
class _Shell implements LumideShell {
  @override
  Future<ProcessResult> run(
    String command,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdin,
  }) async {
    final result = await io.Process.run(command, arguments,
        workingDirectory: workingDirectory);
    return ProcessResult(
      exitCode: result.exitCode,
      stdout: '${result.stdout}',
      stderr: '${result.stderr}',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
