#!/bin/bash
# Regenerate the app, guide and README assets with librsvg and macOS iconutil.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
icons="$work/Pinfind.iconset"
mkdir "$icons"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=''
        if [[ $scale == 2 ]]; then suffix=@2x; fi
        rsvg-convert -w "$((size * scale))" Resources/Pinfind.svg -o "$icons/icon_${size}x${size}${suffix}.png"
    done
done
iconutil -c icns "$icons" -o Resources/Pinfind.icns
cp "$icons/icon_256x256.png" docs/assets/icon.png
cp "$icons/icon_128x128.png" Sources/FoxFindApp/Resources/Guide/pinfind.png
