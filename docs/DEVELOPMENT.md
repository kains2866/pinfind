# Development and distribution

## Requirements

Apple silicon Mac; deployment target macOS 14; Swift 5.10+ in Swift 5 language
mode. Install Xcode or Command Line Tools, Git and CMake. Ninja is optional on macOS. The local release
was built with Swift 6.4 on macOS 27.0.1. Older target versions still need hardware testing.

`bash scripts/build-llama.sh` downloads llama.cpp tag `b11461`, verifies commit
`4d756bc72bf00a4aacf410ae15a2d315f3db400d`, applies the included patch and compiles
static libraries under ignored `Vendor/`. If CMake is missing, the script's fallback
uses `uv` to install pinned CMake/Ninja into an ignored local environment.

```sh
source scripts/swift-environment.sh
bash scripts/build-llama.sh
CI=true swift test --jobs 1
python3 scripts/verify-isolation.py
python3 scripts/check-distribution.py
bash scripts/build-app.sh
bash scripts/package.sh
```

`CI=true` skips time-sensitive/real-machine tests. Real-model acceptance additionally
requires `PINFIND_TEST_MODELS` and `PINFIND_TEST_HELPER`; ordinary CI does not
download model weights. Never interpret skipped tests as passes.

During interactive development on the user's Mac, run only the affected suite with
`nice -n 15 env CI=true swift test --jobs 1 --filter <SuiteName>`. Do not run the
full suite and performance workloads concurrently or repeatedly rerun a failed
benchmark until it passes. Stop task-owned workloads when the user reports lag;
preserve indexes and downloaded models. Use simulated time and small synthetic
fixtures for scheduling checks. Large result sets, real models and frame-time
benchmarks belong in a separate acceptance session after resource pressure has
settled; they are not routine checks after every edit.

The app is written to `build/release/Pinfind.app`. Packaging creates an arm64 ZIP
and checksum file under `dist/`; it does not install, replace, or delete any app.
`--debug` builds permit isolated `--snapshot` rendering; release builds do not.
`PINFIND_SIGN_IDENTITY` selects a local identity. Named signatures enable Hardened Runtime. The default
source build offers manual DMG downloads.

For the [standard distribution](UPDATES.md), run
`PINFIND_SIGN_IDENTITY='Apple Development' bash scripts/build-updates.sh`.
This embeds Sparkle, signs the app and DMG, and signs the ZIP and appcast with
Pinfind's Sparkle key. This path requires no Developer ID or notarization credentials.
Document the [first-launch approval](GETTING-STARTED.md#first-launch) with each download.

`scripts/swift-environment.sh` pairs Swift with the SDK belonging to the same
developer directory, within the current shell only. Build, package and screenshot
scripts load it automatically. This avoids mixing an Xcode compiler with a newer
Command Line Tools SDK; it does not change the machine's `xcode-select` setting.

Use the packaged app for appearance checks. `build-app.sh` passes the SDK path to
the final Clang driver and validates `LC_BUILD_VERSION` for both executables.
On Swift Build, a plain `swift build` can record the minimum OS as the linked SDK
and trigger legacy AppKit controls. Check `xcrun vtool -show-build` on the app
executable. `minos` stays at 14.0 and `sdk` should match the selected macOS SDK.

## UI design contract

Read [UI-DESIGN-SYSTEM.md](UI-DESIGN-SYSTEM.md) before changing or adding an
interface. It records the approved visual language, shared components, interaction
rules and acceptance checklist. Match the search window's light and dark glass
in new features, including changes while a window is open. See [workflow validation](references/validation/2026-10-18-workflow-tools.md)
for the current local acceptance boundary.

Use `PINFIND_SETTINGS_SNAPSHOTS` with `SettingsPresentationTests` to exercise the three
appearance choices and the continuous slider. `PINFIND_GLASS_SNAPSHOTS` enables
WindowServer captures of the synthetic test windows when screen capture is already
available. `PINFIND_GLASS_OFFSCREEN` captures the view hierarchy without compositor effects.
Set each variable to a separate output directory. Debug settings snapshots use a
fictional folder and never open the user's content databases. For content previews
use an isolated `PINFIND_TEST_PROFILE` with an explicit synthetic `--db`.

To check native controls in the linked Debug app, add `--settings-glass 0`,
`60` or `100` to a settings snapshot. This briefly activates the settings window
with synthetic wallpaper. Capture requires existing access and a key window.
The command fails if the window loses focus. It accepts no index argument.
Settings uses the AppKit preference toolbar with SF Symbols and localized labels.
The full-size glass background extends behind it. The scroll view stays below the
toolbar. Offscreen snapshots include the window frame and may show inactive controls.
Use a live Debug snapshot to check selection, contrast and spacing in an active window.

Use `--settings-page` with `general`, `index`, `scope`, `content`, `drives`, `chats` or
`about`. `--settings-scroll` applies to the selected page. The shortcut example uses
Option-Space without changing or registering a real shortcut. `PINFIND_PALETTE_CAPTURE`
points to an existing output directory for the action menu wheel and drag test.

```sh
bash scripts/build-app.sh --debug
"build/debug/Pinfind.app/Contents/MacOS/Pinfind" --snapshot "$PWD/build/settings.png" \
  --state settings --appearance light --language zh --settings-glass 100
```

## Command-Space checks

`SpotlightShortcutTests` uses isolated preferences and simulated permissions, event
taps and workspace notifications. Set `PINFIND_SHORTCUT_SNAPSHOTS` to an existing
directory to save the bilingual General pane throughout the interaction test.
These tests never request Accessibility access or send global keystrokes.

For a live check, use a separate test session with Spotlight bound to ⌘ Space and
a different global shortcut in Pinfind. Verify that each shortcut opens and closes
the same panel exactly once and that no system search appears alongside it. Check
that ⌘ Space opens system search after turning the option off, quitting, and force
quitting the test process. Leave the system shortcut enabled throughout. Verify
permission denial, revocation and reauthorization on the signed app before release.

## Modules

| Directory | Responsibility |
| --- | --- |
| `Sources/CPinfind` | Upstream-derived C matching and directory primitives |
| `Sources/PinfindCore` | Filename index, queries, events and persistence |
| `Sources/PinfindApp` | Native AppKit UI; bilingual `L10n.swift` |
| `Sources/PinfindContent` | Content extraction, SQLite indexes, semantic integration |
| `Sources/PinfindSemanticCore`, `Sources/LlamaRuntime`, `Sources/SemanticWorker` | Shared model contracts and isolated embedding helper |

`PinfindRelease` checks GitHub. `UpdateManager` coordinates the menu, panel and
About settings. `UpdateTransfer` handles one verified installation with Sparkle.
The earlier JSON updater and installer in the core remain disconnected from the app.
Run `scripts/verify-isolation.py` to check the update source, settings and identity.

## Naming and upgrade compatibility

The local app uses `io.github.kains2866.pinfind` for the bundle, preferences,
Application Support and CLI cache directories. Its URL scheme is `kains-pinfind`.
See [upgrade behavior](UPDATES.md) for the one-time copy from the previous Pinfind profile.
The main executable is `Pinfind`, with `pinfind-cli` and `pinfind-semantic-worker` as separate products. Regenerate the app icon from
`Resources/Pinfind.svg` with `bash scripts/render-icon.sh` using librsvg and iconutil.
Upstream attribution remains in the licenses and notices.

## Repository contents

The public repository includes application code, tests, licenses, build scripts and
user/developer documentation. The website and internal design/marketing drafts are
maintained privately outside this repository. App ZIPs contain neither tests nor website files.

## Release procedure

Build/test from the tagged source. Verify `codesign --verify --deep --strict`, ZIP
integrity, `LICENSES/` in the app bundle and hashes. Check the archive contains no
user database, downloaded model or secret. GitHub Release descriptions contain only
version-specific additions, improvements and fixes, matching CHANGELOG.md. Keep
installation, licensing, attribution and validation details in the project documentation.
Review all assets again before changing repository visibility.

## Hosted CI

A ready-to-enable macOS workflow is stored in `docs/ci-macos.yml`. Hosted Actions
remain disabled. After deciding to enable CI, move
it to `.github/workflows/ci.yml` with an appropriately scoped credential and enable
Actions. Local test results are not presented as a hosted CI run.
