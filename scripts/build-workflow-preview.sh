#!/bin/bash
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$TASK_ROOT"
export PINFIND_SPARKLE=0
source scripts/swift-environment.sh
if [[ "${1:-}" != --skip-build ]]; then
  bash scripts/build-llama.sh
  pinfind_build_product -c debug --jobs 1 --product Pinfind
fi
TASK_BIN="$(swift build -c debug --show-bin-path)"
pinfind_verify_product_sdk "$TASK_BIN/Pinfind"
PREVIEW_DIR="$TASK_ROOT/build/workflow-preview"
mkdir -p "$PREVIEW_DIR"
STAGING_DIR="$(mktemp -d "$PREVIEW_DIR/.app-staging.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT
OUTPUT_PATH="$PREVIEW_DIR/Pinfind Workflow Preview.app"
TASK_APP="$STAGING_DIR/Pinfind Workflow Preview.app"
mkdir -p "$TASK_APP/Contents/MacOS" "$TASK_APP/Contents/Resources"
cp "$TASK_BIN/Pinfind" "$TASK_APP/Contents/MacOS/Pinfind"
cp -R "$TASK_BIN/Pinfind_PinfindApp.bundle" "$TASK_APP/Contents/Resources/"
cp Resources/Pinfind.icns "$TASK_APP/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$TASK_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier io.github.kains2866.pinfind.workflow-preview' "$TASK_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleName Pinfind Workflow Preview' "$TASK_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName Pinfind Workflow Preview' "$TASK_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleShortVersionString 0.0.1-dev' "$TASK_APP/Contents/Info.plist"
# Inherit the current build number from Info.plist instead of presenting an old
# preview build as the latest candidate.
/usr/libexec/PlistBuddy -c 'Delete :CFBundleURLTypes' "$TASK_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :LSUIElement false' "$TASK_APP/Contents/Info.plist"
# The bundle ID selects the DEBUG-only synthetic demo before PinfindExtension
# initialization. Keep the Mach-O binary as the app executable so Launch Services
# and Accessibility share the same native process identity.
cp LICENSE "$TASK_APP/Contents/Resources/LICENSE.txt"
cp NOTICE.md THIRD-PARTY-NOTICES.md "$TASK_APP/Contents/Resources/"
cp -R LICENSES "$TASK_APP/Contents/Resources/"
codesign --force --sign - "$TASK_APP/Contents/MacOS/Pinfind"
codesign --force --sign - "$TASK_APP"
codesign --verify --deep --strict "$TASK_APP"
# Replace the entire generated preview so stale binaries and resources cannot survive a rename.
if [[ -e "$OUTPUT_PATH" ]]; then mv "$OUTPUT_PATH" "$STAGING_DIR/previous.app"; fi
if ! mv "$TASK_APP" "$OUTPUT_PATH"; then
  if [[ -e "$STAGING_DIR/previous.app" ]]; then mv "$STAGING_DIR/previous.app" "$OUTPUT_PATH"; fi
  exit 1
fi
printf '%s\n' "$OUTPUT_PATH"
