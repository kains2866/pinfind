import XCTest
import Darwin
import AppKit
import QuartzCore
@testable import PinfindCore
@testable import PinfindApp

final class ResultMergeBenchmarkTests: XCTestCase {
    func testSelectionInLargeSyntheticCatalog() throws {
        guard let path = ProcessInfo.processInfo.environment["PINFIND_PANEL_FIXTURES"], path.hasPrefix("/") else {
            throw XCTSkip("Requires the 20 disposable panel fixtures on an indexed volume")
        }
        let terms = (1...20).map { String(format: "PinfindFixture3829lab%03d", $0) }
        let targets = terms.map { path + "/" + $0 + ".txt" }
        for target in targets { _ = try XCTUnwrap(LocalFileAccess.metadata(target)) }
        let count = 4_600_000
        func makeStore() -> IndexStore {
            var buffer = ScanBuffer()
            for i in 1...count {
                let name: String
                if i.isMultiple(of: count / terms.count) { name = terms[i / (count / terms.count) - 1] + ".txt" }
                else if i.isMultiple(of: 10) { name = "项目报告-\(i).md" }
                else { name = "project-report-\(i).txt" }
                Array(name.utf8).withUnsafeBufferPointer {
                    buffer.append(id: UInt32(i), parent: 0, size: 32, mtime: 1, flags: PinfindFlag.userArea, depth: 1, kind: 3, name: $0)
                }
            }
            let output = ScanOutput(buffers: [buffer], count: count + 1, homeIndex: .max, elapsed: 0, finishedAt: 0)
            return IndexStore(scan: output, config: IndexConfig(rootPath: path))
        }
        let store = makeStore()
        store.write { store.buildHash() }
        let suite = "PinfindPanelBenchmark-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        _ = NSApplication.shared
        let panel = SearchPanel(snapshot: true, preferences: defaults), c = panel.searchController
        c.additionalSources = { [SearchSource(id: "fixture", displayName: "Fixture", isOnline: true, store: store)] }
        defer { panel.close() }
        panel.makeKeyAndOrderFront(nil); c.panelWillShow()
        var samples: [Double] = []
        for (term, target) in zip(terms, targets) {
            let start = CACurrentMediaTime()
            c.searchField.text = term; c.searchField.onChange?()
            while c.results.result?.query.raw != term || c.results.selectedItem?.path != target {
                guard CACurrentMediaTime() - start < 5 else { return XCTFail("Selection timed out for \(term)") }
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            }
            XCTAssertEqual(c.results.result?.count, 1)
            c.view.layoutSubtreeIfNeeded(); c.view.displayIfNeeded(); CATransaction.flush()
            XCTAssertTrue(c.makeFileActions().contains { $0.id == "open" && $0.enabled })
            samples.append((CACurrentMediaTime() - start) * 1000)
            c.searchField.text = ""; c.searchField.onChange?()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        let times = samples.sorted()
        print("PINFIND_PANEL entries=\(count) allocated_bytes=\(store.allocatedBytes) median_ms=\((times[9] + times[10])/2) p95_ms=\(times[18]) samples_ms=\(samples)")
    }
    private func catalog(_ id: String) -> SearchSource {
        var buffer = ScanBuffer()
        for i in 1...100_001 {
            let name = i == 100_001 ? "other.txt" : "report-\(i).txt"
            Array(name.utf8).withUnsafeBufferPointer {
                buffer.append(id: UInt32(i), parent: 0, size: 1, mtime: 1, flags: PinfindFlag.userArea, depth: 1, kind: 3, name: $0)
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
        guard ProcessInfo.processInfo.environment["PINFIND_MERGE_BENCHMARK"] == "1" else { throw XCTSkip("Opt-in merge benchmark") }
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
            print("PINFIND_MERGE stage=\(name) runs=20 median_ms=\((times[9] + times[10]) / 2) p95_ms=\(times[18]) median_heap_delta=\((memory[9] + memory[10]) / 2)")
        }
    }

    func testSingleDiskMixedContentBatches() throws {
        guard ProcessInfo.processInfo.environment["PINFIND_MERGE_BENCHMARK"] == "1" else { throw XCTSkip("Opt-in merge benchmark") }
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
            print("PINFIND_MERGE single_hits=\(size) runs=20 median_ms=\((samples[9] + samples[10]) / 2) p95_ms=\(samples[18])")
        }
    }
}
