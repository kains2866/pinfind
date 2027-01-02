import AppKit
import QuartzCore
import XCTest
import PinfindCore
@testable import PinfindApp

final class SearchRobustnessTests: XCTestCase {
    private func makeStore(names: [String]) -> IndexStore {
        var buffer = ScanBuffer()
        let count = names.count + 1
        buffer.ids = (0..<count).map(UInt32.init)
        buffer.parents = Array(repeating: 0, count: count)
        buffer.sizes = Array(repeating: 2048, count: count)
        buffer.mtimes = Array(repeating: 1_700_000_000, count: count)
        buffer.flags = Array(repeating: 0, count: count)
        buffer.depths = Array(repeating: 1, count: count)
        buffer.kinds = Array(repeating: 3, count: count)
        buffer.flags[0] = 1; buffer.kinds[0] = 1
        for i in 0..<count {
            let name = i == 0 ? "" : names[i - 1]
            buffer.nameLens.append(UInt32(name.utf8.count))
            buffer.nameBytes.append(contentsOf: name.utf8)
        }
        return IndexStore(
            scan: ScanOutput(buffers: [buffer], count: count, homeIndex: .max, elapsed: 0, finishedAt: 0),
            config: IndexConfig(rootPath: "/PinfindRobustnessFixture")
        )
    }

    private func waitUntil(_ timeout: TimeInterval = 2, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func makePanel(_ run: (SearchPanel, UserDefaults) throws -> Void) rethrows {
        _ = NSApplication.shared
        let suite = "PinfindRobustness-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let panel = SearchPanel(snapshot: true, preferences: defaults, activating: true)
        defer {
            panel.searchController.auxiliaryWindows.suspend()
            panel.close()
            defaults.removePersistentDomain(forName: suite)
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        try run(panel, defaults)
    }

    private func scrollWheelEvent(momentumPhase: Int64) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 0, wheel2: 0, wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentumPhase)
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    func testMomentumScrollingClearsAfterQuietPeriodAndOnPanelHide() throws {
        try makePanel { panel, _ in
            let store = makeStore(names: (0..<40).map { "report-\($0).txt" })
            let c = panel.searchController
            let initial = SearchPresentation(try XCTUnwrap(Searcher.search(.parse("report"), in: store)))
            let updated = SearchPresentation(try XCTUnwrap(Searcher.search(.parse("report-1"), in: store)))
            c.results.show(initial)
            panel.contentView?.layoutSubtreeIfNeeded()

            let scroll = try XCTUnwrap(c.results.subviews.compactMap { $0 as? ResultScrollView }.first)
            // Send momentum .changed without any .ended/.cancelled (cursor left view or window hid).
            scroll.scrollWheel(with: try scrollWheelEvent(momentumPhase: 2))
            XCTAssertTrue(c.results.isScrolling)
            XCTAssertTrue(c.results.icons.paused)
            c.results.refresh(updated)
            XCTAssertEqual(c.results.result?.count, initial.count)

            waitUntil(1.0) { !c.results.isScrolling }
            XCTAssertFalse(c.results.isScrolling)
            XCTAssertFalse(c.results.icons.paused)
            XCTAssertEqual(c.results.result?.count, updated.count)

            // Hiding the panel must immediately clear active scroll state without waiting for the quiet timer.
            scroll.scrollWheel(with: try scrollWheelEvent(momentumPhase: 2))
            XCTAssertTrue(c.results.isScrolling)
            c.panelWillHide()
            XCTAssertFalse(c.results.isScrolling)
            XCTAssertFalse(c.results.icons.paused)
        }
    }

    func testPressOpenPreservesSelectionPlateAnchorAndPosition() throws {
        guard !Theme.Motion.reduced else { throw XCTSkip("Reduce Motion disables press animation") }
        try makePanel { panel, _ in
            let store = makeStore(names: ["alpha.txt", "beta.txt", "gamma.txt"])
            let c = panel.searchController
            panel.makeKeyAndOrderFront(nil)
            let result = SearchPresentation(try XCTUnwrap(Searcher.search(.parse("txt"), in: store)))
            c.results.show(result, selection: 0)
            panel.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))

            let plate = try XCTUnwrap(c.results.subviews.compactMap { $0 as? ResultScrollView }.first?
                .documentView?.subviews.first { $0 is TintPlate && !$0.isHidden })
            let layer = try XCTUnwrap(plate.layer)
            let originalAnchor = layer.anchorPoint
            let originalMinX = plate.frame.minX

            let opened = expectation(description: "pressOpen completes")
            c.results.pressOpen { opened.fulfill() }
            XCTAssertEqual(layer.anchorPoint, originalAnchor)
            wait(for: [opened], timeout: 1.0)

            // Next animated selection move must start from originalMinX, never teleporting to midX (~480).
            c.results.move(1)
            if let posAnim = layer.animation(forKey: "position") as? CABasicAnimation,
               let fromPoint = (posAnim.fromValue as? NSValue)?.pointValue {
                XCTAssertEqual(fromPoint.x, originalMinX, accuracy: 1.0)
            }
            XCTAssertEqual(layer.anchorPoint, originalAnchor)
            XCTAssertEqual(plate.frame.minX, originalMinX, accuracy: 1.0)
        }
    }

    func testThemeMotionUsesModelValueWhenNoAnimationIsActive() throws {
        try makePanel { panel, _ in
            let probe = NSView(frame: NSRect(x: 10, y: 10, width: 100, height: 40))
            probe.wantsLayer = true
            panel.contentView?.addSubview(probe)
            panel.makeKeyAndOrderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))

            // Snap model alpha to 0 without animation, then immediately animate to 1 before CA commits.
            Theme.Motion.opacity(probe, to: 0, using: nil)
            Theme.Motion.opacity(probe, to: 1, using: Theme.Motion.basic(0.2))
            let opAnim = try XCTUnwrap(probe.layer?.animation(forKey: "opacity") as? CABasicAnimation)
            XCTAssertEqual((opAnim.fromValue as? NSNumber)?.floatValue ?? -1, 0, accuracy: 0.01)

            // Snap frame to y=100 without animation, then immediately animate to y=200 before CA commits.
            Theme.Motion.frame(probe, to: NSRect(x: 10, y: 100, width: 100, height: 40), using: nil)
            Theme.Motion.frame(probe, to: NSRect(x: 10, y: 200, width: 100, height: 40), using: Theme.Motion.basic(0.2))
            let posAnim = try XCTUnwrap(probe.layer?.animation(forKey: "position") as? CABasicAnimation)
            let fromPoint = try XCTUnwrap((posAnim.fromValue as? NSValue)?.pointValue)
            XCTAssertEqual(fromPoint.y, 100, accuracy: 0.5)
        }
    }

    private final class CountingProvider: SupplementarySearchProvider {
        var isEnabled = true
        var prepareCalls = 0
        func sourcesDidChange(_ sources: [SearchSource]) {}
        func userActivity(visible: Bool, typing: Bool) {}
        func prepareSearch(_ query: Query, options: SearchOptions, sources: [SearchSource], isCancelled: @escaping () -> Bool) -> () -> [SupplementaryHit] {
            prepareCalls += 1
            return { [] }
        }
    }

    func testSourcesChangedWhilePanelHiddenDefersSearchUntilReopen() {
        makePanel { panel, _ in
            let store = makeStore(names: ["invoice-1.pdf", "invoice-2.pdf"])
            let provider = CountingProvider()
            let c = panel.searchController
            c.additionalSources = { [SearchSource(id: "fixture", displayName: "", isOnline: true, store: store)] }
            c.supplementaryProvider = provider
            panel.makeKeyAndOrderFront(nil)
            c.searchField.text = "invoice"
            c.startSearch()
            waitUntil { !c.searchInFlight && c.results.result?.count == 2 }

            let callsBeforeHide = provider.prepareCalls
            panel.orderOut(nil)
            c.panelWillHide()

            c.sourcesChanged()
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            XCTAssertEqual(provider.prepareCalls, callsBeforeHide, "Hidden panel must not run background search on sourcesChanged")

            panel.makeKeyAndOrderFront(nil)
            c.panelWillShow()
            waitUntil { provider.prepareCalls > callsBeforeHide && !c.searchInFlight }
            XCTAssertGreaterThan(provider.prepareCalls, callsBeforeHide)
        }
    }

    func testPanelWillShowRecoversFromActionsSuspendedOnPausedRefinement() throws {
        try makePanel { panel, _ in
            let store = makeStore(names: ["photo-1.jpg", "photo-2.jpg"])
            let c = panel.searchController
            c.additionalSources = { [SearchSource(id: "startup", displayName: "", isOnline: true, store: store)] }
            panel.makeKeyAndOrderFront(nil)
            c.searchField.text = "photo"
            let paused = SearchPresentation(try XCTUnwrap(Searcher.search(.parse("photo"), in: store)))
            paused.refinementPaused = true
            c.present(paused)
            c.results.suspendFileActions()
            XCTAssertTrue(c.results.actionsSuspended)
            XCTAssertNil(c.results.selectedItem)

            c.panelWillHide()
            c.panelWillShow()
            waitUntil { !c.results.actionsSuspended && !c.searchInFlight }
            XCTAssertFalse(c.results.actionsSuspended)
            XCTAssertNotNil(c.results.selectedItem)
        }
    }

    func testDeliverRaceStillResetsScrollAndSelectionForNewSearch() {
        makePanel { panel, _ in
            let names = (0..<30).map { "alpha-\($0).txt" } + (0..<30).map { "beta-\($0).txt" }
            let store = makeStore(names: names)
            let provider = CountingProvider()
            let c = panel.searchController
            c.additionalSources = { [SearchSource(id: "fixture", displayName: "", isOnline: true, store: store)] }
            c.supplementaryProvider = provider
            panel.makeKeyAndOrderFront(nil)

            // Search Query A, scroll down, and select row 20.
            c.searchField.text = "alpha"
            c.startSearch()
            waitUntil { !c.searchInFlight && c.results.result?.count == 30 }
            c.results.select(20)
            c.usage.record(query: "beta", target: "/PinfindRobustnessFixture/beta-0.txt")

            // Now search brand-new Query B with usage scores active (forces async assetQueue path).
            c.searchField.text = "beta"
            c.startSearch()
            waitUntil { !c.searchInFlight && c.results.result?.query.raw == "beta" }
            XCTAssertEqual(c.results.selectedRow, 0)
            XCTAssertEqual(c.results.selectedItem?.name, "beta-0.txt")
        }
    }

    func testActionPalettePreservesFooterWhenIdleAndHandlesCmdDelete() throws {
        try makePanel { panel, _ in
            let store = makeStore(names: ["note.txt"])
            let c = panel.searchController
            c.additionalSources = { [SearchSource(id: "fixture", displayName: "", isOnline: true, store: store)] }
            panel.makeKeyAndOrderFront(nil)
            c.searchField.text = "note"
            c.startSearch()
            waitUntil { !c.searchInFlight && c.results.result?.count == 1 }

            c.showActions()
            let marker = "Added to collection"
            c.closeActions()
            // Real palette actions execute immediately after onClose?() (closeActions()).
            c.footer.text = marker
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            XCTAssertEqual(c.footer.text, marker)

            var trashed = false
            c.actionPalette.show([
                SearchAction(id: "trash", title: "Move to Trash", symbol: "trash", group: .destructive, shortcut: "⌘⌫", keyEquivalent: "\u{8}", run: { trashed = true })
            ], title: "note.txt")
            let deleteEvent = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "\u{7F}",
                charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51
            ))
            c.actionPalette.handleKey(deleteEvent)
            XCTAssertTrue(trashed)
        }
    }

    func testCmdDownFromQuickResultsJumpsToBottomAndProgressTimerFollowsVisibility() throws {
        try makePanel { panel, _ in
            let store = makeStore(names: ["doc-0.txt", "doc-1.txt", "doc-2.txt"])
            let c = panel.searchController
            c.additionalSources = { [SearchSource(id: "fixture", displayName: "", isOnline: true, store: store)] }
            panel.makeKeyAndOrderFront(nil)
            let result = SearchPresentation(try XCTUnwrap(Searcher.search(.parse("doc"), in: store)))
            c.present(result, selection: 0)
            c.quickResults.show([
                .shortcut(SearchShortcut(name: "One", destination: "/tmp/one"), URL(fileURLWithPath: "/tmp/one")),
                .shortcut(SearchShortcut(name: "Two", destination: "/tmp/two"), URL(fileURLWithPath: "/tmp/two"))
            ], selection: 0)

            let cmdDown = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "\u{F701}",
                charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125
            ))
            XCTAssertTrue(c.handleKey(cmdDown))
            XCTAssertNil(c.quickResults.selectedIndex)
            XCTAssertEqual(c.results.selectedRow, 2)
        }

        // Non-snapshot controller must not keep the 5 Hz progress timer running while hidden.
        let suite = "PinfindTimer-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let live = SearchViewController(snapshot: false, preferences: defaults)
        _ = live.view
        XCTAssertFalse(live.isProgressTimerActive)
        live.panelWillShow()
        XCTAssertTrue(live.isProgressTimerActive)
        live.panelWillHide()
        XCTAssertFalse(live.isProgressTimerActive)
    }

    func testRemovingOfflineDriveAllowsReconnectAndVetoedEjectRecovers() throws {
        let suite = "PinfindDriveAudit-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pinfind-drive-audit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        let drivePath = dir.appendingPathComponent("Backup").path
        try FileManager.default.createDirectory(atPath: drivePath, withIntermediateDirectories: true)
        let volume = ExternalVolume(uuid: "11111111-2222-3333-4444-555555555555", name: "Backup", path: drivePath, device: "disk9")
        var mounted: [ExternalVolume] = [volume]

        let catalog = ExternalDriveCatalog(
            directory: dir,
            defaults: defaults,
            discover: { mounted },
            makeIndex: { config, _, _ in FakeDriveIndex(config: config) }
        )
        catalog.approvalRecoveryDelay = 0.05
        catalog.start()
        defer { catalog.stop() }
        catalog.setEnabled(true)
        waitUntil { catalog.rows.count == 1 && catalog.rows[0].status == .connected }

        // Disconnect, remove while offline, then reconnect: must NOT stay suppressed.
        mounted = []
        catalog.updateMounted([])
        XCTAssertEqual(catalog.rows[0].status, .offline)
        catalog.remove(volume.uuid)
        XCTAssertTrue(catalog.rows.isEmpty)

        mounted = [volume]
        catalog.updateMounted([volume])
        XCTAssertEqual(catalog.rows.count, 1)
        XCTAssertEqual(catalog.rows[0].status, .connected)

        // Vetoed unmount: drive remains in `mounted`, so recovery timer must bring it back online.
        catalog.prepareToUnmount(uuid: volume.uuid)
        waitUntil(0.5) { catalog.rows.first?.status == .offline }
        waitUntil(1.0) { catalog.rows.first?.status == .connected }
        XCTAssertEqual(catalog.rows.first?.status, .connected)
    }

    private final class FakeDriveIndex: ExternalDriveIndex {
        var state: IndexManager.State = .ready
        var store: IndexStore?
        var scannedCount = 0
        var onStateChange: ((IndexManager.State) -> Void)?
        var onIndexChange: (() -> Void)?
        init(config: IndexConfig) {
            var buffer = ScanBuffer()
            buffer.ids = [0]; buffer.parents = [0]; buffer.sizes = [0]; buffer.mtimes = [0]
            buffer.flags = [1]; buffer.depths = [0]; buffer.kinds = [1]; buffer.nameLens = [0]
            store = IndexStore(scan: ScanOutput(buffers: [buffer], count: 1, homeIndex: .max, elapsed: 0, finishedAt: 0), config: config)
        }
        func start() { onStateChange?(.ready) }
        func stop() {}
        func updateConfig(_ config: IndexConfig) {}
    }

    func testWorkBuddyImporterPreservesContentTextAndSkipsUnchangedEmptyLog() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pinfind-wb-audit-\(UUID().uuidString)")
        let wbRoot = dir.appendingPathComponent(".workbuddy")
        let accountURL = wbRoot.appendingPathComponent("storage/skeleton/account-snapshot.json")
        let projectDir = wbRoot.appendingPathComponent("projects/demo")
        try FileManager.default.createDirectory(at: accountURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try JSONSerialization.data(withJSONObject: [
            "primary": ["version": 1, "uid": "owner", "nickname": "Test", "type": "private", "savedAt": Date().timeIntervalSince1970 * 1000]
        ]).write(to: accountURL, options: .atomic)

        let sourceDB = try AITopicSQL(wbRoot.appendingPathComponent("workbuddy.db"))
        try sourceDB.run("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE sessions(id TEXT PRIMARY KEY,cwd TEXT,user_id TEXT,title TEXT,custom_title TEXT,status TEXT,
                created_at INTEGER,updated_at INTEGER,last_activity_at INTEGER,deleted_at INTEGER,transport TEXT,session_settings TEXT);
            """)
        for sid in ["sess-1", "sess-empty"] {
            let s = try sourceDB.prepare("INSERT INTO sessions VALUES(?,'/demo','owner',?,'','completed',1000,2000,3000,NULL,'local','')")
            s.bind([sid, "Session \(sid)"])
            _ = try s.next()
        }

        let log = projectDir.appendingPathComponent("sess-1.jsonl")
        let lines = [
            #"{"type":"message","id":"m1","role":"user","sessionId":"sess-1","contentText":"Alpha contentText question"}"#,
            #"{"type":"message","id":"m2","role":"user","sessionId":"sess-1","contentText":"<teammate-message from=\"bot\">hidden</teammate-message>"}"#
        ].joined(separator: "\n") + "\n"
        try lines.write(to: log, atomically: true, encoding: .utf8)

        let emptyLog = projectDir.appendingPathComponent("sess-empty.jsonl")
        try Data().write(to: emptyLog)

        let dbURL = dir.appendingPathComponent("topics.sqlite")
        let index = try AITopicIndex(url: dbURL)
        let importer = WorkBuddyTopicImporter(index: index, root: wbRoot, checkpoint: {})
        try importer.refresh(progress: {})

        let found = try index.search("contentText", providers: [.workbuddy])
        XCTAssertEqual(found.topics.count, 1)
        let transcript = try XCTUnwrap(try index.transcript(found.topics[0].key))
        XCTAssertEqual(transcript.messages.map(\.text), ["Alpha contentText question"])

        // Second refresh must not rewrite the unchanged 0-byte log cursor.
        let emptyPath = try XCTUnwrap(try index.topic("workbuddy:sess-empty")?.transcript)
        let cursorBefore = try index.cursor(emptyPath)
        XCTAssertNotNil(cursorBefore)
        try importer.refresh(progress: {})
        XCTAssertEqual(try index.cursor(emptyPath)?.identity, cursorBefore?.identity)
    }

    func testAIConversationWindowPreservesExcerptOffsetsAcrossLanguageSwitchAndReleasesMonitor() throws {
        _ = NSApplication.shared
        let previousLang = L10n.snapshotChinese
        defer { L10n.snapshotChinese = previousLang }
        L10n.snapshotChinese = true

        let topic = AITopic(id: "1", provider: .codex, title: "Title", project: "/tmp/p", excerpt: "Hello world")
        let content = AIConversationContent(topic: topic, messages: [
            .init(role: "user", text: "First prompt"),
            .init(role: "assistant", text: "Second answer payload")
        ], truncated: false)

        let controller = AIConversationWindow(content: content, query: "", snapshot: true)
        var collected: [WorkExcerpt] = []
        var closed = false
        controller.onCollect = { collected = $0; return true }
        controller.onClose = { closed = true }

        let target = "Second answer payload"
        let range = (controller.textView.string as NSString).range(of: target)
        XCTAssertNotEqual(range.location, NSNotFound)
        controller.textView.setSelectedRange(range)

        // Switch UI language while preview window stays open ("你" -> "You" changes UTF-16 length by +2).
        L10n.snapshotChinese = false
        controller.collectButton.onPress?()
        XCTAssertEqual(collected.count, 1)
        XCTAssertEqual(collected.first?.text, target)

        controller.close()
        XCTAssertTrue(closed)
    }

    func testPreviewKeysInvalidatesOnCloseAndIgnoresEscapeWithMarkedText() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        editor.isEditable = true
        window.contentView?.addSubview(editor)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editor)

        var closeCount = 0
        let keys = PreviewKeys(window: window) { closeCount += 1 }
        XCTAssertTrue(keys.isActive)

        editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        let esc = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        ))
        XCTAssertFalse(keys.handle(esc))
        XCTAssertEqual(closeCount, 0)

        window.close()
        XCTAssertFalse(keys.isActive)
    }

    private final class MockSpotlightTap: SpotlightTap {
        var active = true
        let emit: (SpotlightTapEvent) -> Void
        init(_ emit: @escaping (SpotlightTapEvent) -> Void) { self.emit = emit }
        func invalidate() { active = false }
    }

    func testSpotlightShortcutRecoversAfterScreenUnlockAndUnavailableCooldown() {
        let suite = "PinfindSpotAudit-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        SettingsPreferences.register(in: defaults)
        defaults.set(49, forKey: "hotKeyCode")
        defaults.set(2048, forKey: "hotKeyModifiers") // optionKey

        var clock: TimeInterval = 100
        var taps: [MockSpotlightTap] = []
        let shortcut = SpotlightShortcut(defaults: defaults, trusted: { true }, connect: {
            let tap = MockSpotlightTap($0); taps.append(tap); return tap
        }, now: { clock }, timeoutWindow: 60, wakeRetryDelay: 0.05, activate: {})
        shortcut.start()
        defer { shortcut.stop() }
        shortcut.setEnabled(true)
        XCTAssertEqual(shortcut.state, .active)

        // Screen lock suspends; screen unlock restores automatically.
        let distributed = DistributedNotificationCenter.default()
        distributed.post(name: SpotlightShortcut.screenLockedNotification, object: nil)
        waitUntil(0.5) { shortcut.state == .suspended }
        XCTAssertEqual(shortcut.state, .suspended)
        distributed.post(name: SpotlightShortcut.screenUnlockedNotification, object: nil)
        waitUntil(0.5) { shortcut.state == .active }
        XCTAssertEqual(shortcut.state, .active)

        // Transient disable pauses; immediate refresh stays paused, cooldown refresh recovers.
        taps.last?.emit(.disabled)
        XCTAssertEqual(shortcut.state, .unavailable)
        shortcut.refresh()
        XCTAssertEqual(shortcut.state, .unavailable)
        clock += 61
        shortcut.refresh()
        XCTAssertEqual(shortcut.state, .active)
    }
}
