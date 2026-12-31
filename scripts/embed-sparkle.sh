#!/bin/bash
set -euo pipefail
app=${1:?Expected staged app}
identity=${PINFIND_SIGN_IDENTITY:?Provide a named signing identity}
[[ "$identity" != - ]]
roots=(.build/artifacts/*/Sparkle)
[[ ${#roots[@]} == 1 && -d ${roots[0]} ]]
root=${roots[0]}
framework="$app/Contents/Frameworks/Sparkle.framework"
mkdir -p "$app/Contents/Frameworks"
ditto "$root/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
cp "$root/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE"
args=(--force --sign "$identity" --options runtime)
if [[ $identity == 'Developer ID Application'* ]]; then args+=(--timestamp); fi
version="$framework/Versions/B"
for part in "$version"/XPCServices/*.xpc "$version/Autoupdate" "$version/Updater.app" "$framework"; do
    codesign "${args[@]}" "$part"
done
codesign --verify --deep --strict --all-architectures "$framework"
binary=$(plutil -extract CFBundleExecutable raw -o - "$app/Contents/Info.plist")
otool -L "$app/Contents/MacOS/$binary" | grep -F '@rpath/Sparkle.framework/' >/dev/null
otool -l "$app/Contents/MacOS/$binary" | grep -F 'path @executable_path/../Frameworks ' >/dev/null
