# Changelog

## 1.1.0

- Assets ship in patches on Android and iOS, for releases made with Flutter 3.50.2 or later and Shorebird 1.6.156 or later. The status bar says how many ship and how many stay out, and an asset that stays out has a note on its file that says why: an older release, a new font, or `assets › ignore`.
- After a patch that shipped assets, they still count as changed since the release.
- `shorebird.yaml`: `assets`, `crash_reporting` and `flutter_version` are no longer marked as unknown keys, and mistakes in `assets` and `crash_reporting` show in Problems.
- Since Shorebird 1.6.156, an iOS or macOS patch can go out even when native code changed. Such a patch no longer turns `Needs release` into `Patchable`, and the plugin says so before you publish.
- Check Patch lists the native files an iOS or macOS patch would leave out, with Shorebird 1.6.159 or later. When nothing native changed in the build, `Needs release` goes back to `Patchable`.

## 1.0.0

> Requires Lumide 0.25.0 or later.

- Initial release of Shorebird code push for Lumide IDE.
- Get Started: install Shorebird, sign in, add it to your app, release and patch, step by step, with how code push works in plain words. Or create a new **App with Shorebird**, ready for its first release, whose counter shows its patch and checks for a new one.
- Tips where newcomers trip: debug runs never get patches, a patch runs from the start after its download, iOS previews need a real device.
- See whether your code can ship as a patch, in the status bar and on the changed files: native files, plugins with native code and assets, compared with your release by a fingerprint kept when you release from Lumide, found from a git tag, or picked by you.
- Release with your project's Flutter and a run configuration's flavor, entry point and dart-defines; patch with the same build to a track, with a rollout; patch anyway without the changes Shorebird blocks.
- Check a patch with a dry run, preview a release on a device, and open your app in the Shorebird console.
- Promote a staged patch to stable in one click, move a patch to any of your app's tracks, raise a patch's rollout, and roll a patch back or forward.
- Catch before building what would fail after the downloads: a Dart constraint Shorebird's Flutter can't meet, or a version already released. A failed build says why.
- Once Shorebird patches a platform with nothing left out, changes that didn't touch its build stop showing as "Needs release".
- Pass Shorebird the Android SDK when `ANDROID_HOME` isn't set.
- `shorebird.yaml`, `pubspec.yaml` and `shorebird doctor` problems in Problems, on the file and line they're about.
- Sign in through your browser, log out, and choose a flavor.
- Know when a new Shorebird is out, and update it from the menu. Turn the check off with `shorebird.checkForUpdates`.
- Add `shorebird_code_push` to check for patches in the app, with snippets for its updater.
