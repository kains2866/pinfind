import AppKit
import XCTest
import PinfindCore
@testable import PinfindApp

final class SearchTransitionTests: XCTestCase {
    private let ego = LauncherApplication(path: "/Users/demo/Applications/Ego Apps.localized/X.app", name: "X", bundleID: "test.x", browser: "Ego")

    private func panel() throws -> SearchViewController {
        _ = NSApplication.shared
        let suite = "PinfindTransitions-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let panel = SearchPanel(snapshot: true, preferences: defaults)
        addTeardownBlock { panel.close(); defaults.removePersistentDomain(forName: suite) }
        let c = panel.searchController
        c.view.frame = NSRect(origin: .zero, size: Theme.panelSize)
        c.view.layoutSubtreeIfNeeded()
        c.openResource = { _ in XCTFail("Unexpected open"); return false }
        c.launchApplication = { _, _ in XCTFail("Unexpected launch") }
        c.hidePanel = {}
        return c
    }

    private func disk(_ c: SearchViewController, _ paths: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for path in paths {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        let config = IndexConfig(rootPath: root.path)
        let store = IndexStore(scan: try XCTUnwrap(Scanner(config: config, threads: 1).run()), config: config)
        store.write { store.buildHash() }
        c.additionalSources = { [.init(id: "startup", displayName: "", isOnline: true, store: store)] }
        return root
    }

    private func settle(_ c: SearchViewController) {
        let deadline = Date().addingTimeInterval(3)
        repeat {
            c.view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        } while c.searchInFlight && Date() < deadline
        XCTAssertFalse(c.searchInFlight)
        c.view.layoutSubtreeIfNeeded()
    }

    private func type(_ query: String, in c: SearchViewController) {
        c.searchField.text = query; c.searchField.onChange?(); settle(c)
    }

    private func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = [], in c: SearchViewController) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: 0, context: nil, characters: chars, charactersIgnoringModifiers: chars,
            isARepeat: false, keyCode: code))
        XCTAssertTrue(c.handleKey(event)); settle(c)
    }

    private func enter(_ name: String, in c: SearchViewController) throws {
        let count = try XCTUnwrap(c.results.result?.count)
        let row = try XCTUnwrap((0..<count).first { c.results.item(at: $0)?.name == name })
        c.results.onPointerSelection?(); c.results.select(row)
        try key(124, "\u{f703}", .command, in: c)
        XCTAssertTrue(c.browsingFolder)
    }

    func testBackRestoresOnlyTheFolderAndReturnOpensIt() throws {
        let c = try panel()
        let root = try disk(c, ["X-folder/a.txt", "X-report.txt"])
        c.applicationCatalog.replace([ego]); type("X", in: c)
        XCTAssertEqual(c.quickResults.selectedIndex, 0)
        try enter("X-folder", in: c)
        try key(33, "[", .command, in: c)
        XCTAssertEqual(c.quickResults.items, [.application(ego)])
        XCTAssertNil(c.quickResults.selectedIndex)
        XCTAssertEqual(c.results.selectedItem?.name, "X-folder")
        let opened = expectation(description: "Open the restored folder")
        c.openResource = { url in
            XCTAssertEqual(url.path, root.appendingPathComponent("X-folder").path)
            opened.fulfill(); return true
        }
        try key(36, "\r", in: c)
        wait(for: [opened], timeout: 1)
    }

    func testBackTracksTheFolderAcrossInsertionsAndDoesNotSubstituteDeletedTargets() throws {
        let c = try panel()
        let root = try disk(c, ["B-folder/a.txt", "C-folder/b.txt"])
        c.filters.options.sort = .name; c.filters.options.ascending = true
        type("folder", in: c); try enter("C-folder", in: c)
        let store = try XCTUnwrap(c.results.result?.store)
        let updater = IndexUpdater(config: IndexConfig(rootPath: root.path))
        let newFolder = root.appendingPathComponent("A-folder")
        try FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: true)
        _ = updater.apply([FSChange(path: newFolder.path)], to: store)
        c.indexChanged(); c.navigateBack(); settle(c)
        XCTAssertEqual(c.results.result?.count, 3)
        XCTAssertEqual(c.results.selectedItem?.name, "C-folder")
        try enter("C-folder", in: c)
        let oldFolder = root.appendingPathComponent("C-folder")
        try FileManager.default.removeItem(at: oldFolder)
        _ = updater.apply([FSChange(path: oldFolder.path)], to: store)
        c.indexChanged(); c.navigateBack(); settle(c)
        XCTAssertEqual(c.results.result?.count, 2)
        XCTAssertNil(c.results.selectedItem)
        try key(36, "\r", in: c)
    }

    func testNewQuerySupersedesPendingBackNavigation() throws {
        let c = try panel()
        _ = try disk(c, ["B-folder/a.txt", "C-folder/b.txt", "new-a.txt", "new-b.txt"])
        c.filters.options.sort = .name; c.filters.options.ascending = true
        type("folder", in: c); try enter("C-folder", in: c)
        c.navigateBack(); type("new-", in: c)
        XCTAssertEqual(c.results.selectedItem?.name, "new-a.txt")
    }

    func testSwitchingViewsRevealsSelectionInNewAndCachedLayouts() throws {
        let c = try panel()
        _ = try disk(c, (0..<80).map { "Example\($0).txt" })
        type("Example", in: c)
        let scroll = try XCTUnwrap(c.results.subviews.compactMap { $0 as? ResultScrollView }.first)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        for row in [79, 0, 53] {
            c.results.select(row)
            let path = try XCTUnwrap(c.results.selectedItem?.path)
            c.toolsBar.grid.performClick(nil); settle(c)
            let collection = c.results.grid.collection, index = IndexPath(item: row, section: 0)
            XCTAssertEqual(collection.selectionIndexPaths, [index])
            XCTAssertTrue(collection.indexPathsForVisibleItems().contains(index))
            XCTAssertEqual(c.results.selectedItem?.path, path)
            c.toolsBar.list.performClick(nil); settle(c)
            XCTAssertTrue(table.visibleRect.intersects(table.rect(ofRow: row)))
            XCTAssertEqual(c.results.selectedItem?.path, path)
        }
    }
}
