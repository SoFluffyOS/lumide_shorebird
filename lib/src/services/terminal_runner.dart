import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';

/// Runs Shorebird commands that prompt or stream logs (init, login,
/// preview, doctor --fix) in a terminal, where the user can answer.
class TerminalRunner {
  TerminalRunner(this._context);

  final LumideContext _context;

  Future<void> run({
    required String name,
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    Map<String, String> environment = const {},
  }) async {
    final terminal = await _context.window.createTerminal(name: name);
    await terminal.sendText(
      commandLine(
        executable: executable,
        arguments: arguments,
        workingDirectory: workingDirectory,
        environment: environment,
        windows: io.Platform.isWindows,
      ),
    );
    await terminal.show();
  }

  /// `cd <folder> && <executable> <arguments>`, quoted for the shell.
  static String commandLine({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    required bool windows,
    Map<String, String> environment = const {},
  }) {
    if (windows) {
      String quote(String value) => '"${value.replaceAll('"', '`"')}"';
      final variables = [
        for (final MapEntry(:key, :value) in environment.entries)
          '\$env:$key = ${quote(value)}; ',
      ].join();
      return 'cd ${quote(workingDirectory)}; $variables& ${quote(executable)} '
          '${arguments.map(quote).join(' ')}';
    }

    String quote(String value) {
      if (RegExp(r'^[A-Za-z0-9_./=:+@%-]+$').hasMatch(value)) {
        return value;
      }
      return "'${value.replaceAll("'", r"'\''")}'";
    }

    final variables = [
      for (final MapEntry(:key, :value) in environment.entries)
        '$key=${quote(value)} ',
    ].join();
    return 'cd ${quote(workingDirectory)} && $variables${quote(executable)} '
        '${arguments.map(quote).join(' ')}';
  }
}
