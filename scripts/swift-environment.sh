#!/bin/bash
# Source this file to pair the selected Swift compiler with its own macOS SDK.
# This changes only the current process, never xcode-select or system settings.
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  PINFIND_SWIFTC="$(xcrun --find swiftc)"
  case "$PINFIND_SWIFTC" in
    */Toolchains/*.xctoolchain/usr/bin/swiftc)
      export DEVELOPER_DIR="${PINFIND_SWIFTC%%/Toolchains/*}" ;;
    */CommandLineTools/usr/bin/swiftc)
      export DEVELOPER_DIR="${PINFIND_SWIFTC%/usr/bin/swiftc}" ;;
  esac
  unset PINFIND_SWIFTC
fi
# /usr/bin/python3 may inject a Command Line Tools SDK into child processes.
# Resolve the selected toolchain's SDK afresh; intentional cross-SDK builds can
# opt in explicitly through PINFIND_BUILD_SDKROOT.
export SDKROOT="${PINFIND_BUILD_SDKROOT:-$(env -u SDKROOT xcrun --sdk macosx --show-sdk-path)}"

# Swift Build can run the final clang driver without SDKROOT. Its --sysroot
# alone then records the deployment target as the SDK, enabling legacy AppKit.
pinfind_build_product() {
  nice -n 15 swift build "$@" -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDKROOT"
}

pinfind_verify_product_sdk() {
  local expected_sdk expected_min linked
  expected_sdk="$(xcrun --sdk "$SDKROOT" --show-sdk-version)" || return 1
  expected_min="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Resources/Info.plist)" || return 1
  linked="$(xcrun otool -l "$1" | awk '$1 == "minos" {min = $2} $1 == "sdk" {print $2 "/" min}')" || return 1
  if [[ "$linked" != "$expected_sdk/$expected_min" ]]; then
    echo "$1 linked with SDK/minimum $linked, expected $expected_sdk/$expected_min" >&2
    return 1
  fi
}
