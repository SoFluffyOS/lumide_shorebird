# lumide_shorebird

[![pub package](https://img.shields.io/pub/v/lumide_shorebird.svg)](https://pub.dev/packages/lumide_shorebird) [![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT) [![Powered by SoFluffy](https://img.shields.io/badge/Powered%20by-SoFluffy-orange)](https://sofluffy.io)

[Shorebird](https://shorebird.dev) code push for [Lumide IDE](https://lumide.dev).

A patch can only change Dart code. Native code, plugins and assets ship with the release. This plugin tells you **while you code** whether your change can still go out as a patch, then releases, patches and previews from the editor.

## Features

### 👋 New to Shorebird? Start here
Open a Flutter app and click the 🐦 in the status bar, or run **Shorebird: Get Started**. Five steps, each done in Lumide:

1. **Install Shorebird** with its official installer, in a terminal. The plugin notices when it's ready.
2. **Sign in**. Your browser opens; new here, you create a free account there.
3. **Add Shorebird to your app**: name it, pick your organization, done. No prompts in a terminal.
4. **Make your first release**, and ship that build to the stores.
5. **Ship your first patch**: change some Dart code, patch to staging, preview it.

**How code push works** explains releases, patches and tracks in one screen. Starting fresh? **New Project › Flutter › App with Shorebird** creates the app and sets up Shorebird in one go: on the Dart version Shorebird's Flutter has, with `shorebird_code_push` added. Its counter shows the patch the app runs, with a **Check for update** button, so you see code push work.

The plugin also tells you the things everyone trips on, right when they matter:
- Runs from Lumide are debug builds: they never get patches.
- A patch shows from the app's **second** start.
- iOS previews need a real device; the Simulator never gets patches.
- Distributing from Xcode? Uncheck "Manage Version and Build Number".

### 🐦 Patchable or not, at a glance
- **Status bar**: `Patchable` or `Needs release`, compared with your app's release. Hover for what changed, click for the Shorebird menu.
- **On the files**: a warning on each native file changed since the release, on each plugin with native code that changed version, and a note on each asset a patch leaves out.
- **Instant and offline**: the plugin fingerprints your `android/`, `ios/`, `macos/`, `linux/` and `windows/` files, your plugins' versions and your assets the way git hashes files, and compares them with the release's.

The release's fingerprint comes from:
- **A release made in Lumide**: kept when it's done.
- **A git tag**: a release such as `1.2.0+5` is found by tags like `v1.2.0+5`, `1.2.0+5` or `release/1.2.0`, also for releases made in CI.
- **Your pick**: any tag or commit, or "the code as it is now", with **Shorebird: Compare with Release**.

### 🚀 Release and patch
- **Release** with your project's Flutter (fvm's, or the one Lumide uses), not Shorebird's latest.
- **Same build, every time**: pick a run configuration and its flavor, entry point and dart-defines go to `shorebird release`. A patch reuses the build its release was made with, so the flags always match.
- **Patch** to one of your app's tracks, as Shorebird lists them, or a new one, with a rollout percentage.
- **Blocked patch?** When Shorebird stops a patch for native or asset changes, you see why and can patch anyway without them.
- **Check Patch**: a dry run that says what blocks a patch, and how much code an iOS patch shares with the release.
- **Caught before the build**, not after the downloads:
  - Your app asks for a newer Dart than Shorebird's Flutter has, as an app made with the latest Flutter does. The plugin offers to lower the constraint.
  - The version in `pubspec.yaml` is already released for that platform. The plugin offers the next one.
- **A failed build says why**: the line of its output that matters, such as pub's "Because …" or Gradle's "What went wrong".
- **Shorebird has the last word**: when a patch goes through, a change that didn't touch the build (a comment, unused code) stops showing as "Needs release".
- **Preview** a release with a track's patch on a device, in a terminal with the app's logs. It starts on the track your last patch went to.

### 🚦 Promote and roll back
- **Promote**: after a patch to staging, the menu offers to promote it to stable, in one click.
- **Set Patch Track**: move any patch to another track, or a new one. Moving a patch off stable doesn't take it back from devices that have it: roll it back for that.
- **Roll Back Patch**: devices go back to the patch before it, or to the release, at their next start. Roll it forward again from the same menu.

### 🩺 Setup problems in Problems
- **shorebird.yaml**: unknown keys (with the one you meant), a missing `app_id`, flavors without an app ID, bad values.
- **pubspec.yaml**: `shorebird.yaml` missing from the assets.
- **shorebird doctor**: the Android `INTERNET` permission, Xcode `FLUTTER_*` overrides, macOS entitlements and more, on the file and line they're about. It runs again when you save those files.

After a Shorebird build, the plugin runs `flutter pub get` with your project's Flutter, so the analyzer stays on the right SDK. When `ANDROID_HOME` isn't set, it passes Shorebird the Android SDK Flutter would use, so Gradle finds it.

## Development

`dart test` runs the unit tests. `tool/e2e/run.dart` runs the plugin end to end against the real Shorebird CLI, on a copy of an app that `shorebird init` set up:

```bash
dart run tool/e2e/run.dart ~/Projects/my_app                 # no builds
dart run tool/e2e/run.dart ~/Projects/my_app --builds        # release and patch for Android
dart run tool/e2e/run.dart ~/Projects/my_app --builds --only "native change"
```

With `--builds`, it releases and patches the app on its Shorebird account.

## Commands

| Command ID | Title | Description |
|---|---|---|
| `shorebird.menu` | **Shorebird: Menu** | Everything below, from the status bar |
| `shorebird.getStarted` | **Shorebird: Get Started** | The setup steps, and how code push works |
| `shorebird.install` | **Shorebird: Install** | The official installer, in a terminal |
| `shorebird.addUpdater` | **Shorebird: Check for Patches in the App** | Adds `shorebird_code_push`, for an in-app update prompt |
| `shorebird.release` | **Shorebird: Release** | `shorebird release` for your platforms, build and Flutter |
| `shorebird.patch` | **Shorebird: Patch** | `shorebird patch` for a release, to a track |
| `shorebird.checkPatch` | **Shorebird: Check Patch** | `shorebird patch --dry-run` for each platform |
| `shorebird.preview` | **Shorebird: Preview Release** | `shorebird preview` in a terminal |
| `shorebird.setPatchTrack` | **Shorebird: Set Patch Track** | Moves a patch to another track, making it if it's new |
| `shorebird.promotePatch` | **Shorebird: Promote Patch to Stable** | Moves your last staged patch to stable |
| `shorebird.rollBackPatch` | **Shorebird: Roll Back Patch** | `shorebird patches rollback`, or `rollforward` for a rolled-back patch |
| `shorebird.compareWithRelease` | **Shorebird: Compare with Release** | Pick the release and the tag, commit or code it was built from |
| `shorebird.showChanges` | **Shorebird: Show Changes Since Release** | List and open what a patch can't ship |
| `shorebird.chooseFlavor` | **Shorebird: Choose Flavor** | Which flavor's app the status bar and commands use |
| `shorebird.doctor` | **Shorebird: Doctor** | `shorebird doctor`, with its issues in Problems |
| `shorebird.doctorFix` | **Shorebird: Fix with Doctor** | `shorebird doctor --fix` in a terminal |
| `shorebird.init` | **Shorebird: Init** | Adds Shorebird to the app, asking for its name and organization |
| `shorebird.login` | **Shorebird: Log In** | Signs in through your browser, or with a code when there's none |
| `shorebird.logout` | **Shorebird: Log Out** | `shorebird logout` |
| `shorebird.openConsole` | **Shorebird: Open Console** | Your app in the Shorebird console |

## Snippets

With `shorebird_code_push` in your app, type in a Dart file:
- `shorebirdUpdate`: check a track for a patch and download it.
- `shorebirdRestartRequired`: whether a downloaded patch waits for the next start.
- `shorebirdPatchNumber`: the patch the app runs.

## Settings

| Key | Description |
|---|---|
| `shorebird.path` | Path to the `shorebird` executable. If empty, the system `PATH` and `~/.shorebird/bin` are used. |
| `shorebird.doctorOnSave` | Run `shorebird doctor` when you save `AndroidManifest.xml`, the Xcode project, entitlements, Gradle files or `shorebird.yaml`. On by default. |

## Requirements

- **Lumide 0.25.0** or later.
- **Shorebird CLI**: the plugin installs it for you. Rolling back needs 1.6.120 or later, and rollouts 1.6.139.
- **git** for comparing with release tags. Without a repository, the plugin compares with releases made in Lumide.

The plugin starts for Flutter apps, at the workspace's root or in a folder of a monorepo. In an app without Shorebird, it only shows the 🐦; pick **Not for this app** to hide it there.

## Happy Coding 🦊
