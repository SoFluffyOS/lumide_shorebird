import 'dart:convert';
import 'dart:io' as io;

import 'package:path/path.dart' as p;

/// Who Shorebird runs as, read from its credentials without running it.
class ShorebirdAccount {
  const ShorebirdAccount({this.email, this.fromToken = false});

  /// The signed-in email; null for a token.
  final String? email;

  /// Signed in with `SHOREBIRD_TOKEN`, as CI does.
  final bool fromToken;

  String get label => switch ((email, fromToken)) {
        (final email?, _) => email,
        (null, true) => 'SHOREBIRD_TOKEN',
        _ => 'signed in',
      };

  /// The account Shorebird would use, or null when signed out: the token
  /// in [environment], else `credentials-v2.json` in Shorebird's config
  /// folder for this OS.
  static ShorebirdAccount? read({
    Map<String, String>? environment,
    String? operatingSystem,
  }) {
    final env = environment ?? io.Platform.environment;
    if (env['SHOREBIRD_TOKEN'] case final token? when token.isNotEmpty) {
      return const ShorebirdAccount(fromToken: true);
    }

    final folder = configFolder(
      environment: env,
      operatingSystem: operatingSystem ?? io.Platform.operatingSystem,
    );
    if (folder == null) {
      return null;
    }
    final file = io.File(p.join(folder, 'credentials-v2.json'));
    if (!file.existsSync()) {
      // Shorebird moves a login from before v2 on its next run.
      return switch (io.File(p.join(folder, 'credentials.json')).existsSync()) {
        true => const ShorebirdAccount(),
        false => null,
      };
    }

    try {
      return switch (jsonDecode(file.readAsStringSync())) {
        {'refreshToken': final String _, 'email': final String email} =>
          ShorebirdAccount(email: email),
        {'refreshToken': final String _} => const ShorebirdAccount(),
        {'accessToken': final String _} && final Map json =>
          ShorebirdAccount(email: json['email'] as String?),
        _ => null,
      };
    } on FormatException {
      return null;
    } on io.FileSystemException {
      return null;
    }
  }

  /// Shorebird's config folder, where it keeps credentials and logs.
  static String? configFolder({
    required Map<String, String> environment,
    required String operatingSystem,
  }) {
    final home = environment['HOME'] ?? environment['USERPROFILE'];
    return switch (operatingSystem) {
      'macos' when home != null =>
        p.join(home, 'Library', 'Application Support', 'shorebird'),
      'windows' => switch (environment['APPDATA']) {
          final appData? => p.join(appData, 'shorebird'),
          null => null,
        },
      _ => switch ((environment['XDG_CONFIG_HOME'], home)) {
          (final xdg?, _) when xdg.isNotEmpty => p.join(xdg, 'shorebird'),
          (_, final home?) => p.join(home, '.config', 'shorebird'),
          _ => null,
        },
    };
  }
}
