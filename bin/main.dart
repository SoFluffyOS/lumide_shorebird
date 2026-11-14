import 'dart:async';
import 'dart:io' as io;

import 'package:lumide_shorebird/lumide_shorebird.dart';

/// Runs the plugin. An error nothing caught is logged, never the end of the
/// plugin.
void main() => runZonedGuarded(
      () => ShorebirdPlugin().run(),
      (error, stackTrace) => io.stderr.writeln(
        '[lumide_shorebird] Uncaught: $error\n$stackTrace',
      ),
    );
