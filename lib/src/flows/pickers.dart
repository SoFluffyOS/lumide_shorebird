import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/cli/shorebird_patch.dart';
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

  /// A track of [tracks], in their order, with [preferred] first and
  /// [excluded] left out; [notes] adds a line per track, such as the patch
  /// on it. "New track…" asks for a name.
  Future<String?> track(
    List<String> tracks, {
    String placeholder = 'Track',
    String? preferred,
    String? excluded,
    Map<String, String> notes = const {},
  }) async {
    final offered = [
      if (preferred != null && tracks.contains(preferred)) preferred,
      for (final track in tracks)
        if (track != preferred && track != excluded) track,
    ];
    final picked = await _window.showQuickPick(
      [
        for (final track in offered)
          QuickPickItem(
            label: track,
            description: notes[track] ??
                switch (track) {
                  'staging' => 'Testing',
                  'stable' => 'Everyone',
                  _ => null,
                },
            tooltip: switch (track) {
              'stable' => 'Every device on the release gets it.',
              _ => 'Only devices you point at $track get it.',
            },
            payload: track,
          ),
        const QuickPickItem(label: 'New track…', payload: ''),
      ],
      placeholder: placeholder,
      position: clickPosition,
    );
    return switch (picked?.payload) {
      '' => switch (await _window.showInputBox(
          prompt: 'Track name, such as qa',
          title: 'Shorebird',
        )) {
          final name? when name.trim().isNotEmpty => name.trim(),
          _ => null,
        },
      final String track => track,
      _ => null,
    };
  }

  /// A patch of [patches], newest first, with where it stands.
  Future<ShorebirdPatch?> patch(
    List<ShorebirdPatch> patches, {
    required String placeholder,
  }) async {
    final picked = await _window.showQuickPick(
      [
        for (final patch in patches)
          QuickPickItem(
            label: 'Patch ${patch.number}',
            description: patch.state,
            tooltip: switch (patch.createdAt) {
              final at? => 'Published ${_ago(at)}.',
              null => null,
            },
            icon: switch (patch.isRolledBack) {
              true => 'rotate-ccw',
              false => 'upload',
            },
            payload: patch.number,
          ),
      ],
      placeholder: placeholder,
      position: clickPosition,
    );
    return switch (picked?.payload) {
      final int number => patches.firstWhere((patch) => patch.number == number),
      _ => null,
    };
  }

  /// The rollouts offered, in percent.
  static const rolloutSteps = [100, 50, 25, 10, 1];

  /// The share of devices a patch rolls out to: one of [rolloutSteps]
  /// higher than [above].
  Future<int?> rollout({num above = 0}) async {
    final picked = await _window.showQuickPick(
      [
        for (final percent in rolloutSteps.where((step) => step > above))
          QuickPickItem(
            label: '$percent%',
            tooltip: switch (percent) {
              100 => 'Every device on the track.',
              _ => 'Raise it later with Raise Patch Rollout.',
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
