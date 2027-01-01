import Foundation
import XCTest
@testable import PinfindCore

final class ProfileMigrationTests: XCTestCase {
    private let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let previous = "test.previous.\(UUID())"
    private let current = "test.current.\(UUID())"
    private lazy var defaults = UserDefaults(suiteName: current)!
    // A registered fallback is visible across suites even when no value was imported.
    private var saved: [String: Any] { defaults.persistentDomain(forName: current) ?? [:] }
    private var source: URL { support.appendingPathComponent(previous) }
    private var destination: URL { support.appendingPathComponent(current) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: previous)
        defaults.removePersistentDomain(forName: current)
        try FileManager.default.removeItem(at: support)
    }

    private func prepare(running: Bool = false) throws {
        try ProfileMigration.prepare(support: support, previous: previous, indexExtension: "previous", current: current,
                                     defaults: defaults, running: running)
    }

    func testCopiesOnlyOnceAndLeavesOriginalIntact() throws {
        let file = "external-drives/sample.pinfind"
        try FileManager.default.createDirectory(at: source.appendingPathComponent("external-drives"), withIntermediateDirectories: true)
        let original = source.appendingPathComponent("external-drives/sample.previous")
        try Data([1, 2]).write(to: original)
        try Data([0]).write(to: source.appendingPathComponent("index.previous"))
        defaults.setPersistentDomain(["hotKeyCode": 49, "pinyinEnabled": true, "SUFeedURL": "untrusted"], forName: previous)
        defaults.set(false, forKey: "pinyinEnabled")
        try prepare()
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent(file)), Data([1, 2]))
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("index.pinfind")), Data([0]))
        XCTAssertEqual(saved["hotKeyCode"] as? Int, 49)
        XCTAssertEqual(saved["pinyinEnabled"] as? Bool, false)
        XCTAssertNil(saved["SUFeedURL"])
        try Data([3]).write(to: destination.appendingPathComponent(file))
        defaults.removeObject(forKey: "hotKeyCode")
        try prepare()
        XCTAssertNil(saved["hotKeyCode"])
        XCTAssertEqual(try Data(contentsOf: original), Data([1, 2]))
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent(file)), Data([3]))
    }

    func testRunningPredecessorDefersImportUntilRetry() throws {
        defaults.setPersistentDomain(["hotKeyCode": 49], forName: previous)
        XCTAssertThrowsError(try prepare(running: true))
        XCTAssertNil(saved["hotKeyCode"])
        try prepare()
        XCTAssertEqual(saved["hotKeyCode"] as? Int, 49)
    }

    func testExistingDirectoryIsNeverReplacedOrMerged() throws {
        for dir in [source, destination] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        try Data([1]).write(to: source.appendingPathComponent("old"))
        try Data([2]).write(to: destination.appendingPathComponent("new"))
        try prepare()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), ["new"])
    }

    func testOfflineCatalogStillFindsAFileAfterMigration() throws {
        let volume = support.appendingPathComponent("synthetic-volume")
        try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
        try Data([1]).write(to: volume.appendingPathComponent("pinfind-example.txt"))
        let config = IndexConfig(rootPath: volume.path)
        let scan = try XCTUnwrap(PinfindCore.Scanner(config: config, threads: 1).run())
        let store = IndexStore(scan: scan, config: config)
        let name = "external-drives/" + UUID().uuidString
        let old = source.appendingPathComponent(name + ".previous")
        try store.save(to: old.path)
        try FileManager.default.removeItem(at: volume)
        try prepare()
        let migrated = destination.appendingPathComponent(name + ".pinfind")
        XCTAssertEqual(try Data(contentsOf: old), try Data(contentsOf: migrated))
        let offline = try XCTUnwrap(IndexStore.load(from: migrated.path))
        XCTAssertEqual(Searcher.search(Query.parse("pinfind-example"), in: offline)?.total, 1)
    }

    func testRefusesLinkedSourceWithoutLeavingPartialProfile() throws {
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: support)
        XCTAssertThrowsError(try prepare())
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertNil(saved["hotKeyCode"])
    }

    func testCopiedDatabaseCannotRedirectWritesBackToOriginal() throws {
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let original = source.appendingPathComponent("original.sqlite")
        try Data([4]).write(to: original)
        try FileManager.default.createSymbolicLink(at: source.appendingPathComponent("content.sqlite"), withDestinationURL: original)
        XCTAssertThrowsError(try prepare())
        XCTAssertEqual(try Data(contentsOf: original), Data([4]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testCleanInstallDoesNotImportDataThatAppearsLater() throws {
        try prepare()
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        defaults.setPersistentDomain(["hotKeyCode": 49], forName: previous)
        try prepare()
        XCTAssertNil(saved["hotKeyCode"])
    }

    func testConflictingCatalogsAbortWithoutPublishingPartialCopy() throws {
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for name in ["index.pinfind", "index.previous"] { try Data([1]).write(to: source.appendingPathComponent(name)) }
        XCTAssertThrowsError(try prepare())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: support.path), [previous])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: source.path).count, 2)
    }
}
