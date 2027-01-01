#!/bin/bash
# Build offline distribution assets. Never upload or replace a published release.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/swift-environment.sh
: "${PINFIND_SIGN_IDENTITY:?Set PINFIND_SIGN_IDENTITY to an Apple signing identity}"
[[ $(uname -m) == arm64 && "$PINFIND_SIGN_IDENTITY" != - ]]
export PINFIND_SIGN_IDENTITY PINFIND_SPARKLE=1
info=Resources/Info.plist
version=$(plutil -extract CFBundleShortVersionString raw -o - "$info")
build=$(plutil -extract CFBundleVersion raw -o - "$info")
# The existing Sparkle private key stays in its original Keychain account.
account=$(plutil -extract CFBundleIdentifier raw -o - docs/references/previous-release.plist)
[[ $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ && $build =~ ^[1-9][0-9]*$ ]]
dest=${1:-dist/pinfind-v$version}
[[ -n $dest && ! -e $dest && ! -L $dest ]] || { echo 'Choose a new output directory' >&2; exit 2; }
python3 scripts/verify-isolation.py
python3 scripts/check-distribution.py
mkdir -p "$(dirname "$dest")"
stage=$(mktemp -d "$(dirname "$dest")/.pinfind.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/files" "$stage/image"
bash scripts/build-app.sh
app=build/release/Pinfind.app
tools=(.build/artifacts/*/Sparkle/bin)
[[ ${#tools[@]} == 1 && -x $tools/generate_appcast ]]
public=$(plutil -extract SUPublicEDKey raw -o - "$app/Contents/Info.plist")
[[ $("$tools/generate_keys" --account "$account" -p) == "$public" ]] || { echo 'Public key mismatch' >&2; exit 1; }
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/files/Pinfind-$version.zip"
prefix="https://github.com/kains2866/pinfind/releases/download/pinfind-v$version/"
"$tools/generate_appcast" --account "$account" --maximum-deltas 0 --download-url-prefix "$prefix" "$stage/files"
ditto "$app" "$stage/image/Pinfind.app"
ln -s /Applications "$stage/image/Applications"
dmg="$stage/files/Pinfind-$version.dmg"
hdiutil create -quiet -volname Pinfind -format UDZO -srcfolder "$stage/image" "$dmg"
dmg_sign=(codesign --sign "$PINFIND_SIGN_IDENTITY")
if [[ $PINFIND_SIGN_IDENTITY == 'Developer ID Application'* ]]; then dmg_sign+=(--timestamp); fi
"${dmg_sign[@]}" "$dmg"
python3 scripts/verify-updates.py "$stage/files"
(cd "$stage/files" && shasum -a 256 *.dmg *.zip appcast.xml > SHA256SUMS.txt)
mv "$stage/files" "$dest"
echo "$dest"
