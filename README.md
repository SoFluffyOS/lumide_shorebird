# lumide_shorebird

[![pub package](https://img.shields.io/pub/v/lumide_shorebird.svg)](https://pub.dev/packages/lumide_shorebird) [![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT) [![Powered by SoFluffy](https://img.shields.io/badge/Powered%20by-SoFluffy-orange)](https://sofluffy.io)

[Shorebird](https://shorebird.dev) code push for [Lumide IDE](https://lumide.dev).

A patch can only change Dart code. Native code, plugins and assets ship with the release. This plugin tells you **while you code** whether your change can still go out as a patch, then releases, patches and previews from the editor.

## Features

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
- **Patch** to `staging`, `beta`, `stable` or your own track, with a rollout percentage.
- **Blocked patch?** When Shorebird stops a patch for native or asset changes, you see why and can patch anyway without them.
- **Check Patch**: a dry run that says what blocks a patch, and how much code an iOS patch shares with the release.
- **Preview** a release with a track's patch on a device, in a terminal with the app's logs.

### 🩺 Setup problems in Problems
- **shorebird.yaml**: unknown keys (with the one you meant), a missing `app_id`, flavors without an app ID, bad values.
- **pubspec.yaml**: `shorebird.yaml` missing from the assets.
- **shorebird doctor**: the Android `INTERNET` permission, Xcode `FLUTTER_*` overrides, macOS entitlements and more, on the file and line they're about. It runs again when you save those files.

After a Shorebird build, the plugin runs `flutter pub get` with your project's Flutter, so the analyzer stays on the right SDK.

## Commands

| Command ID | Title | Description |
|---|---|---|
| `shorebird.menu` | **Shorebird: Menu** | Everything below, from the status bar |
| `shorebird.release` | **Shorebird: Release** | `shorebird release` for your platforms, build and Flutter |
| `shorebird.patch` | **Shorebird: Patch** | `shorebird patch` for a release, to a track |
| `shorebird.checkPatch` | **Shorebird: Check Patch** | `shorebird patch --dry-run` for each platform |
| `shorebird.preview` | **Shorebird: Preview Release** | `shorebird preview` in a terminal |
| `shorebird.compareWithRelease` | **Shorebird: Compare with Release** | Pick the release and the tag, commit or code it was built from |
| `shorebird.showChanges` | **Shorebird: Show Changes Since Release** | List and open what a patch can't ship |
| `shorebird.chooseFlavor` | **Shorebird: Choose Flavor** | Which flavor's app the status bar and commands use |
| `shorebird.doctor` | **Shorebird: Doctor** | `shorebird doctor`, with its issues in Problems |
| `shorebird.doctorFix` | **Shorebird: Fix with Doctor** | `shorebird doctor --fix` in a terminal |
| `shorebird.init` | **Shorebird: Init** | `shorebird init` in a terminal |
| `shorebird.login` | **Shorebird: Log In** | `shorebird login` in a terminal |
| `shorebird.logout` | **Shorebird: Log Out** | `shorebird logout` |
| `shorebird.openConsole` | **Shorebird: Open Console** | Your app in the Shorebird console |

## Settings

| Key | Description |
|---|---|
| `shorebird.path` | Path to the `shorebird` executable. If empty, the system `PATH` and `~/.shorebird/bin` are used. |
| `shorebird.doctorOnSave` | Run `shorebird doctor` when you save `AndroidManifest.xml`, the Xcode project, entitlements, Gradle files or `shorebird.yaml`. On by default. |

## Requirements

- **Lumide 0.25.0** or later.
- **Shorebird CLI 1.6.139** or later for rollouts, and any recent one for the rest: [install it](https://docs.shorebird.dev/getting-started/). Without it, the plugin says how.
- **git** for comparing with release tags. Without a repository, the plugin compares with releases made in Lumide.

The plugin starts for a workspace with a `shorebird.yaml`, at its root or in a folder of a monorepo. Run **Shorebird: Init** to set up a Flutter app.

## Happy Coding 🦊
