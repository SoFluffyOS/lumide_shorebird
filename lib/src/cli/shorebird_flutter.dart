import 'dart:convert';
import 'dart:io' as io;

import 'package:path/path.dart' as p;

/// A Flutter Shorebird has in its cache, and the Dart it ships.
typedef ShorebirdFlutterVersion = ({String flutter, String dart});

/// The Flutter builds Shorebird keeps, read from its install without
/// running it.
class ShorebirdFlutter {
  const ShorebirdFlutter._();

  /// The folder Shorebird is installed in, from its [executable]
  /// (`<root>/bin/shorebird`).
  static String rootOf(String executable) =>
      p.dirname(p.dirname(io.File(executable).resolveSymbolicLinksSync()));

  /// The revision of the Flutter Shorebird builds releases with by default.
  static String? defaultRevision(String root) {
    final file = io.File(p.join(root, 'bin', 'internal', 'flutter.version'));
    try {
      if (!file.existsSync()) {
        return null;
      }
      final revision = file.readAsStringSync().trim();
      return switch (revision) {
        '' => null,
        _ => revision,
      };
    } on io.FileSystemException {
      return null;
    }
  }

  /// The Flutter and Dart versions of Flutter [revision], if Shorebird has
  /// it in its cache.
  static ShorebirdFlutterVersion? version(String root, String revision) {
    final file = io.File(
      p.join(
        root,
        'bin',
        'cache',
        'flutter',
        revision,
        'bin',
        'cache',
        'flutter.version.json',
      ),
    );
    try {
      if (!file.existsSync()) {
        return null;
      }
      return switch (jsonDecode(file.readAsStringSync())) {
        {
          'frameworkVersion': final String flutter,
          'dartSdkVersion': final String dart,
        } =>
          (flutter: flutter, dart: dart.split(' ').first),
        _ => null,
      };
    } on FormatException {
      return null;
    } on io.FileSystemException {
      return null;
    }
  }

  /// The Flutter [revision] Shorebird has, or its default one when
  /// [revision] is null.
  static ShorebirdFlutterVersion? resolve(
    String executable, {
    String? revision,
  }) {
    final String root;
    try {
      root = rootOf(executable);
    } on io.FileSystemException {
      return null;
    }
    final wanted = revision ?? defaultRevision(root);
    if (wanted == null) {
      return null;
    }
    return version(root, wanted);
  }
}
