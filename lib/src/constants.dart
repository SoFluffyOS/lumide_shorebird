const pluginName = 'Shorebird';

const cmdMenu = 'shorebird.menu';
const cmdGetStarted = 'shorebird.getStarted';
const cmdInstall = 'shorebird.install';
const cmdUpdate = 'shorebird.update';
const cmdAddUpdater = 'shorebird.addUpdater';
const cmdRelease = 'shorebird.release';
const cmdPatch = 'shorebird.patch';
const cmdCheckPatch = 'shorebird.checkPatch';
const cmdPreview = 'shorebird.preview';
const cmdSetPatchTrack = 'shorebird.setPatchTrack';
const cmdPromotePatch = 'shorebird.promotePatch';
const cmdRaisePatchRollout = 'shorebird.raisePatchRollout';
const cmdRollBackPatch = 'shorebird.rollBackPatch';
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
  cmdGetStarted: 'Shorebird: Get Started',
  cmdInstall: 'Shorebird: Install',
  cmdUpdate: 'Shorebird: Update',
  cmdAddUpdater: 'Shorebird: Check for Patches in the App',
  cmdRelease: 'Shorebird: Release',
  cmdPatch: 'Shorebird: Patch',
  cmdCheckPatch: 'Shorebird: Check Patch',
  cmdPreview: 'Shorebird: Preview Release',
  cmdSetPatchTrack: 'Shorebird: Set Patch Track',
  cmdPromotePatch: 'Shorebird: Promote Patch to Stable',
  cmdRaisePatchRollout: 'Shorebird: Raise Patch Rollout',
  cmdRollBackPatch: 'Shorebird: Roll Back Patch',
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
const settingCheckForUpdates = 'shorebird.checkForUpdates';

const collectionConfig = 'shorebird';
const collectionDoctor = 'shorebird-doctor';
const collectionPatch = 'shorebird-patch';

const statusItemId = 'shorebird.status';

const assetLogoSolid = 'assets/shorebird_solid.svg';

const installUrl = 'https://docs.shorebird.dev/getting-started/';
const consoleUrl = 'https://console.shorebird.dev';
const docsUrl = 'https://docs.shorebird.dev';

/// The official installers, as docs.shorebird.dev gives them.
const installCommandUnix = 'curl -fsSL https://shorebird.dev/install.sh | bash';
const installCommandWindows =
    'Set-ExecutionPolicy RemoteSigned -scope CurrentUser; '
    'irm https://shorebird.dev/install.ps1 | iex';

/// Per-app flags in the baseline store.
const flagPatched = 'patched';
const flagDismissed = 'dismissed';
const flagDebugTip = 'debugTip';

/// The CLI version that added `--rollout` to `shorebird patch` and
/// `shorebird patches set-track`.
const rolloutCliVersion = '1.6.139';

/// The CLI version that ships assets in patches, and the oldest Flutter a
/// release can be made with to take them.
const assetsCliVersion = '1.6.156';
const assetsFlutterVersion = '3.50.2';

/// The CLI version from which native changes no longer stop an iOS or macOS
/// patch, and the one whose dry run lists the native files it leaves out.
const nativeWarningCliVersion = '1.6.156';
const skippedNativeCliVersion = '1.6.159';

/// The CLI version that added `shorebird patches rollback` and
/// `rollforward`.
const rollbackCliVersion = '1.6.120';
