import XCTest
import Foundation
import Darwin
import CoreServices
@testable import PinfindCore

final class M7LiveTests: XCTestCase {
    private final class Fixture {
        let base: URL, root: URL, db: URL, config: IndexConfig
        init() throws {
            let raw = FileManager.default.temporaryDirectory.appendingPathComponent("PinfindM7Live-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
            let resolved = try XCTUnwrap(realpath(raw.path, nil)); defer { free(resolved) }
            base = URL(fileURLWithPath: String(cString: resolved))
            root = base.appendingPathComponent("tree"); db = base.appendingPathComponent("index.pinfind")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            config = IndexConfig(rootPath: root.path, indexDependencyDirs: true, indexPackageContents: true, indexSystemDirs: true)
        }
        deinit { try? FileManager.default.removeItem(at: base) }
        func mkdir(_ name: String) throws { try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true) }
        func file(_ name: String) throws { try Data([65]).write(to: root.appendingPathComponent(name)) }
        func remove(_ name: String) throws { try FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
        func move(_ a: String, _ b: String) throws { try FileManager.default.moveItem(at: root.appendingPathComponent(a), to: root.appendingPathComponent(b)) }
        func scan() throws -> IndexStore {
            let s = IndexStore(scan: try XCTUnwrap(Scanner(config: config, threads: 2).run()), config: config)
            s.write { s.buildHash() }; return s
        }
        func events(_ names: [String], flags: UInt32 = 0, id: UInt64 = 1) -> [FSChange] {
            names.map { FSChange(path: $0.isEmpty ? root.path : root.path + "/" + $0, flags: flags, eventId: id) }
        }
    }
    private struct Attributes: Equatable {
        let size: UInt32, mtime: UInt32, flags: UInt8, depth: UInt8, kind: UInt8
    }
    private func contents(_ s: IndexStore) -> [String: Attributes] {
        s.read {
            var out: [String: Attributes] = [:]
            for i in 0..<s.count where s.isLive(UInt32(i)) {
                out[s.path(UInt32(i))] = Attributes(size: s.sizeC[i], mtime: s.mtime[i], flags: s.flags[i], depth: s.depth[i], kind: s.kind[i])
            }
            return out
        }
    }
    @discardableResult private func eventually(_ predicate: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            if predicate() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        } while Date() < deadline
        return predicate()
    }
    func testT73RootRescanSkipsApply() throws {
        try skipIfCI("Live rescan scheduling is timing-sensitive in CI.")
        let f = try Fixture(); try f.mkdir("dir"); try f.file("dir/leaf.txt")
        let manager = IndexManager(config: f.config, dbURL: f.db)
        manager.start(); defer { manager.stop() }
        XCTAssertTrue(eventually { manager.state == .ready })
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let original = try XCTUnwrap(manager.store)
        var applies = 0, replacements = 0
        manager.onApply = { _ in applies += 1 }
        manager.onIndexChange = { replacements += 1 }
        manager.injectEvents(f.events([""], flags: UInt32(kFSEventStreamEventFlagMustScanSubDirs)), mustRescanAll: true)
        XCTAssertTrue(eventually { manager.store !== original && !manager.isRescanning })
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(applies, 0); XCTAssertEqual(replacements, 1)
        print("T73 apply=\(applies) rescan=\(replacements)")
    }
    func testT73LostEventsDuringRescanQueueRecovery() throws {
        try skipIfCI("Live rescan recovery scheduling is timing-sensitive in CI.")
        let f = try Fixture(); try f.file("leaf.txt")
        let manager = IndexManager(config: f.config, dbURL: f.db)
        let countLock = NSLock()
        var starts = 0, applies = 0
        manager.onRescanStart = { [weak manager] in
            countLock.lock(); starts += 1; let current = starts; countLock.unlock()
            if current == 1 { manager?.injectEvents(f.events([""], flags: UInt32(kFSEventStreamEventFlagMustScanSubDirs)), mustRescanAll: true) }
        }
        manager.start(); defer { manager.stop() }
        XCTAssertTrue(eventually { manager.state == .ready })
        // Drain startup replay before observing the explicitly injected loss.
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        manager.onApply = { _ in applies += 1 }
        manager.rescan()
        XCTAssertTrue(eventually {
            countLock.lock(); let count = starts; countLock.unlock()
            return count == 2 && !manager.isRescanning
        })
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(applies, 0)
        XCTAssertEqual(contents(try XCTUnwrap(manager.store)), contents(try f.scan()))
        print("T73 loss during rescan: recovery scans=2 apply=0")
    }
    func testDroppedEventBurstUsesOneRecoveryScan() throws {
        try skipIfCI("Checks real event queue timing during a burst of lost events.")
        let f = try Fixture(), manager = IndexManager(config: f.config, dbURL: f.db, settingsDefaults: nil)
        let lock = NSLock()
        var starts = 0
        manager.onRescanStart = { lock.lock(); starts += 1; lock.unlock() }
        func scans() -> Int { lock.lock(); defer { lock.unlock() }; return starts }
        manager.start(); defer { manager.stop() }
        XCTAssertTrue(eventually { manager.state == .ready })
        let flags = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped)
        // The host delivered 54 root-loss reports over roughly three seconds.
        // Space them evenly so the tiny fixture can finish a scan between reports.
        let start = ProcessInfo.processInfo.systemUptime
        for i in 0..<54 {
            if i == 52 { try f.file("last.txt") }
            manager.injectEvents(f.events([""], flags: flags), mustRescanAll: true)
            RunLoop.current.run(until: Date().addingTimeInterval(0.055))
        }
        XCTAssertTrue(eventually { scans() > 0 && !manager.isRescanning })
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("PINFIND_RECOVERY reports=54 scans=\(scans()) elapsed_s=\(elapsed)")
        XCTAssertEqual(scans(), 1)
        XCTAssertEqual(contents(try XCTUnwrap(manager.store)), contents(try f.scan()))
    }
    func testContinuousLossCannotPostponeRecoveryIndefinitely() throws {
        try skipIfCI("Checks the maximum delay of the live recovery timer.")
        let f = try Fixture(), manager = IndexManager(config: f.config, dbURL: f.db, settingsDefaults: nil)
        manager.start(); defer { manager.stop() }
        XCTAssertTrue(eventually { manager.state == .ready })
        let started = DispatchSemaphore(value: 0), start = ProcessInfo.processInfo.systemUptime
        manager.onRescanStart = { started.signal() }
        let flags = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagKernelDropped)
        repeat {
            manager.injectEvents(f.events([""], flags: flags), mustRescanAll: true)
            if started.wait(timeout: .now() + 0.1) == .success {
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                print("PINFIND_RECOVERY continuous_loss_start_s=\(elapsed)")
                XCTAssertGreaterThanOrEqual(elapsed, 3.9)
                return
            }
        } while ProcessInfo.processInfo.systemUptime - start < 5
        XCTFail("Continuous losses kept pushing back the recovery scan")
    }
    func testStopDuringDroppedEventRecoveryForcesFreshScanOnRestart() throws {
        let f = try Fixture(), manager = IndexManager(config: f.config, dbURL: f.db, settingsDefaults: nil)
        manager.start(); defer { if manager.state != .idle { manager.stop() } }
        XCTAssertTrue(eventually { manager.state == .ready })
        let initial = try XCTUnwrap(manager.store)
        let gate = DispatchSemaphore(value: 0)
        manager.onScannerCreated = { _ in _ = gate.wait(timeout: .now() + 3) }
        let flags = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagKernelDropped)
        manager.injectEvents(f.events([""], flags: flags), mustRescanAll: true)
        // Drain the event queue, then stop before a replacement can be published.
        _ = manager.explain(path: f.root.path)
        manager.stop(); gate.signal()
        let saved = try XCTUnwrap(IndexStore.load(from: f.db.path))
        XCTAssertTrue(saved.fsEventsUUID.isEmpty)
        XCTAssertEqual(contents(saved), contents(initial))
        try f.file("after-stop.txt")
        let next = IndexManager(config: f.config, dbURL: f.db, settingsDefaults: nil)
        let scanned = DispatchSemaphore(value: 0)
        next.onScannerCreated = { _ in scanned.signal() }
        next.start(); defer { next.stop() }
        XCTAssertTrue(eventually { next.state == .ready })
        XCTAssertEqual(scanned.wait(timeout: .now()), .success)
        XCTAssertEqual(contents(try XCTUnwrap(next.store)), contents(try f.scan()))
    }
    func testT74Phase2InvalidatesCacheAndNarrowing() throws {
        let f = try Fixture(); try f.file("leaf-old.txt")
        let s = try f.scan(), updater = IndexUpdater(config: f.config), options = SearchOptions()
        let previous = try XCTUnwrap(Searcher.search(Query.parse("leaf"), options: options, in: s))
        let cache = SearchCache(); cache.insert(previous)
        try f.remove("leaf-old.txt"); try f.mkdir("fresh/deep"); try f.file("fresh/deep/leaf-new.txt")
        var phase3Visited = false
        updater.onPhase3 = {
            phase3Visited = true
            XCTAssertGreaterThan(s.read { s.version }, previous.storeVersion)
            XCTAssertEqual(s.read { s.lastEventId }, 0)
            XCTAssertNil(cache.lookup(query: Query.parse("leaf"), options: options, store: s))
            let q = Query.parse("leaf ext:txt")
            let narrow = Searcher.search(q, options: options, in: s, previous: previous)
            let full = Searcher.search(q, options: options, in: s)
            XCTAssertEqual(narrow?.items, full?.items); XCTAssertEqual(narrow?.scores, full?.scores)
            XCTAssertFalse(narrow?.isNarrowed ?? true); XCTAssertEqual(full?.total, 0)
        }
        _ = updater.apply(f.events(["leaf-old.txt", "fresh"], id: 42), to: s)
        XCTAssertTrue(phase3Visited); XCTAssertEqual(s.lastEventId, 42)
        XCTAssertEqual(contents(s), contents(try f.scan()))
        print("T74 phase3 version advanced; cache miss; narrow/full equal")
    }
    func testExcludedBurstsKeepSearchResultsReusable() throws {
        let f = try Fixture(); try f.file("target.txt")
        var config = f.config
        config.userExcludedPaths = [f.root.path + "/excluded"]
        let store = IndexStore(scan: try XCTUnwrap(Scanner(config: config, threads: 1).run()), config: config)
        store.write { store.buildHash() }
        let updater = IndexUpdater(config: config), cache = SearchCache(), query = Query.parse("target")
        let original = try XCTUnwrap(Searcher.search(query, in: store))
        cache.insert(original)
        var hits = 0
        for batch in 1...100 {
            _ = updater.apply(f.events(["excluded/data-\(batch)"], id: UInt64(batch)), to: store)
            if cache.lookup(query: query, options: .init(), store: store) != nil { hits += 1 }
        }
        print("PINFIND_INDEX excluded_batches=100 cache_hits=\(hits)")
        XCTAssertEqual(hits, 100); XCTAssertEqual(store.lastEventId, 100)
        XCTAssertEqual(store.coverage[.userExcluded].count, 100)
        try f.remove("target.txt")
        _ = updater.apply(f.events(["target.txt"], id: 101), to: store)
        XCTAssertNil(cache.lookup(query: query, options: .init(), store: store))
        XCTAssertEqual(Searcher.search(query, in: store)?.total, 0)
    }
    func testReplayNeverRewindsCursorWhenBatchesOverlap() throws {
        let f = try Fixture(), s = try f.scan(), updater = IndexUpdater(config: f.config)
        _ = updater.apply(f.events([""], id: 101), to: s)
        try f.file("late.txt")
        _ = updater.apply(f.events(["late.txt"], id: 99), to: s)
        XCTAssertEqual(s.lastEventId, 101)
        XCTAssertNotNil(s.resolve(path: f.root.path + "/late.txt"))
    }
    func testExcludedEventPersistsWithoutNotifyingSearch() throws {
        let f = try Fixture()
        var config = f.config
        config.userExcludedPaths = [f.root.path + "/excluded"]
        let manager = IndexManager(config: config, dbURL: f.db, settingsDefaults: nil)
        manager.start(); defer { if manager.state != .idle { manager.stop() } }
        XCTAssertTrue(eventually { manager.state == .ready })
        let store = try XCTUnwrap(manager.store)
        manager.saveNow()
        let before = store.read { (store.version, store.lastEventId, store.coverage[.userExcluded].count) }
        var notifications = 0
        manager.onIndexChange = { notifications += 1 }
        manager.injectEvents(f.events(["excluded/new.txt"], id: before.1 + 1), mustRescanAll: false)
        // A real startup replay can arrive on either side of the injected batch.
        XCTAssertTrue(eventually { store.read { store.coverage[.userExcluded].count == before.2 + 1 } })
        RunLoop.current.run(until: Date().addingTimeInterval(1.1))
        manager.stop()
        let saved = try XCTUnwrap(IndexStore.load(from: f.db.path))
        XCTAssertGreaterThanOrEqual(saved.lastEventId, before.1 + 1)
        XCTAssertEqual(saved.lastEventId, store.read { store.lastEventId })
        XCTAssertEqual(saved.coverage[.userExcluded].count, before.2 + 1)
        XCTAssertEqual(store.read { store.version }, before.0)
        XCTAssertEqual(notifications, 0)
    }
    func testT75InheritedFlagsMatchFullScan() throws {
        let f = try Fixture(); try f.mkdir("Caches/deep"); try f.file("Caches/deep/leaf.txt")
        let s = try f.scan(), updater = IndexUpdater(config: f.config)
        func check(_ names: [String]) throws {
            _ = updater.apply(f.events(names), to: s)
            XCTAssertEqual(contents(s), contents(try f.scan()))
        }
        let path = f.root.path + "/Caches"
        XCTAssertEqual(chflags(path, UInt32(UF_HIDDEN)), 0); try check(["Caches"])
        XCTAssertEqual(chflags(path, 0), 0); try check(["Caches"])
        try f.move("Caches", "data"); try check(["Caches", "data"])
        try f.move("data", "node_modules"); try check(["data", "node_modules"])
        try f.move("node_modules", "plain"); try check(["node_modules", "plain"])
        try f.move("plain", "x.framework"); try check(["plain", "x.framework"])
        try f.move("x.framework", "plain"); try check(["x.framework", "plain"])
        // A case-only rename keeps the existing entry on an insensitive volume.
        try f.move("plain", "Caches"); try check(["plain", "Caches"])
        if !s.caseSensitiveNames {
            let before = s.resolve(path: f.root.path + "/Caches")
            try f.move("Caches", "CACHES"); try check(["Caches", "CACHES"])
            XCTAssertEqual(s.resolve(path: f.root.path + "/CACHES"), before)
        }
        print("T75 hidden/unhidden/noise/package/case-only flags match full scan")
    }
    func testT79ManyReconcileRootsUseTwoPasses() throws {
        let f = try Fixture()
        for i in 0..<100 { try f.mkdir("root-\(i)/deep"); try f.file("root-\(i)/deep/old.txt") }
        let s = try f.scan(), updater = IndexUpdater(config: f.config)
        for i in 0..<100 { try f.remove("root-\(i)/deep/old.txt"); try f.file("root-\(i)/new.txt") }
        var passes = 0; updater.onReconcilePass = { passes += 1 }
        let summary = updater.apply(f.events((0..<100).map { "root-\($0)" }, flags: UInt32(kFSEventStreamEventFlagMustScanSubDirs)), to: s)
        XCTAssertEqual(summary.scannedDirs, 100); XCTAssertEqual(passes, 2)
        XCTAssertEqual(contents(s), contents(try f.scan()))
        print("T79 roots=100 full-index passes=\(passes) removed=\(summary.removed)")
    }
    func testSiblingTreesAreMergedAsTheyAreRead() throws {
        let f = try Fixture(), s = try f.scan(), updater = IndexUpdater(config: f.config)
        // A punctuation-suffixed sibling sorts between a directory and its child.
        for name in ["a/b", "a-1", "aa"] { try f.mkdir(name); try f.file(name + "/hit.txt") }
        var opened = 0, firstMerge: Int?
        updater.onSubtreeDirectoryOpen = { _ in opened += 1 }
        updater.onMergeChunk = { if firstMerge == nil { firstMerge = opened } }
        let summary = updater.apply(f.events(["a", "a-1", "a/b", "aa"], flags: UInt32(kFSEventStreamEventFlagMustScanSubDirs)), to: s)
        XCTAssertEqual(summary.scannedDirs, 3)
        XCTAssertEqual(opened, 4)
        XCTAssertLessThan(try XCTUnwrap(firstMerge), opened)
        XCTAssertEqual(contents(s), contents(try f.scan()))
    }
    func testSiblingTreeWorkload() throws {
        guard ProcessInfo.processInfo.environment["PINFIND_INDEX_WORKLOAD"] == "1" else { throw XCTSkip("Opt-in directory burst") }
        let f = try Fixture(), s = try f.scan(), updater = IndexUpdater(config: f.config)
        let roots = (0..<1_000).map { "batch-\($0)" }
        for name in roots { try f.mkdir(name); try f.file(name + "/leaf.txt") }
        func heap() -> Int {
            var stats = malloc_statistics_t(); malloc_zone_statistics(nil, &stats)
            return Int(stats.size_in_use)
        }
        let events = f.events(roots, flags: UInt32(kFSEventStreamEventFlagMustScanSubDirs))
        let initial = heap()
        var peak = initial, chunks = 0
        updater.onMergeChunk = {
            if chunks.isMultiple(of: 50) { peak = max(peak, heap()) }
            chunks += 1
        }
        let summary = updater.apply(events, to: s)
        XCTAssertEqual(summary.scannedDirs, roots.count)
        XCTAssertEqual(contents(s), contents(try f.scan()))
        try s.save(to: f.db.path)
        let size = try XCTUnwrap(f.db.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        print("PINFIND_INDEX roots=\(roots.count) entries=\(s.liveCount) elapsed_ms=\(summary.elapsedMs) mutation_ms=\(summary.mutationMs) merge_sample_heap_delta=\(peak - initial) index_ram_bytes=\(s.allocatedBytes) index_disk_bytes=\(size)")
    }
    func testLiveManifestAcrossBurstsAndRestart() throws {
        guard ProcessInfo.processInfo.environment["PINFIND_INDEX_WORKLOAD"] == "1" else { throw XCTSkip("Opt-in native file event burst") }
        let f = try Fixture()
        var config = f.config
        config.userExcludedPaths = [f.root.path + "/excluded"]
        config.excludedExtensions = ["log"]
        for dir in ["a", "b", "excluded", "excluded-copy", "Demo.app/Contents", "node_modules/lib", ".git", "项目"] { try f.mkdir(dir) }
        var expected: Set<String> = ["a/same.txt", "b/same.txt", ".hidden", "LICENSE", "项目/项目纪要.md", "项目/cafe\u{301}.txt",
                                     "Demo.app/Contents/executable", "node_modules/lib/index.js", ".git/HEAD", "excluded-copy/keep.LOG.txt", "文件 📁.unknown"]
        for file in expected.union(["excluded/secret.txt", "a/debug.LOG"]) { try f.file(file) }
        func files(_ store: IndexStore) -> [String] {
            store.read {
                (1..<store.count).compactMap { i in
                    guard store.isLive(UInt32(i)), store.flags[i] & PinfindFlag.dir == 0 else { return nil }
                    return String(store.path(UInt32(i)).dropFirst(f.root.path.count + 1))
                }
            }
        }
        func verify(_ manager: IndexManager, _ stage: String) throws {
            let start = ProcessInfo.processInfo.systemUptime
            let ready = eventually {
                guard manager.state == .ready, let store = manager.store else { return false }
                let actual = files(store)
                return expected.count == actual.count && expected == Set(actual)
            }
            let store = try XCTUnwrap(manager.store), actual = files(store), paths = Set(actual)
            let missing = expected.subtracting(paths), extra = paths.subtracting(expected)
            print("PINFIND_MANIFEST stage=\(stage) expected=\(expected.count) missing=\(missing.count) stale_or_excluded=\(extra.count) duplicates=\(actual.count - paths.count) settle_ms=\((ProcessInfo.processInfo.systemUptime - start) * 1000)")
            XCTAssertTrue(ready, "\(stage): missing \(missing.prefix(4)), extra \(extra.prefix(4))")
            for (query, hits) in [("same.txt", ["a/same.txt", "b/same.txt"]), ("xmjy", ["项目/项目纪要.md"]), (".hidden", [".hidden"]), ("LICENSE", ["LICENSE"]), ("secret.txt", [])] {
                let result = try XCTUnwrap(Searcher.search(Query.parse(query), in: store))
                XCTAssertEqual(store.read { Set(result.items.map(store.path)) }, Set(hits.map { f.root.path + "/" + $0 }), query)
            }
        }
        let manager = IndexManager(config: config, dbURL: f.db, settingsDefaults: nil)
        manager.start(); defer { if manager.state != .idle { manager.stop() } }
        try verify(manager, "initial")
        for i in 0..<1_000 {
            let path = "a/item-\(i).txt"
            try f.file(path); expected.insert(path)
        }
        try verify(manager, "create")
        for i in 0..<1_000 {
            let path = "a/item-\(i).txt"
            expected.remove(path)
            if i % 4 == 0 { try f.remove(path); continue }
            let newPath = ["", "b/item-\(i).txt", "a/renamed-\(i).txt", "excluded/hidden-\(i).txt"][i % 4]
            try f.move(path, newPath)
            if i % 4 != 3 { expected.insert(newPath) }
        }
        try verify(manager, "mixed")
        manager.stop()
        try f.move("excluded/hidden-3.txt", "b/restored.txt"); expected.insert("b/restored.txt")
        try f.remove("a/renamed-2.txt"); expected.remove("a/renamed-2.txt")
        let restarted = IndexManager(config: config, dbURL: f.db, settingsDefaults: nil)
        restarted.start(); defer { restarted.stop() }
        try verify(restarted, "restart")
    }
    func testT79MergeChunksReleaseWriteLock() throws {
        try skipIfCI("The 20,000-entry merge stress test is performance-sensitive in CI.")
        let f = try Fixture(), s = try f.scan(), updater = IndexUpdater(config: f.config)
        try f.mkdir("large")
        for i in 0..<20_001 { try f.file("large/item-\(i).txt") }
        var chunks = 0, previousCount = 0, previousVersion: UInt64 = 0
        updater.onPhase3 = {
            s.read { previousCount = s.count; previousVersion = s.version }
        }
        updater.onMergeChunk = {
            // A fresh read lock is acquired after each chunk's write lock is released.
            s.read {
                XCTAssertLessThanOrEqual(s.count - previousCount, 20_000)
                XCTAssertGreaterThan(s.version, previousVersion)
                previousCount = s.count; previousVersion = s.version
            }
            chunks += 1
        }
        _ = updater.apply(f.events(["large"]), to: s)
        XCTAssertEqual(chunks, 2)
        XCTAssertEqual(contents(s), contents(try f.scan()))
        print("T79 large subtree chunks=\(chunks), read lock available and version advanced at each boundary")
    }
    func testT80ManagerImmediateStop() throws {
        try skipIfCI("The shutdown latency assertion is timing-sensitive in CI.")
        let f = try Fixture(), manager = IndexManager(config: f.config, dbURL: f.db)
        let start = Date(); manager.start(); manager.stop()
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 2); XCTAssertEqual(manager.state, .idle)
        print("T80 immediate manager stop=\(elapsed)s")
    }
}
