import 'dart:async';
import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:path/path.dart' as p;

/// Runs the plugin. An error nothing caught is logged, never the end of the
/// plugin.
void main() => runZonedGuarded(
      () => ShorebirdPlugin().run(),
      (error, stackTrace) => io.stderr.writeln(
        '[lumide_shorebird] Uncaught: $error\n$stackTrace',
      ),
    );

/// Shorebird code push: whether the code can ship as a patch, Shorebird's
/// problems on the files they're about, and release, patch and preview.
class ShorebirdPlugin extends LumidePlugin {
  ShorebirdController? _controller;
  SetupFlows? _setup;

  @override
  Future<void> onActivate(LumideContext context) async {
    final storage = await context.workspace.getPluginStorageDir();
    final controller = ShorebirdController(
      context,
      store: BaselineStore(p.join(storage, 'baselines.json')),
      log: log,
      iconPath: await pluginFile(assetLogoSolid),
    );
    _controller = controller;

    final releases = ReleaseFlows(controller);
    final projects = ProjectFlows(controller);
    final setup = SetupFlows(controller);
    _setup = setup;
    ProjectTemplate(controller, setup).register();
    final callbacks = <String, Future<void> Function([Map<String, dynamic>?])>{
      cmdMenu: projects.menu,
      cmdGetStarted: setup.getStarted,
      cmdInstall: ([_]) => setup.install(),
      cmdAddUpdater: ([_]) => setup.addUpdater(),
      cmdRelease: ([_]) => releases.release(),
      cmdPatch: ([_]) => releases.patch(),
      cmdCheckPatch: ([_]) => releases.checkPatch(),
      cmdPreview: ([_]) => projects.preview(),
      cmdCompare: ([_]) => projects.compareWithRelease(),
      cmdShowChanges: ([_]) => projects.showChanges(),
      cmdChooseFlavor: ([_]) => projects.chooseFlavor(),
      cmdDoctor: ([_]) => projects.doctor(),
      cmdDoctorFix: ([_]) => projects.doctorFix(),
      cmdInit: ([_]) => setup.init(),
      cmdLogin: ([_]) => setup.logIn(),
      cmdLogout: ([_]) => projects.logOut(),
      cmdOpenConsole: ([_]) => projects.openConsole(),
    };
    for (final MapEntry(key: id, value: callback) in callbacks.entries) {
      await context.commands.registerCommand(
        id: id,
        title: shorebirdCommandTitles[id] ?? id,
        category: pluginName,
        callback: callback,
      );
    }

    await controller.start();
    log('Shorebird ${switch (controller.cli.executable) {
      final path? => 'found at $path',
      null => 'not installed',
    }}; ${controller.projects.length} app(s).');
  }

  @override
  Future<void> onDeactivate() async {
    _setup?.dispose();
    await _controller?.dispose();
  }
}
