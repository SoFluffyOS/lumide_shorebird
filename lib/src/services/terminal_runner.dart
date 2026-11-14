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
  }) async {
    final terminal = await _context.window.createTerminal(name: name);
    await terminal.sendText(
      commandLine(
        executable: executable,
        arguments: arguments,
        workingDirectory: workingDirectory,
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
  }) {
    if (windows) {
      String quote(String value) => '"${value.replaceAll('"', '`"')}"';
      return 'cd ${quote(workingDirectory)}; & ${quote(executable)} '
          '${arguments.map(quote).join(' ')}';
    }

    String quote(String value) {
      if (RegExp(r'^[A-Za-z0-9_./=:+@%-]+$').hasMatch(value)) {
        return value;
      }
      return "'${value.replaceAll("'", r"'\''")}'";
    }

    return 'cd ${quote(workingDirectory)} && ${quote(executable)} '
        '${arguments.map(quote).join(' ')}';
  }
}
