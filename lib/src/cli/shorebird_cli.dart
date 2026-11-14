import 'dart:async';
import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/cli/android_sdk.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:path/path.dart' as p;

/// Runs the `shorebird` CLI with `--json`, through Lumide's shell.
class ShorebirdCli {
  ShorebirdCli(this._shell, {String? home})
      : _home = home ?? io.Platform.environment['HOME'] ?? '' {
    _subscriptions = [
      _shell.onStdout((pid, data) => _deliver(pid, (run) {
            run.stdout.write(data);
          })),
      _shell.onStderr((pid, data) => _deliver(pid, (run) {
            run.addStderr(data);
          })),
      _shell.onExit((pid, exitCode) => _deliver(pid, (run) {
            _runs.remove(pid);
            run.exit(exitCode);
          })),
    ];
  }

  final LumideShell _shell;
  final String _home;
  final _runs = <int, _Run>{};

  /// Events for a pid [start] hasn't registered yet: a process can print
  /// before `spawn` answers with its pid.
  final _early = <int, List<void Function(_Run run)>>{};
  var _starting = 0;

  void _deliver(int pid, void Function(_Run run) event) {
    if (_runs[pid] case final run?) {
      event(run);
      return;
    }
    if (_starting > 0) {
      _early.putIfAbsent(pid, () => []).add(event);
    }
  }

  late final List<LumideDisposable> _subscriptions;

  /// Variables Shorebird needs that Lumide's environment may lack, such as
  /// `ANDROID_HOME` for its Gradle runs.
  late final Map<String, String> environment = AndroidSdk.environment();

  /// The `shorebird.path` setting, when set.
  String? configuredPath;

  String? _executable;

  /// The executable found by [locate].
  String? get executable => _executable;

  /// Finds `shorebird`: the setting, then `PATH`, then the default install
  /// in `~/.shorebird/bin`. Null when it isn't installed.
  Future<String?> locate() async {
    if (configuredPath case final path? when path.trim().isNotEmpty) {
      return _executable = switch (io.File(path.trim()).existsSync()) {
        true => path.trim(),
        false => null,
      };
    }

    final finder = switch (io.Platform.isWindows) {
      true => 'where',
      false => 'which',
    };
    try {
      final found = await _shell.run(finder, ['shorebird']);
      final lines = found.stdout
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();
      // On Windows, `where` also lists the sh script next to the .bat.
      final path = switch (io.Platform.isWindows) {
            true => lines
                .where((line) =>
                    line.toLowerCase().endsWith('.bat') ||
                    line.toLowerCase().endsWith('.exe'))
                .firstOrNull,
            false => lines.firstOrNull,
          } ??
          '';
      if (found.exitCode == 0 && path.isNotEmpty) {
        return _executable = path;
      }
    } catch (_) {}

    final name = switch (io.Platform.isWindows) {
      true => 'shorebird.bat',
      false => 'shorebird',
    };
    final installed = p.join(_home, '.shorebird', 'bin', name);
    if (io.File(installed).existsSync()) {
      return _executable = installed;
    }
    return _executable = null;
  }

  /// Runs `shorebird --json <arguments>` in [workingDirectory] and reads its
  /// answer.
  Future<ShorebirdResult> run(
    List<String> arguments, {
    required String workingDirectory,
  }) async {
    final executable = _executable ?? await locate();
    if (executable == null) {
      return notInstalled;
    }

    try {
      final result = await _shell.run(
        executable,
        ['--json', ...arguments],
        workingDirectory: workingDirectory,
        environment: environment,
      );
      return ShorebirdResult.parse(
        result.stdout,
        exitCode: result.exitCode,
        stderr: result.stderr,
      );
    } catch (error) {
      return ShorebirdFailure(code: 'no_output', message: '$error');
    }
  }

  /// Starts `shorebird --json <arguments>` for a long run, such as a build.
  /// Its human output, on stderr, goes to [onOutput].
  Future<ShorebirdProcess?> start(
    List<String> arguments, {
    required String workingDirectory,
    void Function(String text)? onOutput,
  }) async {
    final executable = _executable ?? await locate();
    if (executable == null) {
      return null;
    }

    final run = _Run(onOutput);
    _starting++;
    final int pid;
    try {
      pid = await _shell.spawn(
        executable,
        ['--json', ...arguments],
        workingDirectory: workingDirectory,
        environment: environment,
      );
    } finally {
      _starting--;
    }

    _runs[pid] = run;
    for (final event in _early.remove(pid) ?? const []) {
      event(run);
    }
    if (_starting == 0) {
      _early.clear();
    }
    return ShorebirdProcess._(pid, run.done.future, () => _shell.kill(pid));
  }

  static const notInstalled = ShorebirdFailure(
    code: 'not_installed',
    message: 'Shorebird is not installed.',
    hint: 'Install it from docs.shorebird.dev, or set shorebird.path.',
  );

  /// Stops listening, and stops the runs still going: a build must not
  /// outlive the plugin that shows its progress.
  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      subscription.dispose();
    }
    final running = Map.of(_runs);
    _runs.clear();
    _early.clear();
    for (final MapEntry(key: pid, value: run) in running.entries) {
      run.exit(-1);
      try {
        await _shell.kill(pid);
      } catch (_) {}
    }
  }
}

/// A `shorebird` run started by [ShorebirdCli.start].
class ShorebirdProcess {
  ShorebirdProcess._(this.pid, this.result, this._kill);

  final int pid;

  /// The run's answer, once it exits.
  final Future<ShorebirdResult> result;
  final Future<bool> Function() _kill;

  var _cancelled = false;
  bool get cancelled => _cancelled;

  Future<void> cancel() async {
    _cancelled = true;
    await _kill();
  }
}

class _Run {
  _Run(this.onOutput);

  final void Function(String text)? onOutput;
  final stdout = _Tail(1024 * 1024);
  final stderr = _Tail(64 * 1024);
  final done = Completer<ShorebirdResult>();

  void addStderr(String data) {
    stderr.write(data);
    onOutput?.call(data);
  }

  void exit(int exitCode) {
    if (done.isCompleted) {
      return;
    }
    done.complete(
      ShorebirdResult.parse(
        stdout.toString(),
        exitCode: exitCode,
        stderr: stderr.toString(),
      ),
    );
  }
}

/// The last [limit] characters written: a build prints for minutes, and only
/// its end (the JSON envelope, the error) matters.
class _Tail {
  _Tail(this.limit);

  final int limit;
  var _text = '';

  void write(String data) {
    _text += data;
    if (_text.length > limit * 2) {
      _text = _text.substring(_text.length - limit);
    }
  }

  @override
  String toString() => switch (_text.length > limit) {
        true => _text.substring(_text.length - limit),
        false => _text,
      };
}
