import AppKit
import XCTest
import PinfindCore
@testable import PinfindApp

final class UXUpgradeTests: XCTestCase {
    private func makeStore(count: Int = 8) throws -> (URL, IndexStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PinfindUX-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for index in 0..<count {
            let name = String(format: "report-%02d.txt", index)
            try Data("sample \(index)".utf8).write(to: root.appendingPathComponent(name))
        }
        let config = IndexConfig(rootPath: root.path)
        let store = IndexStore(scan: try XCTUnwrap(Scanner(config: config, threads: 1).run()), config: config)
        return (root, store)
    }

    private func makeKeyEvent(_ keyCode: UInt16, characters: String = "", modifiers: NSEvent.ModifierFlags = [], window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                         timestamp: 0, windowNumber: window.windowNumber, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters,
                         isARepeat: false, keyCode: keyCode)!
    }

    // MARK: - 1. Window Drag Magnetic Snap, Recenter, and Pin Mode

    func testDoubleClickOnlyRecentersOnNoninteractiveChrome() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let panel = SearchPanel(snapshot: true, preferences: try XCTUnwrap(UserDefaults(suiteName: "PinfindDrag-\(UUID())")))
        defer { panel.close() }
        let c = panel.searchController
        c.searchField.text = "sample query"
        c.view.layoutSubtreeIfNeeded()
        panel.recordCustomPosition(NSPoint(x: screen.frame.midX, y: screen.frame.midY), on: screen)
        func doubleClick(_ point: NSPoint) throws {
            func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 2, pressure: 1))
            }
            let up = try mouse(.leftMouseUp)
            NSApp.postEvent(up, atStart: true)
            panel.sendEvent(try mouse(.leftMouseDown))
            if NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: false) === up {
                _ = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true)
            }
        }
        let field = c.searchField.input
        try doubleClick(field.convert(NSPoint(x: 24, y: field.bounds.midY), to: nil))
        XCTAssertFalse(panel.isCentered)
        try doubleClick(c.footer.convert(NSPoint(x: 320, y: c.footer.bounds.midY), to: nil))
        XCTAssertTrue(panel.isCentered)
    }

    func testPinnedShortcutsAndAppLaunchStayVisibleUntilExplicitDismissal() throws {
        _ = NSApplication.shared
        let suite = "PinfindPinned-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let panel = SearchPanel(snapshot: true, preferences: defaults)
        defer { panel.close() }
        let c = panel.searchController
        let url = URL(fileURLWithPath: "/synthetic/sample.txt")
        var hides = 0, opens = 0, revealed = [String]()
        c.hidePanel = { hides += 1 }
        c.revealFiles = { revealed += $0.map(\.path) }
        c.openResource = { XCTAssertEqual($0, url); opens += 1; return true }
        c.launchApplication = { _, done in opens += 1; done(true) }
        panel.setPinned(true)
        let enter = makeKeyEvent(36, characters: "\r", window: panel)
        let reveal = makeKeyEvent(36, characters: "\r", modifiers: .command, window: panel)
        c.quickResults.show([.shortcut(.init(name: "Report", destination: url.path), url)], selection: 0)
        XCTAssertTrue(c.handleKey(reveal))
        XCTAssertTrue(c.handleKey(enter))
        c.quickResults.show([.application(.init(path: "/synthetic/Demo.app", name: "Demo", bundleID: "demo.app"))], selection: 0)
        XCTAssertTrue(c.handleKey(reveal))
        XCTAssertEqual(revealed, [url.path, "/synthetic/Demo.app"])
        XCTAssertTrue(c.handleKey(enter))
        XCTAssertEqual(opens, 2)
        XCTAssertEqual(hides, 0)
        XCTAssertTrue(c.handleKey(makeKeyEvent(13, characters: "w", modifiers: .command, window: panel)))
        XCTAssertEqual(hides, 1)
        panel.setPinned(false)
        XCTAssertTrue(c.handleKey(enter))
        XCTAssertEqual(hides, 2)
    }

    func testSnappedOriginMagnetsToCenterAndClampsToVisibleFrame() {
        let screen = NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let visible = NSRect(x: 0, y: 40, width: 1920, height: 1015)
        let size = Theme.panelSize // 960 x 650 -> center origin (480, 215)

        // Within 12 pt on both axes snaps to exact center
        let nearCenter = SearchPanel.snappedOrigin(NSPoint(x: 488, y: 206), size: size, in: screen, visibleFrame: visible)
        XCTAssertEqual(nearCenter.origin, NSPoint(x: 480, y: 215))
        XCTAssertTrue(nearCenter.snappedX)
        XCTAssertTrue(nearCenter.snappedY)

        // Outside 12 pt on X, inside on Y: snaps Y only
        let partial = SearchPanel.snappedOrigin(NSPoint(x: 520, y: 224), size: size, in: screen, visibleFrame: visible)
        XCTAssertEqual(partial.origin, NSPoint(x: 520, y: 215))
        XCTAssertFalse(partial.snappedX)
        XCTAssertTrue(partial.snappedY)

        // Off-screen coordinates clamp inside visibleFrame with 12 pt margin
        let clamped = SearchPanel.snappedOrigin(NSPoint(x: -400, y: 2000), size: size, in: screen, visibleFrame: visible)
        XCTAssertEqual(clamped.origin.x, visible.minX + 12)
        XCTAssertEqual(clamped.origin.y, visible.maxY - size.height - 12)
        XCTAssertFalse(clamped.snappedX)
        XCTAssertFalse(clamped.snappedY)
    }

    func testPanelPinModeAndRecenterShortcuts() throws {
        _ = NSApplication.shared
        let suite = "PinfindUXPanel-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let panel = SearchPanel(snapshot: true, preferences: defaults)
        defer { panel.close() }
        let controller = panel.searchController
        var hiddenCalls = 0
        controller.hidePanel = { hiddenCalls += 1 }

        XCTAssertFalse(panel.pinned)
        XCTAssertFalse(controller.searchField.pinned)
        XCTAssertTrue(panel.isCentered)

        // Toggle pin via Cmd+Shift+P
        XCTAssertTrue(controller.handleKey(makeKeyEvent(35, characters: "p", modifiers: [.command, .shift], window: panel)))
        XCTAssertTrue(panel.pinned)
        XCTAssertTrue(controller.searchField.pinned)

        // Resigning key while pinned must NOT hide panel
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(hiddenCalls, 0)

        // Clicking Pin button unpins; resigning key now hides
        controller.searchField.pin.performClick(nil)
        XCTAssertFalse(panel.pinned)
        XCTAssertFalse(controller.searchField.pinned)
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(hiddenCalls, 1)

        // Record custom dragged offset, then recenter with Cmd+0
        if let screen = NSScreen.main {
            let shifted = NSPoint(x: screen.frame.midX - panel.frame.width / 2 + 120,
                                  y: screen.frame.midY - panel.frame.height / 2 + 40)
            panel.setFrameOrigin(shifted)
            panel.recordCustomPosition(shifted, on: screen)
            XCTAssertFalse(panel.isCentered)

            let menuBefore = controller.makeMoreMenu()
            XCTAssertTrue(menuBefore.items.contains { $0.title == L10n.local("居中显示窗口", "Center Window") && $0.isEnabled })

            XCTAssertTrue(controller.handleKey(makeKeyEvent(29, characters: "0", modifiers: .command, window: panel)))
            XCTAssertTrue(panel.isCentered)

            let menuAfter = controller.makeMoreMenu()
            XCTAssertTrue(menuAfter.items.contains { $0.title == L10n.local("居中显示窗口", "Center Window") && !$0.isEnabled })
        }
    }

    // MARK: - 2. Multi-Selection & Batch Actions (List + Grid)

    func testCollectionFeedbackCountsOnlyNewPaths() throws {
        _ = NSApplication.shared
        let (root, store) = try makeStore(count: 4)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "PinfindCollection-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let c = SearchViewController(snapshot: true, preferences: defaults)
        try c.prepareSnapshot(state: "results", query: "report", options: .init(), store: store, selection: 0)
        func collect(_ rows: IndexSet) throws {
            c.results.select(rows: rows)
            try XCTUnwrap(c.makeFileActions().first { $0.id == "collectFile" }).run()
        }
        try collect(IndexSet([0, 1, 2]))
        XCTAssertEqual(c.workCollection.value.count, 3)
        try collect(IndexSet([0, 1, 2]))
        XCTAssertEqual(c.workCollection.value.count, 3)
        XCTAssertEqual(c.footer.text, L10n.local("所选文件已在收集篮中。", "Already in collection."))
        XCTAssertFalse(c.footer.warning)
        try collect(IndexSet([1, 2, 3]))
        XCTAssertEqual(c.workCollection.value.count, 4)
        XCTAssertTrue(c.footer.text.contains("1"))
        try collect(IndexSet(integer: 3))
        XCTAssertEqual(c.footer.text, L10n.local("所选文件已在收集篮中。", "Already in collection."))
    }

    func testBatchActionsRejectStaleTargetsAndUseOnlyVerifiedFiles() throws {
        _ = NSApplication.shared
        let (root, store) = try makeStore(count: 6)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "PinfindBatch-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let panel = SearchPanel(snapshot: true, preferences: defaults), c = panel.searchController
        let board = NSPasteboard.withUniqueName()
        defer { panel.close(); board.releaseGlobally() }
        c.resultPasteboard = board
        var opened = [URL](), revealed = [URL](), shared = [URL](), recycled = [URL]()
        c.openResource = { opened.append($0); return true }
        c.revealFiles = { revealed += $0 }
        c.shareFiles = { urls, _ in shared += urls }
        c.recycleFiles = { urls, complete in recycled += urls; complete(nil) }
        c.hidePanel = {}
        try c.prepareSnapshot(state: "results", query: "report", options: .init(sort: .name, ascending: true), store: store, selection: 0)
        let original = IndexSet([0, 2, 4])
        c.results.select(rows: original, primary: 2)
        let actions = c.makeFileActions()
        XCTAssertEqual(actions.filter(\.enabled).count, 8)
        let urls = c.results.selectedItems.map { URL(fileURLWithPath: $0.path) }
        XCTAssertEqual(urls.count, 3)
        board.clearContents(); board.setString("untouched", forType: .string)
        let initialChanges = board.changeCount
        func assertNoAction(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(board.changeCount, initialChanges, file: file, line: line)
            XCTAssertTrue(opened.isEmpty && revealed.isEmpty && shared.isEmpty && recycled.isEmpty, file: file, line: line)
            XCTAssertEqual(c.workCollection.value.count, 0, file: file, line: line)
        }

        c.showActions()
        let copy = try XCTUnwrap(c.actionPalette.actions.firstIndex { $0.id == "copyFile" })
        c.results.currentSource = { .init(id: $0, displayName: "Disk", isOnline: false, store: store) }
        c.actionPalette.activate(row: copy)
        assertNoAction()
        actions.forEach { $0.run() }
        assertNoAction()

        let config = IndexConfig(rootPath: root.path)
        let rebuilt = IndexStore(scan: try XCTUnwrap(Scanner(config: config, threads: 1).run()), config: config)
        c.results.currentSource = { .init(id: $0, displayName: "Disk", isOnline: true, store: rebuilt) }
        actions.forEach { $0.run() }
        assertNoAction()
        c.results.currentSource = nil
        c.results.select(rows: IndexSet([1, 2, 5]), primary: 2)
        actions.forEach { $0.run() }
        assertNoAction()
        XCTAssertEqual(c.results.selectedRows, IndexSet([1, 2, 5]))
        c.results.select(rows: original, primary: 2)
        let moved = root.appendingPathComponent("moved.txt")
        try FileManager.default.moveItem(at: urls[0], to: moved)
        for action in actions where ["open", "reveal", "copyFile", "share", "trash"].contains(action.id) { action.run() }
        assertNoAction()
        try FileManager.default.moveItem(at: moved, to: urls[0])
        c.results.suspendFileActions()
        actions.forEach { $0.run() }
        assertNoAction()

        try c.prepareSnapshot(state: "results", query: "report", options: .init(sort: .name, ascending: true), store: store, selection: 0)
        c.results.select(rows: original, primary: 2)
        let fresh = c.makeFileActions()
        for id in ["open", "reveal", "copyFile", "share", "trash"] {
            try XCTUnwrap(fresh.first { $0.id == id }).run()
        }
        XCTAssertEqual(opened, urls); XCTAssertEqual(revealed, urls)
        XCTAssertEqual(shared, urls); XCTAssertEqual(recycled, urls)
        XCTAssertEqual(board.pasteboardItems?.count, urls.count)
        XCTAssertTrue(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    func testMultiSelectionShiftRangeSelectAllAndBatchActions() throws {
        _ = NSApplication.shared
        let (root, store) = try makeStore(count: 15)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "PinfindUXMulti-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let controller = SearchViewController(snapshot: true, preferences: defaults)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        controller.resultPasteboard = pasteboard

        let panel = SearchPanel(snapshot: true, preferences: defaults)
        defer { panel.close() }
        panel.contentViewController = controller

        try controller.prepareSnapshot(state: "results", query: "report", options: .init(sort: .name, ascending: true), store: store, selection: 1)
        controller.view.layoutSubtreeIfNeeded()

        // While NOT browsing results (typing in search field), Cmd+A must NOT multi-select results
        XCTAssertFalse(controller.browsingResults)
        XCTAssertEqual(controller.results.selectedRows, IndexSet(integer: 1))

        // Shift+Down enters browsing mode and extends selection 1...3
        XCTAssertTrue(controller.handleKey(makeKeyEvent(125, modifiers: .shift, window: panel)))
        XCTAssertTrue(controller.handleKey(makeKeyEvent(125, modifiers: .shift, window: panel)))
        XCTAssertTrue(controller.browsingResults)
        XCTAssertEqual(controller.results.selectedRows, IndexSet(integersIn: 1...3))
        XCTAssertEqual(controller.results.selectedItems.count, 3)
        XCTAssertTrue(controller.footer.text.contains("3"))

        // Batch copy paths (Cmd+C)
        XCTAssertTrue(controller.handleKey(makeKeyEvent(8, characters: "c", modifiers: .command, window: panel)))
        let copiedPaths = try XCTUnwrap(pasteboard.string(forType: .string)).split(separator: "\n").map(String.init)
        XCTAssertEqual(copiedPaths.count, 3)
        XCTAssertEqual(copiedPaths[0], root.appendingPathComponent("report-01.txt").path)
        XCTAssertEqual(copiedPaths[2], root.appendingPathComponent("report-03.txt").path)

        // Batch copy names (Opt+Cmd+C)
        XCTAssertTrue(controller.handleKey(makeKeyEvent(8, characters: "c", modifiers: [.command, .option], window: panel)))
        let copiedNames = try XCTUnwrap(pasteboard.string(forType: .string)).split(separator: "\n").map(String.init)
        XCTAssertEqual(copiedNames, ["report-01.txt", "report-02.txt", "report-03.txt"])

        // Batch add to workCollection (Cmd+Shift+C)
        XCTAssertTrue(controller.handleKey(makeKeyEvent(8, characters: "c", modifiers: [.command, .shift], window: panel)))
        XCTAssertEqual(controller.workCollection.value.files.count, 3)

        // Batch Action Palette contains batch actions
        let batchActions = controller.makeFileActions()
        XCTAssertTrue(batchActions.contains { $0.id == "open" && $0.enabled })
        XCTAssertTrue(batchActions.contains { $0.id == "reveal" && $0.enabled })
        XCTAssertTrue(batchActions.contains { $0.id == "collectFile" && $0.enabled })
        XCTAssertTrue(batchActions.contains { $0.id == "trash" && $0.enabled })

        // Batch open safety cap (>10 items refused without launching)
        var openedURLs = [URL]()
        controller.openResource = { url in openedURLs.append(url); return true }
        XCTAssertTrue(controller.handleKey(makeKeyEvent(0, characters: "a", modifiers: .command, window: panel)))
        XCTAssertEqual(controller.results.selectedRows.count, 15)
        XCTAssertTrue(controller.handleKey(makeKeyEvent(36, characters: "\r", window: panel)))
        XCTAssertTrue(openedURLs.isEmpty, "Opening more than 10 selected files at once must be blocked")
        XCTAssertTrue(controller.footer.warning)

        // Select 3 items and open -> opens all 3 and records them in library.recentFiles
        controller.results.select(rows: IndexSet(integersIn: 0...2), primary: 0)
        XCTAssertTrue(controller.handleKey(makeKeyEvent(36, characters: "\r", window: panel)))
        XCTAssertEqual(openedURLs.count, 3)
        XCTAssertEqual(controller.library.recentFiles.count, 3)

        // Sync multi-selection into grid mode and back
        controller.results.select(rows: IndexSet([0, 2, 4]), primary: 4)
        controller.setGridMode(true)
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.results.grid.collection.selectionIndexPaths,
                       Set([0, 2, 4].map { IndexPath(item: $0, section: 0) }))
        controller.setGridMode(false)
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.results.selectedRows, IndexSet([0, 2, 4]))
    }

    // MARK: - 3. Idle Home Screen & Settings Toggle

    func testHomeFavoriteRequiresTheDisplayedFileIdentity() throws {
        _ = NSApplication.shared
        let (root, _) = try makeStore(count: 2)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "PinfindHomeIdentity-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let c = SearchViewController(snapshot: true, preferences: defaults)
        _ = c.view
        var opened = [String]()
        c.openResource = { opened.append($0.path); return true }
        c.revealFiles = { _ in XCTFail("Must not reveal an unverified favorite") }
        let file = root.appendingPathComponent("report-00.txt")
        let untracked = FileFavorite(sourceID: "startup", path: file.path)
        c.fileFavorites.toggle(untracked)
        c.refreshIdleHome()
        let pending = try XCTUnwrap(c.idle.idleData?.files.first)
        XCTAssertFalse(pending.isOnline)
        c.idle.onOpenFile?(pending, false)
        c.idle.onOpenFile?(pending, true)
        XCTAssertTrue(opened.isEmpty)
        XCTAssertEqual(c.footer.text, L10n.text("file.unavailable"))

        c.fileFavorites.remove(untracked)
        let tracked = FileFavorites.tracked(untracked)
        XCTAssertNotNil(tracked.identity)
        c.fileFavorites.toggle(tracked)
        c.refreshIdleHome()
        let displayed = try XCTUnwrap(c.idle.idleData?.files.first)
        XCTAssertTrue(displayed.isOnline)
        c.idle.onOpenFile?(displayed, false)
        XCTAssertEqual(opened, [file.path])
        c.fileFavorites.remove(tracked)
        c.idle.onOpenFile?(displayed, false)
        try FileManager.default.moveItem(at: file, to: root.appendingPathComponent("moved.txt"))
        try Data().write(to: file)
        c.fileFavorites.toggle(FileFavorites.tracked(untracked))
        c.idle.onOpenFile?(displayed, false)
        XCTAssertEqual(opened, [file.path])

        let recent = root.appendingPathComponent("report-01.txt")
        c.library.recordOpened(sourceID: "startup", path: recent.path)
        c.refreshIdleHome()
        let row = try XCTUnwrap(c.idle.idleData?.files.first { !$0.isFavorite })
        c.idle.onOpenFile?(row, false)
        XCTAssertEqual(opened, [file.path, recent.path])
    }

    func testIdleHomeActivityAndSettingsToggle() throws {
        _ = NSApplication.shared
        let (root, store) = try makeStore(count: 4)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "PinfindUXHome-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        SettingsPreferences.register(in: defaults)

        let controller = SearchViewController(snapshot: true, preferences: defaults)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Theme.panelSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        defer { window.close() }
        _ = controller.view

        // Empty history & files -> idle stays minimal (no activity columns)
        XCTAssertFalse(controller.idle.hasIdleActivityVisible)

        // Populate recent searches, favorites, and recent files
        controller.library.record(SavedSearch(query: "quarterly report"))
        controller.library.record(SavedSearch(query: "ext:pdf invoice"))
        let favPath = root.appendingPathComponent("report-00.txt").path
        let recentPath = root.appendingPathComponent("report-01.txt").path
        controller.fileFavorites.toggle(FileFavorites.tracked(FileFavorite(sourceID: "startup", path: favPath)))
        controller.library.recordOpened(sourceID: "startup", path: favPath)
        controller.library.recordOpened(sourceID: "startup", path: recentPath)
        controller.refreshIdleHome()
        controller.view.layoutSubtreeIfNeeded()

        XCTAssertTrue(controller.idle.hasIdleActivityVisible)
        let data = try XCTUnwrap(controller.idle.idleData)
        XCTAssertEqual(data.recentSearches.map(\.query), ["ext:pdf invoice", "quarterly report"])
        // Favorite deduplicates with recent file and appears first with isFavorite == true
        XCTAssertEqual(data.files.map(\.path), [favPath, recentPath])
        XCTAssertEqual(data.files.map(\.isFavorite), [true, false])

        // Toggling showHomeActivity off via SettingsModel immediately hides idle sections
        let settingsModel = SettingsModel(snapshot: false, languageDefaults: defaults, preferences: defaults)
        XCTAssertTrue(settingsModel.showHomeActivity)
        settingsModel.setShowHomeActivity(false)
        XCTAssertFalse(controller.showHomeActivity)
        XCTAssertFalse(controller.idle.hasIdleActivityVisible)

        // Toggling back on restores idle sections immediately
        settingsModel.setShowHomeActivity(true)
        XCTAssertTrue(controller.idle.hasIdleActivityVisible)

        // Clicking Clear History clears recent searches while keeping favorites/recent files
        controller.idle.onClearHistory?()
        XCTAssertTrue(controller.library.history.isEmpty)
        XCTAssertEqual(controller.idle.idleData?.recentSearches.count, 0)
        XCTAssertEqual(controller.idle.idleData?.files.count, 2)

        // Optional visual screenshot export for bilingual light/dark verification
        if let folder = ProcessInfo.processInfo.environment["PINFIND_UX_SNAPSHOTS"] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let prevLang = L10n.snapshotChinese, prevAppearance = NSApp.appearance
            defer { L10n.snapshotChinese = prevLang; NSApp.appearance = prevAppearance }

            controller.library.record(SavedSearch(query: "设计规范.md"))
            controller.library.record(SavedSearch(query: "kind:image dm:7d"))
            controller.library.record(SavedSearch(query: "ext:pdf"))

            func capture(_ view: NSView, appearance: NSAppearance?, name: String) throws {
                NSApp.appearance = appearance
                view.window?.appearance = appearance
                view.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                (appearance ?? view.effectiveAppearance).performAsCurrentDrawingAppearance {
                    view.cacheDisplay(in: view.bounds, to: rep)
                }
                let url = URL(fileURLWithPath: folder).appendingPathComponent(name)
                try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
            }

            for (langTag, chinese) in [("zh", true), ("en", false)] {
                L10n.snapshotChinese = chinese
                NotificationCenter.default.post(name: L10n.changed, object: nil)
                for (themeTag, mode) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
                    let appearance = NSAppearance(named: mode)
                    // 1. Idle Home Screen (pinned in dark to showcase active pin button)
                    try controller.prepareSnapshot(state: "idle", query: "", options: .init(), store: store, selection: 0)
                    controller.searchField.pinned = (themeTag == "dark")
                    controller.refreshIdleHome()
                    try capture(controller.view, appearance: appearance, name: "idle-\(langTag)-\(themeTag).png")

                    // 2. Multi-selection list view + batch Action Palette
                    try controller.prepareSnapshot(state: "results", query: "report", options: .init(sort: .name, ascending: true), store: store, selection: 0)
                    controller.searchField.pinned = (themeTag == "light")
                    controller.results.select(rows: IndexSet([0, 1, 2]), primary: 2)
                    controller.showActions()
                    try capture(controller.view, appearance: appearance, name: "multiselect-\(langTag)-\(themeTag).png")
                    controller.closeActions(refresh: false)
                }
            }
        }
    }
}
