import 'dart:convert';
import 'dart:io' as io;

import 'package:path/path.dart' as p;

/// Where the Android SDK is, for Shorebird's Gradle runs.
///
/// `shorebird init` and `shorebird release` run Gradle with only
/// `JAVA_HOME` set. Gradle then needs `ANDROID_HOME`, or `sdk.dir` in
/// `android/local.properties`, which `flutter pub get` doesn't write. Lumide
/// doesn't start from a shell profile that may set it, so the plugin passes
/// the SDK it finds, the way Flutter finds it.
class AndroidSdk {
  const AndroidSdk._();

  /// The variables to add for Shorebird: `ANDROID_HOME` when neither it nor
  /// `ANDROID_SDK_ROOT` is set and an SDK is found; otherwise none.
  static Map<String, String> environment({
    Map<String, String>? environment,
    String? operatingSystem,
  }) {
    final env = environment ?? io.Platform.environment;
    for (final name in ['ANDROID_HOME', 'ANDROID_SDK_ROOT']) {
      if (env[name] case final value? when value.isNotEmpty) {
        return const {};
      }
    }
    return switch (locate(
      environment: env,
      operatingSystem: operatingSystem ?? io.Platform.operatingSystem,
    )) {
      final sdk? => {'ANDROID_HOME': sdk},
      null => const {},
    };
  }

  /// The SDK Flutter would use: `flutter config --android-sdk`, then the
  /// Android Studio default for this OS. Null when none exists.
  static String? locate({
    required Map<String, String> environment,
    required String operatingSystem,
  }) {
    final home = environment['HOME'] ?? environment['USERPROFILE'];
    final candidates = [
      if (_configured(home, environment) case final configured?) configured,
      if (home != null)
        switch (operatingSystem) {
          'macos' => p.join(home, 'Library', 'Android', 'sdk'),
          'windows' => p.join(
              environment['LOCALAPPDATA'] ?? p.join(home, 'AppData', 'Local'),
              'Android',
              'Sdk',
            ),
          _ => p.join(home, 'Android', 'Sdk'),
        },
    ];
    for (final candidate in candidates) {
      if (_isSdk(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  /// `android-sdk` from Flutter's settings, as `flutter config` writes it.
  static String? _configured(String? home, Map<String, String> environment) {
    final folders = [
      if (environment['XDG_CONFIG_HOME'] case final xdg? when xdg.isNotEmpty)
        p.join(xdg, 'flutter'),
      if (home != null) ...[
        p.join(home, '.config', 'flutter'),
        home,
      ],
      if (environment['APPDATA'] case final appData?)
        p.join(appData, '.flutter'),
    ];
    for (final folder in folders) {
      for (final name in ['settings', '.flutter_settings']) {
        final file = io.File(p.join(folder, name));
        try {
          if (!file.existsSync()) {
            continue;
          }
          if (jsonDecode(file.readAsStringSync())
              case {'android-sdk': final String sdk} when sdk.isNotEmpty) {
            return sdk;
          }
        } on FormatException {
          continue;
        } on io.FileSystemException {
          continue;
        }
      }
    }
    return null;
  }

  static bool _isSdk(String path) =>
      io.Directory(p.join(path, 'platform-tools')).existsSync() ||
      io.Directory(p.join(path, 'platforms')).existsSync();
}
