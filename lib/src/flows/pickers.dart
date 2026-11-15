import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/cli/shorebird_release.dart';
import 'package:lumide_shorebird/src/flows/click.dart';
import 'package:lumide_shorebird/src/project/build_profile.dart';

/// The quick picks the release, patch and preview flows share.
class Pickers {
  Pickers(this._window);

  final LumideWindow _window;

  /// A release of [releases], newest first; [notes] adds a line per
  /// version, such as whether the code can patch it.
  Future<ShorebirdRelease?> release(
    List<ShorebirdRelease> releases, {
    required String placeholder,
    Map<String, String> notes = const {},
    String? preferred,
  }) async {
    if (releases.length == 1) {
      return releases.single;
    }
    final picked = await _window.showQuickPick(
      [
        for (final release in releases)
          QuickPickItem(
            label: release.version,
            description: switch (release.createdAt) {
              final at? => _ago(at),
              null => null,
            },
            tooltip: [
              release.platformLabel,
              if (release.flutterVersion case final flutter?)
                'Flutter $flutter',
              if (notes[release.version] case final note?) note,
            ].join(' · '),
            picked: release.version == preferred,
            icon: 'tag',
            payload: release.version,
          ),
      ],
      placeholder: placeholder,
      position: clickPosition,
    );
    return releases
        .where((release) => release.version == picked?.payload)
        .firstOrNull;
  }

  /// One of [platforms], or all of them together when [together].
  Future<List<String>?> platforms(
    List<String> platforms, {
    required String placeholder,
    bool together = true,
  }) async {
    if (platforms.isEmpty) {
      return null;
    }
    if (platforms.length == 1) {
      return platforms;
    }

    final choices = [
      if (together &&
          platforms.contains('android') &&
          platforms.contains('ios'))
        ['android', 'ios'],
      for (final platform in platforms) [platform],
    ];
    final picked = await _window.showQuickPick(
      [
        for (final choice in choices)
          QuickPickItem(
            label: choice.map(platformName).join(' and '),
            icon: 'smartphone',
            payload: choice.join(','),
          ),
      ],
      placeholder: placeholder,
      position: clickPosition,
    );
    return switch (picked?.payload) {
      final String payload => payload.split(','),
      _ => null,
    };
  }

  /// The build to use: the only one, or one of [profiles].
  Future<BuildProfile?> profile(
    List<BuildProfile> profiles, {
    required String placeholder,
  }) async {
    if (profiles.length == 1) {
      return profiles.single;
    }
    final picked = await _window.showQuickPick(
      [
        for (final (index, profile) in profiles.indexed)
          QuickPickItem(
            label: profile.name,
            description: switch (profile.summary) {
              '' => 'lib/main.dart',
              final summary when summary.length <= 24 => summary,
              _ => null,
            },
            tooltip: switch (profile.summary) {
              final summary when summary.length > 24 => summary,
              _ => null,
            },
            icon: 'play',
            payload: index,
          ),
      ],
      placeholder: placeholder,
      position: clickPosition,
    );
    return switch (picked?.payload) {
      final int index => profiles[index],
      _ => null,
    };
  }

  /// The track a patch goes to, staging first.
  Future<String?> track({String placeholder = 'Track'}) async {
    final picked = await _window.showQuickPick(
      [
        const QuickPickItem(
          label: 'staging',
          description: 'Testing',
          tooltip: 'Only devices you point at staging get it.',
          payload: 'staging',
        ),
        const QuickPickItem(
          label: 'beta',
          tooltip: 'Devices on the beta track get it.',
          payload: 'beta',
        ),
        const QuickPickItem(
          label: 'stable',
          description: 'Everyone',
          tooltip: 'Every device on the release gets it.',
          payload: 'stable',
        ),
        const QuickPickItem(
          label: 'Another track…',
          payload: '',
        ),
      ],
      placeholder: placeholder,
      position: clickPosition,
    );
    return switch (picked?.payload) {
      '' => switch (await _window.showInputBox(
          prompt: 'Track name',
          title: 'Shorebird',
        )) {
          final name? when name.trim().isNotEmpty => name.trim(),
          _ => null,
        },
      final String track => track,
      _ => null,
    };
  }

  /// The share of devices a patch rolls out to, 100 by default.
  Future<int?> rollout() async {
    final picked = await _window.showQuickPick(
      [
        for (final percent in [100, 50, 25, 10, 1])
          QuickPickItem(
            label: '$percent%',
            tooltip: switch (percent) {
              100 => 'Every device on the track.',
              _ => 'Raise it later from the console.',
            },
            payload: percent,
          ),
      ],
      placeholder: 'Roll out to',
      position: clickPosition,
    );
    return switch (picked?.payload) {
      final int percent => percent,
      _ => null,
    };
  }

  static String _ago(DateTime at) {
    final age = DateTime.now().difference(at);
    return switch (age) {
      _ when age.inDays >= 2 => '${age.inDays} days ago',
      _ when age.inDays == 1 => 'yesterday',
      _ when age.inHours >= 1 => '${age.inHours} h ago',
      _ => 'just now',
    };
  }
}
