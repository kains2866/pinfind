#!/bin/bash
# Benchmark the production matcher without building the debug-only UI test fixtures.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/swift-environment.sh
mkdir -p build
project="$(mktemp -d "$PWD/build/search-benchmark.XXXXXX")"
trap 'rm -rf "$project"' EXIT
mkdir -p "$project/Sources" "$project/Tests/FoxFindCoreTests"
for module in CFoxFind FoxFindCore; do
  ln -s "$PWD/Sources/$module" "$project/Sources/$module"
done
ln -s "$PWD/Tests/FoxFindCoreTests/PublicSearchBenchmarkTests.swift" "$project/Tests/FoxFindCoreTests/"
if [[ "${FOX_MERGE_BENCHMARK:-0}" == 1 || -n "${FOX_PANEL_FIXTURES:-}" ]]; then
  ln -s "$PWD/Sources/FoxFindApp" "$project/Sources/FoxFindApp"
  mkdir -p "$project/Tests/FoxFindUITests"
  ln -s "$PWD/Tests/FoxFindUITests/ResultMergeBenchmarkTests.swift" "$project/Tests/FoxFindUITests/"
fi
cat > "$project/Package.swift" <<'SWIFT'
// swift-tools-version:5.10
import PackageDescription
import Foundation
let package = Package(name: "SearchBenchmark", platforms: [.macOS(.v14)], targets: [
    .target(name: "CFoxFind", publicHeadersPath: "include"),
    .target(name: "FoxFindCore", dependencies: ["CFoxFind"]),
    .testTarget(name: "FoxFindCoreTests", dependencies: ["FoxFindCore", "CFoxFind"])
], swiftLanguageVersions: [.v5])
if ProcessInfo.processInfo.environment["FOX_MERGE_BENCHMARK"] == "1" || ProcessInfo.processInfo.environment["FOX_PANEL_FIXTURES"]?.isEmpty == false {
    package.targets += [
        .target(name: "FoxFindApp", dependencies: ["FoxFindCore"], resources: [.copy("Resources/Icons"), .copy("Resources/Guide"), .copy("Resources/TopicIcons")], linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "FoxFindUITests", dependencies: ["FoxFindApp", "FoxFindCore"])
    ]
}
SWIFT
if [[ "${FOX_SNAPSHOT_BENCHMARK:-0}" == 1 ]]; then
  # Keep fixture construction and allocator caches out of both measurements.
  export FOX_SNAPSHOT_FIXTURE="$project/catalog.oilfind"
  snapshot_test=(swift test --package-path "$project" -c release --jobs 1 --filter PublicSearchBenchmarkTests.testSavedCatalogResources)
  nice -n 15 env FOX_SNAPSHOT_MODE=prepare "${snapshot_test[@]}"
  for round in {0..5}; do
    modes=(copy mapped)
    if ((round % 2)); then modes=(mapped copy); fi
    for mode in "${modes[@]}"; do
      nice -n 15 env FOX_SNAPSHOT_MODE="$mode" FOX_SNAPSHOT_ROUND="$round" "${snapshot_test[@]}" --skip-build
    done
  done
else
  nice -n 15 env FOX_SEARCH_BENCHMARK=1 swift test --package-path "$project" -c release --jobs 1
fi
