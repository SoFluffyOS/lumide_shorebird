import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/constants.dart';

/// What a `shorebird patch` that succeeded, or its dry run, says about the
/// native code of a platform's build next to the release's.
enum NativeCheck {
  /// It is the same.
  same,

  /// It changed, and the patch leaves it out.
  changed,

  /// Shorebird doesn't say.
  unknown;

  /// Reads [result], of a run that allowed no native changes, for
  /// [platform].
  static NativeCheck of(ShorebirdSuccess result, String platform) {
    if (skippedFiles(result).isNotEmpty) {
      return changed;
    }
    if (!onlyWarns(platform, result.cliVersion)) {
      // Shorebird would have stopped.
      return same;
    }
    final says = result.data['dry_run'] == true &&
        isAtLeast(result.cliVersion, skippedNativeCliVersion);
    return switch (says) {
      true => same,
      false => unknown,
    };
  }

  /// Whether Shorebird [cliVersion] can publish a patch for [platform] when
  /// native code changed, with only a warning in its output: it does unless
  /// Podfile.lock changed too. Elsewhere it always stops the patch.
  static bool onlyWarns(String platform, String? cliVersion) =>
      const {'ios', 'ios-framework', 'macos'}.contains(platform) &&
      (cliVersion == null || isAtLeast(cliVersion, nativeWarningCliVersion));

  /// The native files a dry run says the patch would leave out.
  static List<String> skippedFiles(ShorebirdSuccess result) => [
        if (result.data['skipped_native_files'] case final Map files)
          for (final paths in files.values)
            if (paths is List) ...paths.whereType<String>(),
      ];
}
