import Foundation
import CoreServices
import XCTest
@testable import FoxFindCore

final class PublicSearchBenchmarkTests: XCTestCase {
    /// Opt-in only. Compare warm, synchronous query APIs with identical filename coverage.
    func testScopedSpotlightComparison() throws {
        guard let parent = ProcessInfo.processInfo.environment["FOX_SPOTLIGHT_FIXTURES"], parent.hasPrefix("/") else {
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
            var fox = [Double](), system = [Double]()
            for i in 0...30 {
                for measureFox in [i.isMultiple(of: 2), !i.isMultiple(of: 2)] {
                    let start = CFAbsoluteTimeGetCurrent()
                    let matches = measureFox ? Searcher.search(Query.parse(term), in: store)?.total : try spotlight(term)
                    let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                    guard matches == expected else { return XCTFail("Different coverage for \(term) in \(measureFox ? "Fox" : "Spotlight"): \(String(describing: matches))") }
                    if measureFox { fox.append(ms) } else { system.append(ms) }
                }
            }
            func summary(_ times: [Double]) -> String {
                let warm = times.dropFirst().sorted()
                return String(format: "first=%.3f median=%.3f p95=%.3f", times[0], (warm[14] + warm[15]) / 2, warm[28])
            }
            print("FOX_SPOTLIGHT count=\(count) matches=\(expected) query=\(term) ms Fox(\(summary(fox))) Spotlight(\(summary(system)))")
        }
    }
    func testSyntheticFilenameSearch() throws {
        guard ProcessInfo.processInfo.environment["FOX_SEARCH_BENCHMARK"] == "1" else { throw XCTSkip("Opt-in public synthetic search benchmark") }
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
        let store = IndexStore(scan: ScanOutput(buffers: [b], count: count, homeIndex: .max, elapsed: 0, finishedAt: 0), config: IndexConfig(rootPath: "/FoxFindSyntheticBenchmark"))
        _ = Pinyin.shared
        let queue = DispatchQueue(label: "foxfind.public-benchmark", qos: .userInteractive)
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
        print("FOX_SEARCH_BENCHMARK " + String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }
}
