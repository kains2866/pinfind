import Foundation
import CoreServices
import XCTest
@testable import PinfindCore

final class PublicSearchBenchmarkTests: XCTestCase {
    func testSavedCatalogResources() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["PINFIND_SNAPSHOT_FIXTURE"], let mode = env["PINFIND_SNAPSHOT_MODE"] else {
            throw XCTSkip("Opt-in saved catalog footprint, I/O and energy comparison")
        }
        let count = 4_600_000
        if mode == "prepare" {
            guard !FileManager.default.fileExists(atPath: path) else { return XCTFail("Fixture must be a new file") }
            var buffer = ScanBuffer()
            for i in 1...count {
                let name = i.isMultiple(of: 1000) ? "项目纪要-\(i).md" : "project-report-\(i).txt"
                Array(name.utf8).withUnsafeBufferPointer {
                    buffer.append(id: UInt32(i), parent: 0, size: 32, mtime: 1, flags: PinfindFlag.userArea, depth: 1, kind: 3, name: $0)
                }
            }
            let output = ScanOutput(buffers: [buffer], count: count + 1, homeIndex: .max, elapsed: 0, finishedAt: 0)
            try IndexStore(scan: output, config: IndexConfig(rootPath: "/Synthetic")).save(to: path)
            return
        }
        func usage() throws -> rusage_info_v6 {
            var info = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &info) { p in
                p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
            }
            try XCTSkipUnless(status == 0, "Requires process resource counters")
            return info
        }
        let queries = [("report-3945607", 1), ("项目纪要", 4600), ("xiangmujiyao", 4600), ("xmjy", 4600), ("no-match-792", 0)]
        let queue = DispatchQueue(label: "pinfind.snapshot-benchmark", qos: .userInteractive)
        let expectedIDs = Set(stride(from: UInt32(1000), through: UInt32(count), by: 1000))
        func measure(_ managed: Bool, round: Int) throws {
            let before = try usage()
            let start = DispatchTime.now().uptimeNanoseconds
            let store = try XCTUnwrap(managed ? IndexStore.loadSnapshot(from: path) : IndexStore.load(from: path))
            store.buildHash()
            let loadMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            let loaded = try usage()
            XCTAssertEqual(store.mappedNames != nil, managed)
            XCTAssertEqual(store.liveCount, count + 1)
            var times = [Double]()
            for _ in 0..<12 {
                for (text, expected) in queries {
                    let query = Query.parse(text, home: "/Demo", store: store)
                    let t = DispatchTime.now().uptimeNanoseconds
                    let result = try XCTUnwrap(queue.sync { Searcher.search(query, in: store) })
                    times.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)
                    XCTAssertEqual(result.total, expected, text)
                    if expected == 1 { XCTAssertEqual(result.items.first, 3_945_607) }
                    if expected == 4600 { XCTAssertEqual(Set(result.items), expectedIDs) }
                }
            }
            let end = try usage()
            // A new snapshot can evict an otherwise hot mapping. Measure the
            // first query after saving separately from steady-state searches.
            let output = path + ".\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: output) }
            let saveStart = DispatchTime.now().uptimeNanoseconds
            if managed { _ = try store.saveSnapshot(to: output) } else { try store.save(to: output) }
            let saveMs = Double(DispatchTime.now().uptimeNanoseconds - saveStart) / 1e6
            let saved = try usage()
            let query = Query.parse(queries[0].0, home: "/Demo", store: store)
            let t = DispatchTime.now().uptimeNanoseconds
            let hit = try XCTUnwrap(queue.sync { Searcher.search(query, in: store) })
            let postSaveMs = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
            XCTAssertEqual(hit.items, [3_945_607])
            let after = try usage()
            withExtendedLifetime(store) {}
            let metrics: [String: Any] = ["managed": managed, "round": round, "load_hash_ms": loadMs,
                "footprint_before": before.ri_phys_footprint, "footprint_loaded": loaded.ri_phys_footprint, "footprint_after_search": end.ri_phys_footprint,
                "footprint_delta": Int64(loaded.ri_phys_footprint) - Int64(before.ri_phys_footprint),
                "loaded_rss_delta": Int64(loaded.ri_resident_size) - Int64(before.ri_resident_size),
                "load_read_bytes": loaded.ri_diskio_bytesread - before.ri_diskio_bytesread,
                "load_nj": loaded.ri_energy_nj - before.ri_energy_nj,
                "save_ms": saveMs, "save_nj": saved.ri_energy_nj - end.ri_energy_nj,
                "save_read_bytes": saved.ri_diskio_bytesread - end.ri_diskio_bytesread,
                "post_save_ms": postSaveMs, "post_save_read_bytes": after.ri_diskio_bytesread - saved.ri_diskio_bytesread,
                "post_save_pageins": after.ri_pageins - saved.ri_pageins,
                "search_instructions": end.ri_instructions - loaded.ri_instructions,
                "search_nj": end.ri_energy_nj - loaded.ri_energy_nj,
                "search_read_bytes": end.ri_diskio_bytesread - loaded.ri_diskio_bytesread,
                "search_write_bytes": end.ri_diskio_byteswritten - loaded.ri_diskio_byteswritten,
                "search_pageins": end.ri_pageins - loaded.ri_pageins, "query_ms": times]
            let report = try JSONSerialization.data(withJSONObject: metrics, options: [.sortedKeys])
            FileHandle.standardError.write(Data("PINFIND_SNAPSHOT ".utf8) + report + Data([10]))
        }
        try measure(mode == "mapped", round: Int(env["PINFIND_SNAPSHOT_ROUND"] ?? "0") ?? 0)
    }

    /// Opt-in only. Compare warm, synchronous query APIs with identical filename coverage.
    func testScopedSpotlightComparison() throws {
        guard let parent = ProcessInfo.processInfo.environment["PINFIND_SPOTLIGHT_FIXTURES"], parent.hasPrefix("/") else {
            throw XCTSkip("Requires a disposable fixture location on an indexed volume")
        }
        let tag = "ff" + UUID().uuidString.prefix(8).lowercased()
        let root = URL(fileURLWithPath: parent, isDirectory: true).appendingPathComponent(tag)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let count = 3000
        for i in 0..<count {
            let name = "\(tag)-\(i % 2 == 0 ? "预算" : "invoice")-\(i).txt"
            try Data("fixture".utf8).write(to: root.appendingPathComponent(name))
        }
        let config = IndexConfig(rootPath: root.path, indexSystemDirs: true)
        let store = IndexStore(scan: try XCTUnwrap(Scanner(config: config, threads: 1).run()), config: config)
        store.write { store.buildHash() }
        XCTAssertEqual(store.liveCount, count + 1)
        func spotlight(_ term: String) throws -> Int {
            let expression = "kMDItemFSName == '*\(term)*'cd"
            let query = try XCTUnwrap(MDQueryCreate(nil, expression as CFString, nil, nil))
            MDQuerySetSearchScope(query, [root.path] as CFArray, 0)
            guard MDQueryExecute(query, UInt(kMDQuerySynchronous.rawValue)) else { throw XCTSkip("Metadata server unavailable") }
            defer { MDQueryStop(query) }
            return MDQueryGetResultCount(query)
        }
        let end = Date().addingTimeInterval(90)
        var indexed = try spotlight(tag)
        while indexed < count && Date() < end {
            Thread.sleep(forTimeInterval: 1); indexed = try spotlight(tag)
        }
        guard indexed == count else { throw XCTSkip("Spotlight indexed \(indexed)/\(count) test files. No comparable timing.") }
        _ = Pinyin.shared
        for (term, expected) in [("预算-1428", 1), ("invoice-2719", 1), ("预算", 1500), ("invoice", 1500), ("missing739", 0)] {
            var pinfind = [Double](), system = [Double]()
            for i in 0...30 {
                for measurePinfind in [i.isMultiple(of: 2), !i.isMultiple(of: 2)] {
                    let start = CFAbsoluteTimeGetCurrent()
                    let matches = measurePinfind ? Searcher.search(Query.parse(term), in: store)?.total : try spotlight(term)
                    let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                    guard matches == expected else { return XCTFail("Different coverage for \(term) in \(measurePinfind ? "Pinfind" : "Spotlight"): \(String(describing: matches))") }
                    if measurePinfind { pinfind.append(ms) } else { system.append(ms) }
                }
            }
            func summary(_ times: [Double]) -> String {
                let warm = times.dropFirst().sorted()
                return String(format: "first=%.3f median=%.3f p95=%.3f", times[0], (warm[14] + warm[15]) / 2, warm[28])
            }
            print("PINFIND_SPOTLIGHT count=\(count) matches=\(expected) query=\(term) ms Pinfind(\(summary(pinfind))) Spotlight(\(summary(system)))")
        }
    }
    func testSyntheticFilenameSearch() throws {
        guard ProcessInfo.processInfo.environment["PINFIND_SEARCH_BENCHMARK"] == "1" else { throw XCTSkip("Opt-in public synthetic search benchmark") }
        let count = 300_001
        var b = ScanBuffer()
        b.ids = (0..<count).map(UInt32.init); b.parents = Array(repeating: 0, count: count)
        b.sizes = Array(repeating: 4096, count: count); b.mtimes = Array(repeating: 1_790_000_000, count: count)
        b.flags = Array(repeating: 128, count: count); b.depths = Array(repeating: 1, count: count)
        b.kinds = Array(repeating: 3, count: count); b.flags[0] = 1; b.kinds[0] = 1
        let prefixes = ["Product plan", "产品规划", "Image", "README", "Meeting notes", "Budget"]
        let extensions = ["pdf", "docx", "jpg", "md", "txt", "xlsx"]
        for i in 0..<count {
            let name = i == 0 ? "" : String(format: "%@-%06d.%@", prefixes[i % 6], i, extensions[i % 6])
            b.nameLens.append(UInt32(name.utf8.count)); b.nameBytes.append(contentsOf: name.utf8)
            if i % 6 == 2 { b.kinds[i] = 4 }
        }
        let store = IndexStore(scan: ScanOutput(buffers: [b], count: count, homeIndex: .max, elapsed: 0, finishedAt: 0), config: IndexConfig(rootPath: "/PinfindSyntheticBenchmark"))
        _ = Pinyin.shared
        let queue = DispatchQueue(label: "pinfind.public-benchmark", qos: .userInteractive)
        var rows: [[String: Any]] = []
        for (text, expected) in [("Product", 50_000), ("产品", 50_000), ("chanpinguihua", 50_000), ("cpgh", 50_000),
                                 ("ext:pdf", 50_000), ("kind:image", 50_000), ("README-000003", 1), ("not-a-real-file", 0)] {
            let query = Query.parse(text, home: "/Demo", store: store)
            _ = queue.sync { Searcher.search(query, in: store) }
            var samples: [Double] = [], matches = 0
            for _ in 0..<60 {
                let start = CFAbsoluteTimeGetCurrent()
                let result = try XCTUnwrap(queue.sync { Searcher.search(query, in: store) })
                samples.append((CFAbsoluteTimeGetCurrent() - start) * 1000); matches = result.total
                XCTAssertEqual(matches, expected, text)
            }
            samples.sort()
            rows.append(["query": text, "matches": matches, "p50_ms": (samples[29] + samples[30]) / 2, "p95_ms": samples[56]])
        }
        #if DEBUG
        let configuration = "debug"
        #else
        let configuration = "release"
        #endif
        let report: [String: Any] = ["entries": count - 1, "runs_per_query": 60, "configuration": configuration, "allocated_index_bytes": store.allocatedBytes, "index": "memory-resident synthetic filenames", "queries": rows]
        print("PINFIND_SEARCH_BENCHMARK " + String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }
}
