import Foundation
import XCTest
@testable import PinfindCore

final class CoreAuditRegressionTests: XCTestCase {
    func testPinyinKeysLowercasesNonASCIIUppercaseMixedWithHan() {
        var full: [UInt8] = [], initials: [UInt8] = []
        let name = Array("会议Résumé.pdf".utf8)
        let hasHan = name.withUnsafeBufferPointer { Pinyin.shared.keys(for: $0, full: &full, initials: &initials) }
        XCTAssertTrue(hasHan)
        let decoded = String(decoding: full, as: UTF8.self)
        XCTAssertTrue(decoded.contains("résumé"), "Expected lowercased non-ASCII letters in \(decoded)")
        XCTAssertFalse(decoded.contains("R"), "Unexpected uppercase letter in \(decoded)")
    }

    func testIndexUpdaterNonASCIICaseOnlyRenameDoesNotCreateGhostDuplicate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pinfind-rename-audit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let upper = dir.appendingPathComponent("Übung.txt")
        let lower = dir.appendingPathComponent("übung.txt")
        try Data("hello".utf8).write(to: upper)

        // Only verify case-only rename on case-insensitive volumes (default macOS APFS).
        guard FileManager.default.fileExists(atPath: lower.path) else {
            throw XCTSkip("Case-sensitive volume")
        }

        let config = IndexConfig(rootPath: dir.path)
        let store = IndexStore(scan: try XCTUnwrap(Scanner(config: config).run()), config: config)
        store.buildHash()
        XCTAssertEqual(store.liveCount, 2) // root + Übung.txt

        try FileManager.default.moveItem(at: upper, to: lower)
        let updater = IndexUpdater(config: config)
        _ = updater.apply([
            FSChange(path: upper.path, flags: 0x00000800),
            FSChange(path: lower.path, flags: 0x00000800)
        ], to: store)

        XCTAssertEqual(store.liveCount, 2, "Case-only non-ASCII rename must update in-place without ghost duplicate")
        let found = Searcher.search(.parse("übung"), in: store)
        XCTAssertEqual(found?.items.count, 1)
    }
}
