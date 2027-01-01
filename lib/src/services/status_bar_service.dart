import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/cli/shorebird_account.dart';
import 'package:lumide_shorebird/src/constants.dart';
import 'package:lumide_shorebird/src/project/shorebird_project.dart';
import 'package:lumide_shorebird/src/services/patchability_service.dart';

/// What the status bar shows for the active project.
class StatusSnapshot {
  const StatusSnapshot({
    required this.project,
    required this.installed,
    required this.account,
    required this.flavor,
    required this.patchability,
  });

  final ShorebirdProject project;
  final bool installed;
  final ShorebirdAccount? account;
  final String? flavor;
  final Patchability patchability;

  /// The status bar's text: whether the code can ship as a patch.
  String get text {
    if (!project.isInitialized) {
      return '';
    }
    if (!installed) {
      return 'Install Shorebird';
    }
    if (account == null) {
      return 'Sign in';
    }
    if (patchability.baseline == null) {
      return '';
    }
    return switch (patchability.needsRelease) {
      true => 'Needs release',
      false => 'Patchable',
    };
  }

  String get tooltip {
    final app = [
      project.name,
      if (flavor case final flavor?) flavor,
    ].join(' · ');
    if (!project.isInitialized) {
      return 'Shorebird code push for ${project.name}: ship Dart fixes '
          'without a store review. Click to get started.';
    }
    if (!installed) {
      return "Shorebird isn't installed. Click to get started.";
    }
    if (account == null) {
      return 'Shorebird · $app\nSign in to release and patch.';
    }

    final baseline = patchability.baseline;
    if (baseline == null) {
      return 'Shorebird · $app · ${account?.label}\n'
          'No release to compare with yet: release, or pick one with '
          'Compare with Release.';
    }

    final lines = ['Shorebird · $app · ${account?.label}'];
    final releaseChanges = patchability.releaseChanges;
    if (releaseChanges.isEmpty) {
      lines.add(
        'A patch can ship this code: nothing native changed since '
        '${baseline.label}.',
      );
    } else {
      lines.add(
        '${_count(releaseChanges.length, 'native change')} since '
        "${baseline.label}, which a patch can't ship:",
      );
      lines.addAll(releaseChanges.take(5).map((change) => '  ${change.label}'));
      if (releaseChanges.length > 5) {
        lines.add('  and ${releaseChanges.length - 5} more');
      }
    }
    lines.addAll(_assetLines);
    return lines.join('\n');
  }

  /// How many asset changes a patch ships, and how many it leaves out.
  List<String> get _assetLines {
    final changes = patchability.assetChanges;
    if (changes.isEmpty) {
      return const [];
    }
    if (patchability.release == null) {
      return [
        '${_count(changes.length, 'asset change')}: Check Patch says whether '
            'a patch ships ${switch (changes.length) {
          1 => 'it',
          _ => 'them',
        }}.',
      ];
    }

    final shipped = changes.where(patchability.ships).length;
    final leftOut = changes.length - shipped;
    return [
      if (shipped > 0)
        '${_count(shipped, 'asset change')} ${switch (shipped) {
          1 => 'ships',
          _ => 'ship',
        }} with a patch${patchability.assetScope}.',
      if (leftOut > 0)
        '${_count(leftOut, 'asset change')} ${switch (leftOut) {
          1 => 'stays',
          _ => 'stay',
        }} out of a patch.',
    ];
  }

  static String _count(int count, String noun) => switch (count) {
        1 => '1 $noun',
        _ => '$count ${noun}s',
      };
}

class StatusBarService {
  StatusBarService(this._context, {required this.iconPath});

  final LumideContext _context;
  final String? iconPath;
  var _created = false;
  var _hidden = false;
  (String, String)? _shown;

  /// Shows [snapshot], sending Lumide only what changed.
  Future<void> show(StatusSnapshot snapshot) async {
    final shown = (snapshot.text, snapshot.tooltip);
    if (_created && !_hidden && shown == _shown) {
      return;
    }
    _shown = shown;
    _hidden = false;
    if (!_created) {
      _created = true;
      await _context.statusBar.createItem(
        id: statusItemId,
        text: snapshot.text,
        tooltip: snapshot.tooltip,
        command: cmdMenu,
        iconPath: iconPath,
        iconName: switch (iconPath) {
          null => 'bird',
          _ => null,
        },
        alignment: 'right',
        priority: 97,
      );
      return;
    }
    await _context.statusBar.updateItem(
      statusItemId,
      text: snapshot.text,
      tooltip: snapshot.tooltip,
      command: cmdMenu,
    );
    await _context.statusBar.show(statusItemId);
  }

  Future<void> hide() async {
    if (_created && !_hidden) {
      _hidden = true;
      await _context.statusBar.hide(statusItemId);
    }
  }

  Future<void> dispose() async {
    if (_created) {
      await _context.statusBar.disposeItem(statusItemId);
    }
  }
}
