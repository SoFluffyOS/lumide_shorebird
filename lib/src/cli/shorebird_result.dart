import 'dart:convert';

/// What a `shorebird --json` command answered: its one JSON line on stdout.
sealed class ShorebirdResult {
  const ShorebirdResult({this.cliVersion});

  /// The CLI's version, from the envelope's `meta`.
  final String? cliVersion;

  /// Reads the envelope from [stdout]. Without one, a run that exited 0
  /// succeeded, and any other failed before the CLI could answer (not
  /// installed, a crash): the last line of [stderr] says why.
  static ShorebirdResult parse(
    String stdout, {
    required int exitCode,
    String stderr = '',
  }) {
    for (final line in const LineSplitter().convert(stdout).reversed) {
      if (_envelope(line) case final envelope?) {
        return envelope;
      }
    }

    // Some commands, such as init, print no envelope when they succeed.
    if (exitCode == 0) {
      return const ShorebirdSuccess({});
    }

    final reason = const LineSplitter()
        .convert(stripAnsi(stderr))
        .map((line) => line.trim())
        .lastWhere((line) => line.isNotEmpty, orElse: () => '');
    return ShorebirdFailure(
      code: 'no_output',
      message: switch (reason) {
        '' => 'Shorebird stopped with exit code $exitCode.',
        _ => reason,
      },
      exitCode: exitCode,
    );
  }

  static ShorebirdResult? _envelope(String line) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('{')) {
      return null;
    }

    final Object? json;
    try {
      json = jsonDecode(trimmed);
    } on FormatException {
      return null;
    }

    final version = switch (json) {
      {'meta': {'version': final String version}} => version,
      _ => null,
    };
    return switch (json) {
      {'status': 'success', 'data': final Map<String, dynamic> data} =>
        ShorebirdSuccess(data, cliVersion: version),
      {'status': 'success'} => ShorebirdSuccess(const {}, cliVersion: version),
      {'status': 'error', 'error': final Map<String, dynamic> error} =>
        ShorebirdFailure(
          code: error['code'] as String? ?? 'error',
          message: error['message'] as String? ?? 'Shorebird failed.',
          hint: error['hint'] as String?,
          cliVersion: version,
        ),
      _ => null,
    };
  }
}

final class ShorebirdSuccess extends ShorebirdResult {
  const ShorebirdSuccess(this.data, {super.cliVersion});

  final Map<String, dynamic> data;
}

final class ShorebirdFailure extends ShorebirdResult {
  const ShorebirdFailure({
    required this.code,
    required this.message,
    this.hint,
    this.exitCode,
    super.cliVersion,
  });

  /// Shorebird's error code, such as `precondition_failed`, or `no_output`
  /// when it printed no envelope, or `cancelled`.
  final String code;
  final String message;
  final String? hint;
  final int? exitCode;

  /// The `--allow-…-diffs` flags the hint offers, for a patch Shorebird
  /// stopped because of native, asset or build-flag changes.
  List<String> get allowFlags => [
        for (final match
            in RegExp(r'--allow-[a-z-]+-diffs').allMatches(hint ?? ''))
          match.group(0) ?? '',
      ].where((flag) => flag.isNotEmpty).toSet().toList();

  /// The message, then the hint on its own paragraph.
  String get fullMessage => switch (hint) {
        final hint? when hint.trim().isNotEmpty => '$message\n\n$hint',
        _ => message,
      };
}

/// [text] without terminal colour codes.
String stripAnsi(String text) =>
    text.replaceAll(RegExp(r'\x1B\[[0-9;?]*[ -/]*[@-~]'), '');

/// Whether [version] is [minimum] or later, comparing dotted numbers.
bool isAtLeast(String? version, String minimum) {
  if (version == null) {
    return false;
  }

  List<int> parts(String value) => [
        for (final part in value.split(RegExp(r'[.+-]')).take(3))
          int.tryParse(part) ?? 0,
      ];
  final actual = parts(version);
  final wanted = parts(minimum);
  for (var index = 0; index < 3; index++) {
    final have = actual.elementAtOrNull(index) ?? 0;
    final want = wanted.elementAtOrNull(index) ?? 0;
    if (have != want) {
      return have > want;
    }
  }
  return true;
}
