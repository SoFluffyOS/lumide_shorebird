import 'dart:async';

const _clickKey = #lumideShorebirdClick;

/// Where the click that started the running command was, such as on the
/// status bar; null when it came from the command palette or a key.
///
/// Every quick pick a command opens, and every command it starts, opens
/// there, so a menu's submenus appear where the menu did.
Map<String, int>? get clickPosition => switch (Zone.current[_clickKey]) {
      final Map<String, int> position => position,
      _ => null,
    };

/// The arguments that pass [clickPosition] on to another command.
Map<String, dynamic> get clickArgs => {
      if (clickPosition case final position?) 'position': position,
    };

/// Runs [command] with the click position in [args], or the one already
/// running, as its [clickPosition].
Future<void> atClick(
  Map<String, dynamic>? args,
  Future<void> Function() command,
) {
  final position = switch (args?['position']) {
    {'x': final num x, 'y': final num y} => {'x': x.toInt(), 'y': y.toInt()},
    _ => clickPosition,
  };
  return runZoned(command, zoneValues: {_clickKey: position});
}
