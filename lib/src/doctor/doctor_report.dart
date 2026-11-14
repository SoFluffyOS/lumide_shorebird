import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:path/path.dart' as p;

/// `shorebird doctor --json` issues, placed on the files they are about.
class DoctorReport {
  const DoctorReport(this.diagnostics, {this.unplaced = const []});

  /// Diagnostics by absolute path.
  final Map<String, List<LumideDiagnostic>> diagnostics;

  /// Issues about no file in the project, such as an old Shorebird.
  final List<String> unplaced;

  int get count =>
      diagnostics.values.fold(0, (sum, list) => sum + list.length) +
      unplaced.length;

  /// Messages the plugin checks itself, live, so doctor's copy is left out.
  static const _checkedHere = [
    'No shorebird.yaml found in pubspec.yaml assets'
  ];

  /// Places the issues in [data], doctor's JSON, for the project at
  /// [projectRoot]. Issues that name no file are [unplaced].
  static DoctorReport from(Map<String, dynamic> data, String projectRoot) {
    final validators = switch (data['validators']) {
      final List validators => validators,
      _ => const [],
    };

    final diagnostics = <String, List<LumideDiagnostic>>{};
    final unplaced = <String>[];
    for (final validator in validators) {
      final issues = switch (validator) {
        {'issues': final List issues} => issues,
        _ => const [],
      };
      for (final issue in issues) {
        if (issue case {'message': final String message}) {
          if (_checkedHere.any(message.contains)) {
            continue;
          }
          final severity = switch (issue['severity']) {
            'error' => LumideDiagnosticSeverity.error,
            _ => LumideDiagnosticSeverity.warning,
          };
          final path = fileIn(message, projectRoot);
          if (path == null) {
            unplaced.add(message);
            continue;
          }
          diagnostics.putIfAbsent(path, () => []).add(
                LumideDiagnostic(
                  message: '$message Fix it with Shorebird: Fix with Doctor.',
                  startLine: lineFor(message, path),
                  severity: severity,
                  source: 'shorebird doctor',
                ),
              );
        }
      }
    }
    return DoctorReport(diagnostics, unplaced: unplaced);
  }

  /// The first existing file [message] names, absolute.
  static String? fileIn(String message, String projectRoot) {
    final candidates = RegExp(
      r'''[^\s'"`(]+\.(?:xml|pbxproj|entitlements|gradle|kts|yaml|lock|plist)''',
    ).allMatches(message);
    for (final match in candidates) {
      final name = match.group(0) ?? '';
      final path = switch (p.isAbsolute(name)) {
        true => name,
        false => p.normalize(p.join(projectRoot, name)),
      };
      if (io.File(path).existsSync()) {
        return path;
      }
    }
    return null;
  }

  /// The line of [path] the issue is about: the first line with a
  /// `FLUTTER_` override or the `keepDebugSymbols` call it names.
  static int lineFor(String message, String path) {
    final needle = switch (message) {
      _ when message.contains('FLUTTER_') => 'FLUTTER_',
      _ when message.contains('keepDebugSymbols') => 'keepDebugSymbols',
      _ when message.contains('INTERNET') => '<application',
      _ => null,
    };
    if (needle == null) {
      return 0;
    }

    final lines = io.File(path).readAsLinesSync();
    final index = lines.indexWhere((line) => line.contains(needle));
    return switch (index) {
      -1 => 0,
      _ => index,
    };
  }
}
