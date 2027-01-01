#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/swift-environment.sh
if [[ "$(uname -m)" != arm64 ]]; then
  echo 'This preview package requires an Apple silicon Mac.' >&2
  exit 1
fi
export PINFIND_SPARKLE=0
bash scripts/build-app.sh
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
RELEASE_ID="${PINFIND_RELEASE_ID:-$VERSION-preview.1}"
[[ "$RELEASE_ID" =~ ^[0-9A-Za-z.-]+$ ]] || { echo 'Invalid release ID' >&2; exit 1; }
APP='build/release/Pinfind.app'
mkdir -p dist
ARCHIVE="dist/Pinfind-$RELEASE_ID-macOS-arm64.zip"
codesign --verify --deep --strict "$APP"
cmp LICENSE "$APP/Contents/Resources/LICENSE.txt"
for notice in LICENSES/*.txt LICENSES/sources.json; do
  cmp "$notice" "$APP/Contents/Resources/$notice"
done
ditto -c -k --norsrc --noextattr --keepParent "$APP" "$ARCHIVE"
unzip -tq "$ARCHIVE"
(cd dist && shasum -a 256 "$(basename "$ARCHIVE")" > SHA256SUMS.txt)
echo "$ARCHIVE"
