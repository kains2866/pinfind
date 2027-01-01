import XCTest
@testable import PinfindCore
@testable import PinfindApp

final class SearchPresentationMergeTests: XCTestCase {
    private func source(_ id: String, names: [String] = ["item.png", "item2.png", "extra.png", "other.png"]) -> SearchSource {
        var buffer = ScanBuffer()
        for (i, name) in names.enumerated() {
            Array(name.utf8).withUnsafeBufferPointer {
                buffer.append(id: UInt32(i + 1), parent: 0, size: UInt32(i), mtime: UInt32(i),
                              flags: PinfindFlag.userArea, depth: 1, kind: 4, name: $0)
            }
        }
        let store = IndexStore(scan: ScanOutput(buffers: [buffer], count: names.count + 1, homeIndex: .max, elapsed: 0, finishedAt: 0),
                               config: IndexConfig(rootPath: "/synthetic/" + id))
        store.write { store.buildHash() }
        return SearchSource(id: id, displayName: id, isOnline: id == "startup", store: store)
    }

    func testPartialRankingSurvivesDetailsAndAppendUntilExplicitSort() throws {
        let store = source("startup").store
        let partial = SearchResult(store: store, query: .parse("item"), options: .init(), items: [1, 2],
                                   total: 2, sortedCount: 1, elapsedMs: 0, scores: [500])
        let base = SearchPresentation(partial)
        let overlap = SupplementaryHit(sourceID: "startup", entryID: 2, detail: "in tail")
        let extra = SupplementaryHit(sourceID: "startup", entryID: 3, detail: "new")
        let details = base.supplement([overlap], options: .init())
        XCTAssertTrue(base.sameRows(as: details))
        XCTAssertFalse(base.sameMetadata(as: details))
        XCTAssertEqual(details.sortedCount, 1)
        let result = base.supplement([extra, overlap, extra], options: .init())
        XCTAssertEqual(result.sortedCount, 1)
        XCTAssertEqual(result.total, 3)
        XCTAssertEqual(result.detail(at: 1)?.detail, "in tail")
        XCTAssertEqual(result.detail(at: 2)?.detail, "new")
        XCTAssertNil(result.row(-1)); XCTAssertNil(result.row(3))
        XCTAssertTrue(result.withoutSupplements().sameRows(as: base))
        let sorted = base.supplement([extra, overlap], options: .init(sort: .size))
        XCTAssertEqual(sorted.sortedCount, 3)
        XCTAssertEqual((0..<3).compactMap { sorted.row($0)?.id }, [3, 2, 1])
        let only = base.supplement([extra, overlap], options: .init(), only: true)
        XCTAssertEqual(only.sortedCount, 2)
        XCTAssertEqual((0..<2).compactMap { only.row($0)?.id }, [3, 2])
    }

    func testLauncherExclusionsPreserveRankingSourcesAndContentRows() throws {
        let disk = source("startup", names: ["X.app", "X-report", "X-notes", "body"])
        let archive = source("archive", names: ["X.app"])
        let base = SearchPresentation(try XCTUnwrap(MultiSearcher.search(.parse("X"), in: [disk, archive])))
        let appPath = disk.store.path(1), notesPath = disk.store.path(3)
        let merged = base.supplement([.init(sourceID: disk.id, entryID: 4, detail: "body")], options: .init())
        let result = merged.excludingApplications(at: [appPath]).ranked(["file:startup|" + notesPath: 3, "file:startup|" + appPath: 5], options: .init())
        XCTAssertEqual(result.count, 4); XCTAssertEqual(result.total, 4); XCTAssertEqual(result.sortedCount, 4)
        XCTAssertNil(result.index(sourceID: disk.id, store: disk.store, id: 1, path: appPath))
        XCTAssertEqual(result.row(0)?.id, 3); XCTAssertEqual(result.detail(at: 3)?.detail, "body")
        for i in 0..<result.count {
            let row = try XCTUnwrap(result.row(i))
            XCTAssertEqual(result.index(sourceID: row.source.id, store: row.source.store, id: row.id, path: ""), i)
        }
        XCTAssertEqual(base.count, 4); XCTAssertEqual(merged.count, 5)
        XCTAssertNotNil(result.index(sourceID: archive.id, store: archive.store, id: 1, path: ""))
    }

    func testColdIndexHidesOnlyTheLaunchedBundleAndPreservesPartialSort() throws {
        var buffer = ScanBuffer()
        for (index, name) in ["Alpha.app", "Alpine.app", "Alps.app"].enumerated() {
            Array(name.utf8).withUnsafeBufferPointer {
                buffer.append(id: UInt32(index + 1), parent: 0, size: 0, mtime: 0, flags: PinfindFlag.userArea, depth: 1, kind: 2, name: $0)
            }
        }
        let store = IndexStore(scan: ScanOutput(buffers: [buffer], count: 4, homeIndex: .max, elapsed: 0, finishedAt: 0),
                               config: IndexConfig(rootPath: "/Applications"))
        XCTAssertFalse(store.hashReady)
        let base = SearchPresentation(SearchResult(store: store, query: .parse("Al"), options: .init(), items: [1, 2, 3],
                                                   total: 3, sortedCount: 2, elapsedMs: 0, scores: [100, 50]))
        let result = base.excludingApplications(at: [store.path(1), store.path(3)])
        XCTAssertEqual(result.sortedCount, 1); XCTAssertEqual(result.total, 1)
        XCTAssertEqual(result.row(0)?.id, 2); XCTAssertNil(result.row(1))
    }

    func testRepeatedRankingUsesDisplayedOrderAndPreservesOfflineSelection() throws {
        let a = source("startup"), b = source("archive")
        let base = SearchPresentation(try XCTUnwrap(MultiSearcher.search(.parse("item"), in: [a, b])))
        let hits: [SupplementaryHit] = [
            .init(sourceID: b.id, entryID: 2, detail: "existing"),
            .init(sourceID: b.id, entryID: 3, detail: "old"),
            .init(sourceID: a.id, entryID: 3, detail: "online"),
            .init(sourceID: b.id, entryID: 3, detail: "offline")
        ]
        let combined = base.supplement(hits, options: .init())
        XCTAssertEqual(combined.count, 6)
        let selected = try XCTUnwrap(combined.index(sourceID: b.id, store: b.store, id: 3, path: ""))
        XCTAssertEqual(combined.detail(at: selected)?.detail, "offline")
        XCTAssertEqual(combined.row(selected)?.source.isOnline, false)
        let first = combined.ranked(["file:archive|/synthetic/archive/extra.png": 2], options: .init())
        let second = first.ranked(["file:startup|/synthetic/startup/item2.png": 3], options: .init())
        XCTAssertEqual(second.row(0)?.id, 2)
        XCTAssertEqual(second.row(0)?.source.id, a.id)
        XCTAssertEqual(second.detail(at: 1)?.detail, "offline")
        XCTAssertEqual(second.index(sourceID: b.id, store: b.store, id: 3, path: ""), 1)
        XCTAssertEqual(Set((0..<second.count).compactMap { i in second.row(i).map { "\($0.source.id)-\($0.id)" } }).count, 6)
        XCTAssertFalse(first.sameRows(as: second))
        for i in 0..<second.count {
            let item = try XCTUnwrap(second.row(i))
            XCTAssertEqual(second.index(sourceID: item.source.id, store: item.source.store, id: item.id, path: ""), i)
        }
        let filtered = try XCTUnwrap(second.refined(.init(media: .portrait), reader: AssetMetadataReader(), cancelled: { false }, inspect: { path, _ in
            AssetMetadata(width: 10, height: path.contains("/archive/") ? 20 : 5)
        }))
        XCTAssertEqual(filtered.count, 3)
        XCTAssertEqual(filtered.detail(at: 0)?.detail, "offline")
        XCTAssertEqual(filtered.index(sourceID: b.id, store: b.store, id: 3, path: ""), 0)
        XCTAssertNil(filtered.index(sourceID: a.id, store: a.store, id: 3, path: ""))
    }

    func testLargeContentDedupCanCancelAndChecksExactIDsDespiteBucketCollisions() throws {
        let count = 16_384
        let store = source("startup", names: Array(repeating: "item.png", count: count) + ["extra.png"]).store
        let base = SearchPresentation(try XCTUnwrap(Searcher.search(.parse("item"), in: store)))
        let hits = ([count + 1] + Array(1...63)).map { SupplementaryHit(sourceID: "startup", entryID: UInt32($0), detail: "text") }
        var checks = 0
        let cancelled = base.supplement(hits, options: .init(), cancelled: { checks += 1; return checks == 3 })
        XCTAssertNil(cancelled)
        XCTAssertEqual(checks, 3)
        for size in [1, 2, 8, 9, 64] {
            let combined = base.supplement(Array(hits.prefix(size)), options: .init())
            XCTAssertEqual(combined.count, count + 1)
            XCTAssertEqual(combined.row(count)?.id, UInt32(count + 1))
            XCTAssertEqual(combined.detail(at: count)?.detail, "text")
        }
        let last = try XCTUnwrap(base.row(count - 1))
        XCTAssertEqual(base.supplement([.init(sourceID: "startup", entryID: last.id, detail: "overlap")], options: .init()).count, count)
    }

    func testAddingDetailsPreservesTiesInExplicitCatalogOrder() throws {
        let sources = [source("startup"), source("archive")]
        for sort in [SortKey.name, .size, .modified] {
            let options = SearchOptions(sort: sort)
            let found = try XCTUnwrap(MultiSearcher.search(.parse("item"), options: options, in: sources))
            let base = SearchPresentation(found)
            let combined = base.supplement([.init(sourceID: "archive", entryID: 1, detail: "hit")], options: options)
            XCTAssertTrue(base.sameRows(as: combined), "\(sort) reordered equal rows")
            XCTAssertTrue(combined.hasContentHits)
        }
    }

    func testRecentDedupOnlyUsesVisibleTwoHundredAcrossSources() throws {
        let names = (1...200).map { "image\($0).png" }
        let sources = [source("startup", names: names), source("archive", names: names)]
        let base = SearchPresentation(try XCTUnwrap(MultiSearcher.search(.parse(""), in: sources)))
        let result = base.supplement([.init(sourceID: "archive", entryID: 200, detail: "visible"),
                                      .init(sourceID: "archive", entryID: 1, detail: "outside")], options: .init())
        XCTAssertEqual(result.count, 201)
        XCTAssertEqual(result.detail(at: 200)?.detail, "outside")
        XCTAssertEqual(result.detail(at: 1)?.detail, "visible")
    }

    func testLargeCachedRefreshDoesNotWalkEveryDetailOnMainThread() throws {
        let sources = [source("archive", names: (1...6_000).map { "item\($0).png" } + ["other.png"])]
        let caches = ["archive": SearchCache()]
        var decorations = 0
        func snapshot() throws -> SearchPresentation {
            let found = try XCTUnwrap(MultiSearcher.search(.parse("item"), in: sources, caches: caches))
            let hits = (1...6_001).map { id in
                SupplementaryHit(sourceID: "archive", entryID: UInt32(id)) {
                    decorations += 1
                    return ("text", [])
                }
            }
            return SearchPresentation(found).supplement(hits, options: .init())
        }
        let a = try snapshot(), b = try snapshot()
        XCTAssertEqual(a.count, 6_001)
        XCTAssertTrue(a.sameRows(as: b))
        _ = a.sameMetadata(as: b)
        XCTAssertEqual(decorations, 0, "Prefer reloading visible cells to resolving every decoration")
    }
}
