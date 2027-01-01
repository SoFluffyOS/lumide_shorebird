# lumide_shorebird

[![pub package](https://img.shields.io/pub/v/lumide_shorebird.svg)](https://pub.dev/packages/lumide_shorebird) [![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT) [![Powered by SoFluffy](https://img.shields.io/badge/Powered%20by-SoFluffy-orange)](https://sofluffy.io)

[Shorebird](https://shorebird.dev) code push for [Lumide IDE](https://lumide.dev).

> **TL;DR**
> 1. Open your Flutter app and click the 🐦 in the status bar.
> 2. Follow **Get Started**: install, sign in, add Shorebird to your app.
> 3. Release once, then ship your Dart and asset changes as patches.
> 4. Watch the status bar: `Patchable` or `Needs release`.

A patch reaches your users without a store review. But touch native code, and you need a new release.

The annoying part? You usually find out AFTER a long build.

This plugin tells you **while you code**. Then you release, patch, preview and roll back without leaving the editor.

## 👋 Get Started

Click the 🐦, or run **Shorebird: Get Started**. Five steps, all in Lumide:

1. Install Shorebird.
2. Sign in with your browser.
3. Add Shorebird to your app. No terminal prompts.
4. Make your first release and ship it to the stores.
5. Change some Dart code and ship your first patch.

Starting from scratch? **New Project › Flutter › App with Shorebird** sets everything up in one go. The app shows the patch it runs, so you can watch code push work.

Three things trip everyone up:
- Debug builds never get patches, and runs from Lumide are debug builds.
- The iOS Simulator never gets patches. Use a real device.
- A patch downloads in the background. Keep the app open until it's done, then close it and open it again.

## 🐦 Patchable or not

| You changed | Does a patch ship it? |
|---|---|
| Dart code | Yes |
| An image or another asset | Yes, on Android and iOS |
| A new font | No |
| Native code, or a plugin that has some | No |

Hover the status bar to see what changed. Every file a patch can't ship gets a note that says why.

It's instant and works offline. The plugin compares your code with your last release, which it knows from:
- a release you made in Lumide,
- a git tag such as `v1.2.0+5` (handy for CI releases),
- or any commit you pick with **Shorebird: Compare with Release**.

Only touched a comment in a native file? Run **Shorebird: Check Patch**. If the build is the same, you're `Patchable` again.

## 🚀 Release and patch

- **Same build, every time.** Your run configuration's flavor, entry point and dart-defines go to the release. Patches reuse them.
- **Your Flutter**, not Shorebird's latest.
- **Caught before the build:** a version that's already released, or a Dart constraint Shorebird's Flutter can't meet. One click fixes both.
- **Patch to any track**, with a rollout percentage.
- **Blocked patch?** See why, and patch anyway without the blocked changes.
- **Preview** a release with its patch on your device.

Changed native code on iOS or macOS? Run **Check Patch** first. Shorebird can publish that patch anyway, WITHOUT your native changes. Check Patch lists what would be left out.

## 🚦 Promote and roll back

- **Promote** your staged patch to stable in one click.
- **Raise the rollout** from 25% to 50%, then to everyone.
- **Move a patch** to any of your app's tracks, or to a new one.
- **Roll back**, and devices return to the previous patch on their next start. Changed your mind? Roll it forward.

Easy, right?

## 🩺 Setup problems, where they are

Mistakes in `shorebird.yaml` and `pubspec.yaml`, and what `shorebird doctor` finds, show up in Problems on the line they're about.

## 💎 Snippets

With `shorebird_code_push` in your app, type in a Dart file:
- `shorebirdUpdate`: check for a patch and download it.
- `shorebirdRestartRequired`: whether a patch waits for the next start.
- `shorebirdPatchNumber`: the patch the app runs.

## 📦 Requirements

- **Lumide 0.25.0** or later.
- **git**, to compare with release tags.
- **Shorebird CLI.** The plugin installs it for you, and the 🐦 menu offers the update when a new one is out.

Already have Shorebird? Some features need at least:

| Feature | Needs |
|---|---|
| Roll back | Shorebird 1.6.120 |
| Rollouts | Shorebird 1.6.139 |
| Assets in patches | Shorebird 1.6.156, and a release made with Flutter 3.50.2 |
| **Check Patch** on iOS and macOS native code | Shorebird 1.6.159 |

Monorepos work too. Not using Shorebird in an app? Pick **Not for this app** to hide the 🐦.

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
| **Show Changes Since Release** | Lists what changed, and what a patch can't ship |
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
