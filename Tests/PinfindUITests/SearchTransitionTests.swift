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

    private func conversations(in c: SearchViewController) throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let suite = "PinfindTopics-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { try? FileManager.default.removeItem(at: home); defaults.removePersistentDomain(forName: suite) }
        let url = home.appendingPathComponent("topics.sqlite"), index = try AITopicIndex(url: url)
        for title in ["Orchid", "Cactus"] { try index.upsert(.init(id: UUID().uuidString, provider: .codex, title: title)) }
        let manager = AITopicManager(defaults: defaults, url: url, locations: .init(home: home), detectProviders: { [.codex] })
        addTeardownBlock { manager.stop() }
        manager.installSnapshot(url: url); c.aiTopics = manager; c.filters.selectConversations()
        type("Orchid", in: c)
        XCTAssertEqual(c.conversations.selected?.title, "Orchid")
    }

    func testConversationChangeRetiresPreviousTargetBeforeReturn() throws {
        let c = try panel(); try conversations(in: c)
        let opened = expectation(description: "Open only the new conversation")
        c.openConversationClient = { topic, done in
            if topic.title == "Cactus" { opened.fulfill() } else { XCTFail("Opened the previous conversation") }
            done(.dispatched)
        }
        c.searchField.text = "Cactus"; c.searchField.onChange?()
        XCTAssertNil(c.conversations.selected)
        XCTAssertFalse(c.makeActions().contains { $0.id == "topicOpen" })
        try key(36, "\r", in: c)
        XCTAssertEqual(c.conversations.selected?.title, "Cactus")
        try key(36, "\r", in: c); wait(for: [opened], timeout: 2)
    }

    func testSavedConversationAndFileNavigationRestoreTheirOwnCategories() throws {
        let c = try panel()
        let root = try disk(c, ["invoice.txt", "Orchid.txt", "work/book.txt"])
        c.filters.select(3); type("invoice", in: c)
        c.enterFolder(root.appendingPathComponent("work").path); settle(c)
        try conversations(in: c)
        try key(2, "d", [.command, .shift], in: c)
        type("Cactus", in: c); try key(33, "[", .command, in: c)
        XCTAssertFalse(c.filters.aiSelected); XCTAssertEqual(c.filters.options.kind, 3)
        XCTAssertEqual(c.results.selectedItem?.name, "invoice.txt")
        try key(30, "]", .command, in: c)
        XCTAssertTrue(c.filters.aiSelected); XCTAssertEqual(c.conversations.selected?.title, "Cactus")
        c.filters.select(0); settle(c)
        let menu = c.makeSearchLibraryMenu()
        let row = try XCTUnwrap(menu.items.firstIndex { ($0.representedObject as? SavedSearch)?.query == "Orchid" })
        XCTAssertTrue(menu.items[row].title.contains(L10n.text("topicsTitle")))
        menu.performActionForItem(at: row); settle(c)
        XCTAssertTrue(c.filters.aiSelected); XCTAssertEqual(c.conversations.selected?.title, "Orchid")
        XCTAssertNil(c.results.selectedItem)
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
        let replacement = root.appendingPathComponent("D-folder")
        try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: true)
        _ = updater.apply([FSChange(path: replacement.path)], to: store)
        c.startSearch(preserveSelection: true); settle(c)
        XCTAssertEqual(c.results.result?.count, 3)
        XCTAssertNil(c.results.selectedItem)
        try key(36, "\r", in: c)
        try key(125, "\u{f701}", in: c)
        XCTAssertEqual(c.results.selectedItem?.name, "A-folder")
    }

    func testExplicitBundleQueryDoesNotAutomaticallyOpenASuffixMatch() throws {
        let c = try panel()
        _ = try disk(c, ["Firefox.app/Contents/Info.plist"])
        type("X.APP", in: c)
        XCTAssertEqual(c.results.item(at: 0)?.name, "Firefox.app")
        XCTAssertNil(c.results.selectedItem)
        try key(36, "\r", in: c)
        c.startSearch(preserveSelection: true); settle(c)
        XCTAssertNil(c.results.selectedItem)
        try key(125, "\u{f701}", in: c)
        XCTAssertEqual(c.results.selectedItem?.name, "Firefox.app")
        c.panelWillHide(); c.panelWillShow()
        c.startSearch(preserveSelection: true); settle(c)
        XCTAssertEqual(c.results.selectedItem?.name, "Firefox.app")
        try key(115, "\u{f729}", in: c)
        c.filters.select(2); settle(c)
        XCTAssertNil(c.results.selectedItem, "Reapplying filters must not default to a partial match")
        type("*.app", in: c); XCTAssertEqual(c.results.selectedItem?.name, "Firefox.app")
        type("Firefox.app", in: c); XCTAssertEqual(c.results.selectedItem?.name, "Firefox.app")
    }

    func testPassiveRefreshRetainsMultiselectionPrimaryAndRangeAnchor() throws {
        for grid in [false, true] {
            let c = try panel()
            let root = try disk(c, ["B.txt", "C.txt", "D.txt", "E.txt", "F.txt"])
            c.setGridMode(grid); c.filters.options.sort = .name; c.filters.options.ascending = true
            type(".txt", in: c)
            let results = c.results, store = try XCTUnwrap(results.result?.store)
            let config = IndexConfig(rootPath: root.path)
            let updater = IndexUpdater(config: config)
            func refresh(_ file: URL) {
                _ = updater.apply([FSChange(path: file.path)], to: store)
                c.startSearch(preserveSelection: true); settle(c)
            }
            results.select(4)
            results.extendSelection(by: -2, linear: true)
            let inserted = root.appendingPathComponent("A.txt")
            try Data().write(to: inserted); refresh(inserted)
            XCTAssertEqual(results.selectedItems.map(\.name), ["D.txt", "E.txt", "F.txt"])
            XCTAssertEqual(results.selectedItem?.name, "D.txt")
            results.extendSelection(by: -1, linear: true)
            XCTAssertEqual(results.selectedRows, IndexSet(integersIn: 2...5))
            let removed = root.appendingPathComponent("C.txt")
            try FileManager.default.removeItem(at: removed); refresh(removed)
            XCTAssertEqual(results.selectedItems.map(\.name), ["D.txt", "E.txt", "F.txt"])
            XCTAssertTrue(results.selectedRows.contains(results.selectedRow))

            results.select(rows: IndexSet([0, 2, 4]), primary: 2)
            let rebuilt = IndexStore(scan: try XCTUnwrap(Scanner(config: config, threads: 1).run()), config: config)
            rebuilt.write { rebuilt.buildHash() }
            c.additionalSources = { [.init(id: "startup", displayName: "", isOnline: true, store: rebuilt)] }
            c.filters.options.ascending = false
            c.startSearch(preserveSelection: true); settle(c)
            XCTAssertEqual(results.selectedItems.map(\.name), ["F.txt", "D.txt", "A.txt"])
            XCTAssertEqual(results.selectedItem?.name, "D.txt")
            if grid {
                XCTAssertEqual(results.grid.collection.selectionIndexPaths, Set([0, 2, 4].map { IndexPath(item: $0, section: 0) }))
            }
        }
    }

    func testPassiveRefreshNeverSubstitutesTheNextFileForARemovedTarget() throws {
        for grid in [false, true] {
            let c = try panel()
            let root = try disk(c, ["A.txt", "B.txt", "C.txt"])
            c.setGridMode(grid); c.filters.options.sort = .name; c.filters.options.ascending = true
            type(".txt", in: c); c.results.select(1)
            let selected = try XCTUnwrap(c.results.selectedItem)
            XCTAssertEqual(selected.name, "B.txt")
            let updater = IndexUpdater(config: IndexConfig(rootPath: root.path))
            func refresh(_ names: [String]) {
                _ = updater.apply(names.map { FSChange(path: root.appendingPathComponent($0).path) }, to: selected.source.store)
                c.startSearch(preserveSelection: true); settle(c)
                XCTAssertNil(c.results.selectedItem)
            }
            try FileManager.default.removeItem(atPath: selected.path); refresh(["B.txt"])
            XCTAssertEqual(c.results.result?.count, 2)
            try key(36, "\r", in: c)
            for name in ["A.txt", "C.txt"] { try FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
            refresh(["A.txt", "C.txt"]); XCTAssertEqual(c.results.result?.count, 0)
            try Data().write(to: root.appendingPathComponent("D.txt")); refresh(["D.txt"])
            try key(125, "\u{f701}", in: c); XCTAssertEqual(c.results.selectedItem?.name, "D.txt")
        }
    }

    func testNewQuerySupersedesPendingBackNavigation() throws {
        let c = try panel()
        _ = try disk(c, ["B-folder/a.txt", "C-folder/b.txt", "new-a.txt", "new-b.txt"])
        c.filters.options.sort = .name; c.filters.options.ascending = true
        type("folder", in: c); try enter("C-folder", in: c)
        c.navigateBack(); type("new-", in: c)
        XCTAssertEqual(c.results.selectedItem?.name, "new-a.txt")
    }

    func testSavedFolderDepthRoundTripsWithoutExpandingTheScope() throws {
        let c = try panel()
        let root = try disk(c, ["work/report.txt", "work/old/report-copy.txt", "other/report3.txt"])
        c.enterFolder(root.appendingPathComponent("work").path); type("report", in: c)
        XCTAssertEqual(c.results.result?.count, 1)
        try key(2, "d", [.command, .shift], in: c)
        c.contextBar.depth.performClick(nil); settle(c)
        XCTAssertEqual(c.results.result?.count, 2)
        try key(2, "d", [.command, .shift], in: c)
        for (label, count) in [("workspace.direct", 1), ("workspace.recursive", 2)] {
            c.makeScopeMenu().performActionForItem(at: 0); settle(c)
            XCTAssertEqual(c.results.result?.count, 3)
            let menu = c.makeSearchLibraryMenu()
            let row = try XCTUnwrap(menu.items.firstIndex { item in
                (item.representedObject as? SavedSearch)?.query == "report" && item.title.contains(L10n.text(label))
            })
            menu.performActionForItem(at: row); settle(c)
            XCTAssertEqual(c.results.result?.count, count)
            XCTAssertFalse(c.contextBar.depth.isHidden)
            XCTAssertEqual(c.contextBar.depth.title, L10n.text(label))
        }
    }

    func testLocationMenuChecksTheParsedFolderAndAllowsClearingIt() throws {
        let c = try panel()
        type("下载文件夹里最近7天修改的PDF", in: c)
        let path = try XCTUnwrap(c.toolsBar.contextFolder)
        let menu = c.makeScopeMenu()
        XCTAssertEqual(menu.items.filter { $0.state == .on }.compactMap { $0.representedObject as? String }, [path])
        XCTAssertEqual(menu.items.first?.state, .off)
        menu.performActionForItem(at: 0); settle(c)
        XCTAssertEqual(c.makeScopeMenu().items.first?.state, .on)
        XCTAssertNil(c.toolsBar.folder); XCTAssertNil(c.toolsBar.contextFolder)
        XCTAssertTrue(c.searchField.text.contains("ext:pdf"))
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

    func testGridReflowKeepsVisibleSelectionButDoesNotUndoManualScrolling() throws {
        let c = try panel()
        _ = try disk(c, (0..<80).map { "Example\($0).txt" })
        let wide = NSSize(width: 960, height: 650), narrow = NSSize(width: 680, height: 540)
        c.view.setFrameSize(wide); c.setGridMode(true); type("Example", in: c)
        try key(119, "\u{f72b}", in: c)
        let grid = c.results.grid, last = IndexPath(item: 79, section: 0)
        XCTAssertEqual(grid.columns, 4); XCTAssertTrue(grid.collection.indexPathsForVisibleItems().contains(last))
        c.panelWillHide(); c.view.setFrameSize(narrow); settle(c); c.panelWillShow(); settle(c)
        XCTAssertEqual(grid.columns, 3); XCTAssertEqual(c.results.selectedRow, 79)
        XCTAssertTrue(grid.collection.indexPathsForVisibleItems().contains(last))
        grid.resetScroll(); settle(c)
        c.view.setFrameSize(wide); settle(c)
        XCTAssertTrue(grid.collection.indexPathsForVisibleItems().contains(IndexPath(item: 0, section: 0)))
        XCTAssertEqual(c.results.selectedRow, 79)
    }

    func testSwitchToGridBeforeFirstLayoutRevealsTheRequestedBundle() throws {
        _ = NSApplication.shared
        let suite = "PinfindFirstLayout-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let panel = SearchPanel(snapshot: true, preferences: defaults)
        defer { panel.close(); defaults.removePersistentDomain(forName: suite) }
        let c = panel.searchController
        let apps = (0..<80).map { LauncherApplication(path: "/Applications/Example\($0).app", name: "Example\($0)", bundleID: "test.\($0)") }
        try c.prepareSnapshot(state: "results", query: "Example", options: .init(kind: 2), store: ApplicationIndex(apps).store, selection: 79)
        c.setGridMode(true)
        c.view.frame = NSRect(origin: .zero, size: Theme.panelSize); settle(c)
        XCTAssertEqual(c.results.selectedRow, 79)
        XCTAssertTrue(c.results.grid.collection.indexPathsForVisibleItems().contains(IndexPath(item: 79, section: 0)))
    }
}
