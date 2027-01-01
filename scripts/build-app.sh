#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"
source scripts/swift-environment.sh
CONFIGURATION=release
if [[ "${1:-}" == --debug ]]; then CONFIGURATION=debug; fi
OUTPUT_PATH="$PROJECT_DIR/build/$CONFIGURATION/Pinfind.app"
BUILD_JOBS="${PINFIND_BUILD_JOBS:-1}"
if ! [[ "$BUILD_JOBS" =~ ^[1-9][0-9]*$ ]]; then echo 'PINFIND_BUILD_JOBS must be a positive integer' >&2; exit 1; fi
bash scripts/build-llama.sh
BINARY_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"
for product in pinfind-semantic-worker Pinfind; do
  pinfind_build_product -c "$CONFIGURATION" --jobs "$BUILD_JOBS" --product "$product"
  pinfind_verify_product_sdk "$BINARY_DIR/$product"
done
mkdir -p "$(dirname "$OUTPUT_PATH")"
STAGING_DIR="$(mktemp -d "$PROJECT_DIR/build/$CONFIGURATION/.app-staging.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT
APP_PATH="$STAGING_DIR/Pinfind.app"
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources" "$APP_PATH/Contents/Helpers"
cp "$BINARY_DIR/pinfind-semantic-worker" "$APP_PATH/Contents/Helpers/pinfind-semantic-worker"
cp "$BINARY_DIR/Pinfind" "$APP_PATH/Contents/MacOS/Pinfind"
if [[ "$CONFIGURATION" == release ]]; then
  strip -S "$APP_PATH/Contents/MacOS/Pinfind" "$APP_PATH/Contents/Helpers/pinfind-semantic-worker"
fi
cp Resources/Info.plist "$APP_PATH/Contents/Info.plist"
mkdir -p "$APP_PATH/Contents/Resources/References"
cp docs/references/previous-release.plist "$APP_PATH/Contents/Resources/References/"
cp -R "$BINARY_DIR/Pinfind_PinfindApp.bundle" "$APP_PATH/Contents/Resources/"
cp Resources/Pinfind.icns "$APP_PATH/Contents/Resources/AppIcon.icns"
cp LICENSE "$APP_PATH/Contents/Resources/LICENSE.txt"
cp NOTICE.md "$APP_PATH/Contents/Resources/NOTICE.md"
cp -R LICENSES "$APP_PATH/Contents/Resources/"
cp THIRD-PARTY-NOTICES.md "$APP_PATH/Contents/Resources/THIRD-PARTY-NOTICES.md"
identity=${PINFIND_SIGN_IDENTITY:--}
SIGN_ARGS=(--force --sign "$identity")
if [[ "$identity" != - ]]; then
  SIGN_ARGS+=(--options runtime)
  if [[ "$identity" == 'Developer ID Application'* ]]; then SIGN_ARGS+=(--timestamp); fi
fi
if [[ ${PINFIND_SPARKLE:-0} == 1 ]]; then
  PINFIND_SIGN_IDENTITY="$identity" bash scripts/embed-sparkle.sh "$APP_PATH"
elif otool -L "$APP_PATH/Contents/MacOS/Pinfind" | grep -F 'Sparkle.framework' >/dev/null; then
  echo 'Unexpected Sparkle dependency in a manual build' >&2; exit 1
fi
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_PATH/Contents/Info.plist")"
codesign "${SIGN_ARGS[@]}" --identifier "$BUNDLE_ID.semantic" "$APP_PATH/Contents/Helpers/pinfind-semantic-worker"
codesign "${SIGN_ARGS[@]}" --identifier "$BUNDLE_ID" "$APP_PATH"
codesign --verify --deep --strict --all-architectures "$APP_PATH"
# Replace only the generated bundle after validation. Never merge old SwiftPM
# resource bundles into a new build, or touch the installed application here.
if [[ -e "$OUTPUT_PATH" ]]; then mv "$OUTPUT_PATH" "$STAGING_DIR/previous.app"; fi
if ! mv "$APP_PATH" "$OUTPUT_PATH"; then
    if [[ -e "$STAGING_DIR/previous.app" ]]; then mv "$STAGING_DIR/previous.app" "$OUTPUT_PATH"; fi
    exit 1
fi
printf '%s\n' "$OUTPUT_PATH"
