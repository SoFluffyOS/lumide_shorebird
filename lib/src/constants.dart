const pluginName = 'Shorebird';

const cmdMenu = 'shorebird.menu';
const cmdRelease = 'shorebird.release';
const cmdPatch = 'shorebird.patch';
const cmdCheckPatch = 'shorebird.checkPatch';
const cmdPreview = 'shorebird.preview';
const cmdCompare = 'shorebird.compareWithRelease';
const cmdShowChanges = 'shorebird.showChanges';
const cmdChooseFlavor = 'shorebird.chooseFlavor';
const cmdDoctor = 'shorebird.doctor';
const cmdDoctorFix = 'shorebird.doctorFix';
const cmdInit = 'shorebird.init';
const cmdLogin = 'shorebird.login';
const cmdLogout = 'shorebird.logout';
const cmdOpenConsole = 'shorebird.openConsole';

/// Titles for every command, keyed by id. `plugin.yaml` lists the same;
/// `test/commands_manifest_test.dart` keeps them in sync.
const Map<String, String> shorebirdCommandTitles = {
  cmdMenu: 'Shorebird: Menu',
  cmdRelease: 'Shorebird: Release',
  cmdPatch: 'Shorebird: Patch',
  cmdCheckPatch: 'Shorebird: Check Patch',
  cmdPreview: 'Shorebird: Preview Release',
  cmdCompare: 'Shorebird: Compare with Release',
  cmdShowChanges: 'Shorebird: Show Changes Since Release',
  cmdChooseFlavor: 'Shorebird: Choose Flavor',
  cmdDoctor: 'Shorebird: Doctor',
  cmdDoctorFix: 'Shorebird: Fix with Doctor',
  cmdInit: 'Shorebird: Init',
  cmdLogin: 'Shorebird: Log In',
  cmdLogout: 'Shorebird: Log Out',
  cmdOpenConsole: 'Shorebird: Open Console',
};

const settingPath = 'shorebird.path';
const settingDoctorOnSave = 'shorebird.doctorOnSave';

const collectionConfig = 'shorebird';
const collectionDoctor = 'shorebird-doctor';
const collectionPatch = 'shorebird-patch';

const statusItemId = 'shorebird.status';

const assetLogoSolid = 'assets/shorebird_solid.svg';

const installUrl = 'https://docs.shorebird.dev/getting-started/';
const consoleUrl = 'https://console.shorebird.dev';

/// The CLI version that added `--rollout` to `shorebird patch`.
const rolloutCliVersion = '1.6.139';
