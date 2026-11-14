import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:path/path.dart' as p;

/// A scratch project folder, a git repository when [git] is true.
class ScratchProject {
  ScratchProject._(this.root);

  /// A folder inside a scratch repository, to run git in.
  factory ScratchProject.at(String root) = ScratchProject._;

  final String root;

  static Future<ScratchProject> create({bool git = true}) async {
    final directory = await io.Directory.systemTemp.createTemp('shorebird_');
    final project = ScratchProject._(directory.resolveSymbolicLinksSync());
    if (git) {
      await project.run(['init', '-q', '-b', 'main']);
    }
    return project;
  }

  void write(String path, String content) {
    final file = io.File(p.join(root, path));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  void delete(String path) => io.File(p.join(root, path)).deleteSync();

  /// Git in [root], as the plugin runs it through Lumide's shell.
  GitRun get git => (arguments, {stdin}) => run(arguments, stdin: stdin);

  Future<ProcessResult> run(List<String> arguments, {String? stdin}) async {
    final process = await io.Process.start(
      'git',
      [
        '-c',
        'user.name=Test',
        '-c',
        'user.email=test@example.com',
        '-c',
        'commit.gpgsign=false',
        '-c',
        'tag.gpgsign=false',
        ...arguments,
      ],
      workingDirectory: root,
    );
    if (stdin != null) {
      process.stdin.write(stdin);
    }
    await process.stdin.close();
    final stdout =
        process.stdout.transform(const io.SystemEncoding().decoder).join();
    final stderr =
        process.stderr.transform(const io.SystemEncoding().decoder).join();
    return ProcessResult(
      exitCode: await process.exitCode,
      stdout: await stdout,
      stderr: await stderr,
    );
  }

  Future<void> commit(String message) async {
    await run(['add', '-A']);
    await run(['commit', '-q', '-m', message]);
  }

  void dispose() => io.Directory(root).deleteSync(recursive: true);
}
