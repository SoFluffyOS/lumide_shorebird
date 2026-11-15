# lumide_shorebird

[![pub package](https://img.shields.io/pub/v/lumide_shorebird.svg)](https://pub.dev/packages/lumide_shorebird) [![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT) [![Powered by SoFluffy](https://img.shields.io/badge/Powered%20by-SoFluffy-orange)](https://sofluffy.io)

[Shorebird](https://shorebird.dev) code push for [Lumide IDE](https://lumide.dev).

> **TL;DR**
> 1. Open your Flutter app and click the 🐦 in the status bar.
> 2. Follow **Get Started**: install, sign in, add Shorebird to your app.
> 3. Release once, then ship your Dart changes as patches.
> 4. Watch the status bar: `Patchable` or `Needs release`.

A patch can only change Dart code. Touch native code, a plugin or an asset, and you need a new store release.

The annoying part? You usually find out AFTER a long build.

This plugin tells you **while you code**. Then you release, patch, preview, promote and roll back without leaving the editor.

## 👋 Get Started

Click the 🐦, or run **Shorebird: Get Started**. Five steps, all in Lumide:

1. Install Shorebird.
2. Sign in with your browser.
3. Add Shorebird to your app. No terminal prompts.
4. Make your first release and ship it to the stores.
5. Change some Dart code and ship your first patch.

Starting from scratch? **New Project › Flutter › App with Shorebird** sets everything up in one go. The app shows the patch it runs, with a **Check for update** button, so you can watch code push work.

A few things trip everyone up, so the plugin tells you when they matter:
- Runs from Lumide are debug builds. They never get patches.
- The app downloads a patch in the background. Keep it open until the download ends, then close it and open it again.
- The iOS Simulator never gets patches. Use a real device.

## 🐦 Patchable or not

The status bar says `Patchable` or `Needs release`. Hover to see what changed.

Each changed native file, native plugin and asset gets a note right on the file.

It's instant and works offline. The plugin compares your code with your release's fingerprint, which it gets from:
- a release you made in Lumide,
- a git tag such as `v1.2.0+5` (handy for CI releases),
- or any commit you pick with **Shorebird: Compare with Release**.

## 🚀 Release and patch

- **Same build, every time.** Pick a run configuration, and its flavor, entry point and dart-defines go to the release. Patches reuse them.
- **Your Flutter**, not Shorebird's latest.
- **Patch to any track**, with a rollout percentage.
- **Blocked patch?** See why, and patch anyway without the blocked changes.
- **Check Patch** does a dry run first.
- **Caught before the build:** a Dart constraint Shorebird's Flutter can't meet, or a version that's already released. One click fixes both.
- **Preview** a release with a track's patch on your device.

## 🚦 Promote and roll back

- **Promote** your staged patch to stable in one click.
- **Set Patch Track** moves a patch to any of your app's tracks, or to a new one.
- **Raise Patch Rollout** takes a patch from 25% to 50%, then to everyone. No console needed.
- **Roll Back Patch** sends devices back to the previous patch on their next start. Changed your mind? Roll it forward.

Easy, right?

## 🩺 Setup problems in Problems

Problems in `shorebird.yaml`, `pubspec.yaml` and `shorebird doctor` show up in Problems, on the file and line they're about. Doctor runs again when you save those files.

## 💎 Snippets

With `shorebird_code_push` in your app, type in a Dart file:
- `shorebirdUpdate`: check for a patch and download it.
- `shorebirdRestartRequired`: whether a patch waits for the next start.
- `shorebirdPatchNumber`: the patch the app runs.

## 📦 Requirements

- **Lumide 0.25.0** or later.
- **Shorebird CLI**: the plugin installs it for you. Rollback needs 1.6.120, rollouts 1.6.139.
- **git**, to compare with release tags.

A new Shorebird out? The 🐦 menu offers **Update Shorebird**. Don't want the check? Turn off `shorebird.checkForUpdates`.

Works at your workspace's root or in a monorepo. Not using Shorebird in an app? Pick **Not for this app** to hide the 🐦.

## Commands

Everything is in the 🐦 menu, or in the Command Palette under **Shorebird:**.

| Command | What it does |
|---|---|
| **Get Started** | The setup steps, and how code push works |
| **Release** / **Patch** | `shorebird release` and `shorebird patch` with your build |
| **Check Patch** | A dry run for each platform |
| **Preview Release** | `shorebird preview` in a terminal |
| **Promote Patch to Stable** | Moves your staged patch to stable |
| **Set Patch Track** | Moves a patch to another track |
| **Raise Patch Rollout** | Takes a patch to more of its track |
| **Roll Back Patch** | Rolls a patch back, or forward |
| **Compare with Release** | Picks the code a release was built from |
| **Show Changes Since Release** | Lists what a patch can't ship |
| **Check for Patches in the App** | Adds `shorebird_code_push` |
| **Choose Flavor** | The flavor the plugin works on |
| **Doctor** / **Fix with Doctor** | `shorebird doctor`, and `--fix` |
| **Update** | `shorebird upgrade` in a terminal |
| **Init** / **Install** / **Log In** / **Log Out** / **Open Console** | The rest of the setup |

## Settings

| Key | Description |
|---|---|
| `shorebird.path` | The `shorebird` executable. Empty: your `PATH`, then `~/.shorebird/bin`. |
| `shorebird.doctorOnSave` | Run `shorebird doctor` when you save the files it checks. On by default. |
| `shorebird.checkForUpdates` | Check once a day for a new Shorebird, and offer to update it. On by default. |

## Development

`dart test` runs the unit tests. `tool/e2e/run.dart` runs the plugin against the real Shorebird CLI:

```bash
dart run tool/e2e/run.dart ~/Projects/my_app            # no builds
dart run tool/e2e/run.dart ~/Projects/my_app --builds   # releases and patches on your account
```

## Happy Coding 🦊
