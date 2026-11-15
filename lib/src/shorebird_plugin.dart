import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/baselines/baseline_store.dart';
import 'package:lumide_shorebird/src/constants.dart';
import 'package:lumide_shorebird/src/flows/click.dart';
import 'package:lumide_shorebird/src/flows/patch_flows.dart';
import 'package:lumide_shorebird/src/flows/project_flows.dart';
import 'package:lumide_shorebird/src/flows/project_template.dart';
import 'package:lumide_shorebird/src/flows/release_flows.dart';
import 'package:lumide_shorebird/src/flows/setup_flows.dart';
import 'package:lumide_shorebird/src/plugin_files.dart';
import 'package:lumide_shorebird/src/shorebird_controller.dart';
import 'package:path/path.dart' as p;

/// Shorebird code push: whether the code can ship as a patch, Shorebird's
/// problems on the files they're about, and release, patch and preview.
class ShorebirdPlugin extends LumidePlugin {
  ShorebirdController? _controller;
  SetupFlows? _setup;

  /// The plugin's state once active, for end-to-end runs.
  ShorebirdController? get controller => _controller;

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
    final patches = PatchFlows(controller);
    _setup = setup;
    ProjectTemplate(controller, setup).register();
    final callbacks = <String, Future<void> Function([Map<String, dynamic>?])>{
      cmdMenu: projects.menu,
      cmdGetStarted: setup.getStarted,
      cmdInstall: ([_]) => setup.install(),
      cmdUpdate: ([_]) => setup.update(),
      cmdAddUpdater: ([_]) => setup.addUpdater(),
      cmdRelease: ([_]) => releases.release(),
      cmdPatch: ([_]) => releases.patch(),
      cmdCheckPatch: ([_]) => releases.checkPatch(),
      cmdPreview: ([_]) => projects.preview(),
      cmdSetPatchTrack: ([_]) => patches.setTrack(),
      cmdPromotePatch: ([_]) => patches.promote(),
      cmdRaisePatchRollout: ([_]) => patches.raiseRollout(),
      cmdRollBackPatch: ([_]) => patches.rollBack(),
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
        callback: ([args]) => atClick(args, () => callback(args)),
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
