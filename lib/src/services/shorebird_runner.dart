import 'dart:async';
import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/cli/shorebird_cli.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/project/shorebird_project.dart';

/// Runs Shorebird's long commands (release, patch, a dry run) with progress
/// in the status bar and the CLI's output in a "Shorebird" output channel.
class ShorebirdRunner {
  ShorebirdRunner(this._context, this._cli);

  final LumideContext _context;
  final ShorebirdCli _cli;
  LumideOutputChannel? _output;
  final _busy = <String>{};

  /// The line that says why the last run failed, from its output: pub's
  /// "Because …", Gradle's "What went wrong", an error line.
  String? lastCause;

  /// Whether a run is going in [project].
  bool isBusy(ShorebirdProject project) => _busy.contains(project.root);

  /// Whether a run is going in any project.
  bool get isRunning => _busy.isNotEmpty;

  Future<LumideOutputChannel> output() async =>
      _output ??= await _context.window.createOutputChannel('Shorebird');

  /// Runs `shorebird <arguments>` in [project], titled [title]. After a
  /// build ([build]), lets the project's own Flutter set up its packages
  /// again. [onOutput] sees the CLI's output as it comes.
  Future<ShorebirdResult> run(
    ShorebirdProject project, {
    required String title,
    required List<String> arguments,
    bool build = true,
    void Function(String text)? onOutput,
  }) async {
    if (!_busy.add(project.root)) {
      return const ShorebirdFailure(
        code: 'busy',
        message: 'Shorebird is already building this app.',
      );
    }

    try {
      final channel = await output();
      await channel.appendLine('');
      await channel.appendLine('\$ shorebird ${arguments.join(' ')}');
      await channel.show(preserveFocus: true);

      final result = await _context.window.withProgress(
        title: title,
        cancellable: true,
        task: (progress) =>
            _run(project, arguments, channel, progress, onOutput),
      );
      if (build) {
        await _restorePackages(project, channel);
      }
      return result;
    } finally {
      _busy.remove(project.root);
    }
  }

  Future<ShorebirdResult> _run(
    ShorebirdProject project,
    List<String> arguments,
    LumideOutputChannel channel,
    LumideProgress progress,
    void Function(String text)? onOutput,
  ) async {
    var lastReport = DateTime.fromMillisecondsSinceEpoch(0);
    final tail = <String>[];
    lastCause = null;
    final process = await _cli.start(
      arguments,
      workingDirectory: project.root,
      onOutput: (text) {
        final clean = stripAnsi(text).replaceAll('\r', '\n');
        unawaited(channel.append(clean));
        onOutput?.call(clean);
        tail.addAll(clean.split('\n').where((line) => line.trim().isNotEmpty));
        if (tail.length > 200) {
          tail.removeRange(0, tail.length - 200);
        }

        final now = DateTime.now();
        final line = clean
            .split('\n')
            .map((line) => line.trim())
            .lastWhere((line) => line.isNotEmpty, orElse: () => '');
        if (line.isEmpty ||
            now.difference(lastReport) < const Duration(milliseconds: 300)) {
          return;
        }
        lastReport = now;
        unawaited(progress.report(message: line));
      },
    );
    if (process == null) {
      return ShorebirdCli.notInstalled;
    }

    progress.onCancel(() => unawaited(process.cancel()));
    if (progress.isCancelled) {
      await process.cancel();
    }
    final result = await process.result;
    if (result is ShorebirdFailure) {
      lastCause = causeIn(tail);
    }
    if (process.cancelled) {
      return const ShorebirdFailure(code: 'cancelled', message: 'Stopped.');
    }
    return result;
  }

  /// The line of [lines], a failed build's output, that says why.
  static String? causeIn(List<String> lines) {
    final trimmed = [for (final line in lines) line.trim()];
    for (final (index, line) in trimmed.indexed) {
      if (line.startsWith('Because ') && line.contains('failed')) {
        return line;
      }
      if (line == '* What went wrong:') {
        return [
          for (final next in trimmed.skip(index + 1).take(3))
            if (!next.startsWith('*') && next.isNotEmpty) next,
        ].join(' ');
      }
    }
    final error = trimmed.lastWhere(
      (line) =>
          RegExp(r'^(error|Error|ERROR)\b').hasMatch(line) ||
          line.contains(': error:'),
      orElse: () => '',
    );
    return switch (error) {
      '' => null,
      _ => error,
    };
  }

  /// Shorebird builds with its own Flutter, which leaves the project's
  /// packages pointing at it; `pub get` with the project's Flutter puts the
  /// analyzer back on the right SDK.
  Future<void> _restorePackages(
    ShorebirdProject project,
    LumideOutputChannel channel,
  ) async {
    if (!io.File(project.pubspecPath).existsSync()) {
      return;
    }
    try {
      final result = await _context.sdks.run(
        LumideSdkResolveRequest(
          kind: LumideSdkKind.flutter,
          workspacePath: project.workspaceFolder ?? project.root,
        ),
        ['pub', 'get'],
        workingDirectory: project.root,
      );
      if (result.exitCode != 0) {
        await channel.appendLine(
          'flutter pub get failed after the build: ${result.stderr.trim()}',
        );
      }
    } catch (error) {
      await channel
          .appendLine('flutter pub get failed after the build: $error');
    }
  }

  Future<void> dispose() async {
    await _output?.dispose();
  }
}
