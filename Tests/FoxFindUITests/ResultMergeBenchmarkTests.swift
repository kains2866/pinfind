import XCTest
import Darwin
@testable import FoxFindCore
@testable import FoxFindApp

final class ResultMergeBenchmarkTests: XCTestCase {
    private func catalog(_ id: String) -> SearchSource {
        var buffer = ScanBuffer()
        for i in 1...100_001 {
            let name = i == 100_001 ? "other.txt" : "report-\(i).txt"
            Array(name.utf8).withUnsafeBufferPointer {
                buffer.append(id: UInt32(i), parent: 0, size: 1, mtime: 1, flags: SiftFlag.userArea, depth: 1, kind: 3, name: $0)
            }
        }
        let scan = ScanOutput(buffers: [buffer], count: 100_002, homeIndex: .max, elapsed: 0, finishedAt: 0)
        return SearchSource(id: id, displayName: id, isOnline: id == "startup",
                            store: IndexStore(scan: scan, config: IndexConfig(rootPath: "/synthetic/" + id)))
    }

    private func inUse() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return Int(stats.size_in_use)
    }

    func testCachedCatalogsAndContentMerge() throws {
        guard ProcessInfo.processInfo.environment["FOX_MERGE_BENCHMARK"] == "1" else { throw XCTSkip("Opt-in merge benchmark") }
        let sources = ["startup", "usb", "archive"].map(catalog)
        let caches = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, SearchCache()) })
        let query = Query.parse("report")
        let hits = sources.flatMap { source in
            [1, 100_000, 100_001].map { SupplementaryHit(sourceID: source.id, entryID: UInt32($0), detail: "report") }
        }
        var merge = [Double](), supplement = [Double](), mergeBytes = [Int](), supplementBytes = [Int]()
        for i in 0...20 {
            let before = inUse(), start = DispatchTime.now().uptimeNanoseconds
            let result = try XCTUnwrap(MultiSearcher.search(query, in: sources, caches: caches))
            let elapsed = DispatchTime.now().uptimeNanoseconds - start, after = inUse()
            XCTAssertEqual(result.items.count, 300_000)
            XCTAssertEqual(result.sortedCount, 5_000)
            let base = SearchPresentation(result)
            let original = inUse(), t = DispatchTime.now().uptimeNanoseconds
            let combined = base.supplement(hits, options: .init())
            let extra = DispatchTime.now().uptimeNanoseconds - t, final = inUse()
            XCTAssertEqual(combined.count, 300_003)
            XCTAssertEqual(combined.sortedCount, result.sortedCount, "Content hits must not hide the partial ranking status")
            XCTAssertEqual(combined.row(299_999)?.source.id, "archive")
            XCTAssertEqual(combined.row(300_002)?.id, 100_001)
            if i > 0 {
                merge.append(Double(elapsed) / 1e6); supplement.append(Double(extra) / 1e6)
                mergeBytes.append(after - before); supplementBytes.append(final - original)
            }
        }
        for (name, samples, bytes) in [("catalogs", merge, mergeBytes), ("content", supplement, supplementBytes)] {
            let times = samples.sorted(), memory = bytes.sorted()
            print("FOX_MERGE stage=\(name) runs=20 median_ms=\((times[9] + times[10]) / 2) p95_ms=\(times[18]) median_heap_delta=\((memory[9] + memory[10]) / 2)")
        }
    }

    func testSingleDiskMixedContentBatches() throws {
        guard ProcessInfo.processInfo.environment["FOX_MERGE_BENCHMARK"] == "1" else { throw XCTSkip("Opt-in merge benchmark") }
        let source = catalog("startup")
        let base = SearchPresentation(try XCTUnwrap(Searcher.search(.parse("report"), in: source.store)))
        for size in [1, 2, 3, 8, 9, 64] {
            let hits = (0..<size).map { i in
                SupplementaryHit(sourceID: source.id, entryID: UInt32(100_001 - i * 1201), detail: "report")
            }
            var samples = [Double]()
            for i in 0...20 {
                let start = DispatchTime.now().uptimeNanoseconds
                let result = base.supplement(hits, options: .init())
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                XCTAssertEqual(result.count, 100_001)
                XCTAssertEqual(result.row(100_000)?.id, 100_001)
                if i > 0 { samples.append(Double(elapsed) / 1e6) }
            }
            samples.sort()
            print("FOX_MERGE single_hits=\(size) runs=20 median_ms=\((samples[9] + samples[10]) / 2) p95_ms=\(samples[18])")
        }
    }
}
