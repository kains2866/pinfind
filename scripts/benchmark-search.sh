#!/bin/bash
# Benchmark the production matcher without building the debug-only UI test fixtures.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/swift-environment.sh
mkdir -p build
project="$(mktemp -d "$PWD/build/search-benchmark.XXXXXX")"
trap 'rm -rf "$project"' EXIT
mkdir -p "$project/Sources" "$project/Tests/PinfindCoreTests"
for module in CPinfind PinfindCore; do
  ln -s "$PWD/Sources/$module" "$project/Sources/$module"
done
ln -s "$PWD/Tests/PinfindCoreTests/PublicSearchBenchmarkTests.swift" "$project/Tests/PinfindCoreTests/"
if [[ "${PINFIND_MERGE_BENCHMARK:-0}" == 1 || -n "${PINFIND_PANEL_FIXTURES:-}" ]]; then
  ln -s "$PWD/Sources/PinfindApp" "$project/Sources/PinfindApp"
  mkdir -p "$project/Tests/PinfindUITests"
  ln -s "$PWD/Tests/PinfindUITests/ResultMergeBenchmarkTests.swift" "$project/Tests/PinfindUITests/"
fi
cat > "$project/Package.swift" <<'SWIFT'
// swift-tools-version:5.10
import PackageDescription
import Foundation
let package = Package(name: "SearchBenchmark", platforms: [.macOS(.v14)], targets: [
    .target(name: "CPinfind", publicHeadersPath: "include"),
    .target(name: "PinfindCore", dependencies: ["CPinfind"]),
    .testTarget(name: "PinfindCoreTests", dependencies: ["PinfindCore", "CPinfind"])
], swiftLanguageVersions: [.v5])
if ProcessInfo.processInfo.environment["PINFIND_MERGE_BENCHMARK"] == "1" || ProcessInfo.processInfo.environment["PINFIND_PANEL_FIXTURES"]?.isEmpty == false {
    package.targets += [
        .target(name: "PinfindApp", dependencies: ["PinfindCore"], resources: [.copy("Resources/Icons"), .copy("Resources/Guide"), .copy("Resources/TopicIcons")], linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "PinfindUITests", dependencies: ["PinfindApp", "PinfindCore"])
    ]
}
SWIFT
if [[ "${PINFIND_SNAPSHOT_BENCHMARK:-0}" == 1 ]]; then
  # Keep fixture construction and allocator caches out of both measurements.
  export PINFIND_SNAPSHOT_FIXTURE="$project/catalog.pinfind"
  snapshot_test=(swift test --package-path "$project" -c release --jobs 1 --filter PublicSearchBenchmarkTests.testSavedCatalogResources)
  nice -n 15 env PINFIND_SNAPSHOT_MODE=prepare "${snapshot_test[@]}"
  for round in {0..5}; do
    modes=(copy mapped)
    if ((round % 2)); then modes=(mapped copy); fi
    for mode in "${modes[@]}"; do
      nice -n 15 env PINFIND_SNAPSHOT_MODE="$mode" PINFIND_SNAPSHOT_ROUND="$round" "${snapshot_test[@]}" --skip-build
    done
  done
else
  nice -n 15 env PINFIND_SEARCH_BENCHMARK=1 swift test --package-path "$project" -c release --jobs 1
fi
