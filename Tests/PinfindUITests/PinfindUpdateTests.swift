import XCTest
import AppKit
import PinfindCore
@testable import PinfindApp

final class PinfindUpdateTests: XCTestCase {
    func testReleaseNotesPreferTheAppLanguageAndKeepUnrecognizedText() {
        let notes = "### 中文\r\n\r\n- 改进搜索\r\n- 改进预览\r\n\r\n### English\r\n\r\n- Faster search\r\n- Better previews"
        XCTAssertEqual(UpdateNotes.lines(in: notes, chinese: true), ["- 改进搜索", "- 改进预览"])
        XCTAssertEqual(UpdateNotes.lines(in: notes, chinese: false), ["- Faster search", "- Better previews"])
        let plain = "Important\n### English\n[Details](https://example.org)"
        XCTAssertEqual(UpdateNotes.lines(in: plain, chinese: true), ["Important", "### English", "[Details](https://example.org)"])
        XCTAssertEqual(UpdateNotes.lines(in: " \n\t", chinese: true), [])
    }

    @MainActor func testLongNotesUseTheSharedScrollerAndEscapeDoesNotConfirmAnInstall() throws {
        _ = NSApplication.shared
        let body = try response { entry, _ in entry["body"] = String(repeating: "- A change to search results.\n", count: 40) }
        let release = try XCTUnwrap(PinfindRelease.parse(body, current: "1.0.9"))
        let model = UpdateManager(snapshot: true, current: "1.0.9")
        model.prepareSnapshot(.available, manifest: release)
        let panel = UpdateWindowController(model: model)
        let window = try XCTUnwrap(panel.window)
        defer { panel.close() }
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        let views = descendants(of: try XCTUnwrap(window.contentView))
        let scroll = try XCTUnwrap(views.compactMap { $0 as? ResultScrollView }.first)
        XCTAssertTrue(scroll.verticalScroller is TransientResultScroller)
        XCTAssertEqual(scroll.edgeFadeHeight, 12)
        XCTAssertTrue(scroll.fadesBottom)
        let last = try XCTUnwrap(scroll.documentView).bounds.height - scroll.contentView.bounds.height
        XCTAssertGreaterThan(last, 0)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: last))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertTrue(scroll.fadesTop); XCTAssertFalse(scroll.fadesBottom)
        XCTAssertTrue(scroll.scrollIndicatorVisible)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        window.sendEvent(escape)
        XCTAssertEqual(model.state, .idle)
        for phase in [TransferPhase.downloading(0.42), .ready, .installing] {
            model.prepareSnapshot(.transfer(phase), manifest: release)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            window.sendEvent(escape)
            XCTAssertEqual(model.state, .transfer(phase))
        }
    }

    @MainActor private func descendants(of view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants(of: $0) }
    }

    @MainActor func testOpenOfferMatchesSearchControlsAcrossLanguageAndAppearanceChanges() throws {
        _ = NSApplication.shared
        let savedLanguage = L10n.snapshotChinese
        defer { L10n.snapshotChinese = savedLanguage }
        let body = try response { entry, _ in
            entry["body"] = "### 中文\n- 加快搜索\n### English\n- " + String(repeating: "Faster search. ", count: 90)
        }
        let model = UpdateManager(snapshot: true)
        model.prepareSnapshot(.available, manifest: try PinfindRelease.parse(body, current: "1.0.9"))
        let panel = UpdateWindowController(model: model)
        defer { panel.close() }
        let window = try XCTUnwrap(panel.window), view = try XCTUnwrap(window.contentView)
        let field = SearchField(frame: NSRect(x: 0, y: 0, width: view.bounds.width, height: Theme.searchHeight))
        let footer = FooterBar(frame: NSRect(x: 0, y: 0, width: view.bounds.width, height: Theme.footerHeight))
        field.layoutSubtreeIfNeeded(); footer.layoutSubtreeIfNeeded()
        let views = descendants(of: view)
        let heading = try XCTUnwrap(views.compactMap { $0 as? NSTextField }.first { $0.cell is CenteredSearchCell })
        let action = try XCTUnwrap(views.compactMap { $0 as? ToolbarButton }.first { $0.accessibilityIdentifier() == "update.install" })
        let dismiss = try XCTUnwrap(views.compactMap { $0 as? SearchIconButton }.first)
        window.makeKeyAndOrderFront(nil)
        for chinese in [true, false, true] {
            window.appearance = NSAppearance(named: chinese ? .aqua : .darkAqua)
            L10n.snapshotChinese = chinese
            NotificationCenter.default.post(name: L10n.changed, object: nil)
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(Theme.dark(action), !chinese)
            XCTAssertEqual(heading.stringValue, L10n.text("update.available.title"))
            XCTAssertEqual(heading.font, field.input.font)
            XCTAssertEqual(heading.frame.minX, field.input.frame.minX)
            XCTAssertEqual(dismiss.frame.size, field.clear.frame.size)
            XCTAssertEqual(action.font, footer.settings.font)
            XCTAssertEqual(action.frame.height, footer.settings.frame.height)
            XCTAssertEqual(action.frame.maxX, footer.settings.frame.maxX)
            XCTAssertEqual(view.bounds.height, chinese ? 270 : 406)
            let point = action.convert(NSPoint(x: action.bounds.midX, y: action.bounds.midY), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
            let frame = action.frame
            action.mouseEntered(with: event); XCTAssertTrue(action.hovered)
            action.highlight(true); XCTAssertEqual(action.frame, frame)
            action.highlight(false); action.mouseExited(with: event); XCTAssertFalse(action.hovered)
        }
        XCTAssertTrue(window.makeFirstResponder(dismiss))
        window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)))
        XCTAssertEqual(model.state, .idle)
    }

    @MainActor func testActionsAndDividersUseSearchPanelChromeAcrossPhases() throws {
        _ = NSApplication.shared
        let model = UpdateManager(snapshot: true)
        let release = try XCTUnwrap(PinfindRelease.parse(response(), current: "1.0.9"))
        let panel = UpdateWindowController(model: model)
        defer { panel.close() }
        let content = try XCTUnwrap(panel.window?.contentView)
        for (state, actions) in [(UpdateState.available, ["skip", "install"]), (.failed, ["download", "retry"]),
                                 (.transfer(.downloading(0.42)), ["cancel"]), (.transfer(.ready), ["cancel", "confirm"]),
                                 (.transfer(.retryQuit), ["confirm"]), (.transfer(.installing), []), (.latest, ["close"])] {
            model.prepareSnapshot(state, manifest: state == .latest ? nil : release)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            content.layoutSubtreeIfNeeded()
            let views = descendants(of: content).filter { !$0.isHiddenOrHasHiddenAncestor }
            XCTAssertEqual(views.filter { $0 is PanelSurface }.count, 1)
            let lines = views.compactMap { $0 as? SeparatorView }.map { $0.frame.minY }.sorted()
            XCTAssertEqual(lines, [Theme.searchHeight, content.bounds.height - Theme.footerHeight])
            let buttons = views.compactMap { $0 as? NSButton }
            XCTAssertTrue(buttons.allSatisfy { $0 is ChromeButton || $0 is SearchIconButton })
            let footer = buttons.filter { $0.convert($0.bounds, to: nil).midY < Theme.footerHeight }
            XCTAssertEqual(Set(footer.compactMap { $0.accessibilityIdentifier() }), Set(actions.map { "update." + $0 }))
            for button in footer {
                XCTAssertEqual(button.convert(button.bounds, to: nil).midY, Theme.footerHeight / 2)
                XCTAssertEqual(button.font?.pointSize, 11.5)
            }
            if state == .available {
                XCTAssertTrue(buttons.contains { $0 is SearchIconButton })
                XCTAssertTrue(buttons.contains { $0 is ToolbarButton && $0.accessibilityIdentifier() == "update.notes" })
            }
            if case .transfer(.downloading) = state {
                let bar = try XCTUnwrap(views.compactMap { $0 as? NSProgressIndicator }.first { !$0.isIndeterminate })
                XCTAssertEqual(bar.doubleValue / bar.maxValue, 0.42, accuracy: 0.001)
            }
        }
    }

    @MainActor private func clickFooter(in window: NSWindow, action: String) throws {
        let content = try XCTUnwrap(window.contentView)
        let button = try XCTUnwrap(descendants(of: content).compactMap { $0 as? ChromeButton }.first {
            !$0.isHiddenOrHasHiddenAncestor && $0.accessibilityIdentifier() == "update." + action
        })
        let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        XCTAssertEqual(point.y, Theme.footerHeight / 2)
        func mouse(_ kind: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point,
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        // NSButton tracks mouse-up synchronously inside mouseDown.
        NSApp.postEvent(try mouse(.leftMouseUp), atStart: true)
        window.sendEvent(try mouse(.leftMouseDown))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }

    @MainActor func testRetryAndCloseFromTheSamePanel() throws {
        _ = NSApplication.shared
        let suite = "PinfindUpdatePanel." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var attempts = 0
        let model = UpdateManager(preferences: UpdatePreferences(defaults: defaults)) { _ in
            attempts += 1
            if attempts == 1 { throw PinfindRelease.Failure.network }
            return nil
        }
        let panel = UpdateWindowController(model: model)
        defer { panel.close() }
        let window = try XCTUnwrap(panel.window)
        window.makeKeyAndOrderFront(nil)
        model.check()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertEqual(model.state, .failed)
        try clickFooter(in: window, action: "retry")
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(model.state, .latest)
        try clickFooter(in: window, action: "close")
        XCTAssertEqual(model.state, .idle)
    }

    @MainActor func testSkipButtonDismissesOnlyThisOffer() throws {
        _ = NSApplication.shared
        let model = UpdateManager(snapshot: true)
        model.prepareSnapshot(.available, manifest: try PinfindRelease.parse(response(), current: "1.0.9"))
        let controller = UpdateWindowController(model: model)
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let content = try XCTUnwrap(window.contentView)
        window.makeKeyAndOrderFront(nil)
        content.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        try clickFooter(in: window, action: "skip")
        XCTAssertEqual(model.state, .idle)
        XCTAssertNil(model.release)
    }
    @MainActor func testUpdateWindowFitsOfferAndConfirmationInSameSession() throws {
        _ = NSApplication.shared
        let release = try PinfindRelease.parse(response { entry, _ in entry["body"] = String(repeating: "- Change\n", count: 20) }, current: "1.0.9")
        let short = try PinfindRelease.parse(response(), current: "1.0.9")
        let empty = try PinfindRelease.parse(response { entry, _ in entry["body"] = " \n" }, current: "1.0.9")
        let model = UpdateManager(snapshot: true)
        model.prepareSnapshot(.checking, manifest: nil)
        let panel = UpdateWindowController(model: model)
        let window = try XCTUnwrap(panel.window)
        defer { window.close() }
        for (phase, offer, height) in [(UpdateState.available, empty, 270.0), (.available, short, 270.0), (.available, release, 406.0),
                                       (.transfer(.downloading(0.42)), release, 270.0), (.transfer(.ready), release, 270.0)] {
            model.prepareSnapshot(phase, manifest: offer)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(window.contentView?.bounds.size, NSSize(width: 440, height: height))
        }
    }
    @MainActor func testLaunchIntervalManualOverrideAndSkip() async throws {
        let suite = "PinfindChecks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = UpdatePreferences(defaults: defaults)
        let now = Date()
        let result = try PinfindRelease.parse(response(), current: "1.0.9")
        var calls = 0
        func instance() -> UpdateManager {
            UpdateManager(preferences: prefs) { _ in
                calls += 1
                XCTAssertEqual(prefs.lastCheck, now)
                return result
            }
        }
        let first = instance()
        first.start(now: now); first.start(now: now)
        await Task.yield()
        XCTAssertEqual(first.state, .available)
        first.dismiss()
        XCTAssertEqual(prefs.skippedVersion, "1.0.10")
        let second = instance()
        second.start(now: now.addingTimeInterval(86_399))
        XCTAssertEqual(second.state, .idle)
        second.automatic = false
        second.check(); second.check()
        await Task.yield()
        XCTAssertEqual(second.state, .available)
        XCTAssertEqual(calls, 2)
        second.skip()
        let third = instance()
        third.start(now: now.addingTimeInterval(86_400))
        XCTAssertEqual(third.state, .idle)
        third.automatic = true
        let fourth = UpdateManager(preferences: prefs) { _ in result }
        fourth.start(now: now.addingTimeInterval(86_400))
        await Task.yield()
        XCTAssertEqual(fourth.state, .idle)
        XCTAssertEqual(prefs.lastCheck, now.addingTimeInterval(86_400))
    }
    @MainActor func testCancelledRequestCannotPublishAfterRetry() async throws {
        let suite = "PinfindRetry." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var calls = 0
        var suspended: CheckedContinuation<PinfindRelease?, Never>?
        let manager = UpdateManager(preferences: UpdatePreferences(defaults: defaults)) { _ in
            calls += 1
            switch calls {
            case 1: return await withCheckedContinuation { suspended = $0 }
            case 2: throw PinfindRelease.Failure.network
            case 3: throw PinfindRelease.Failure.unavailable
            default: return nil
            }
        }
        manager.check(); await Task.yield()
        manager.cancel(); XCTAssertEqual(manager.state, .idle)
        manager.check(); await Task.yield(); XCTAssertEqual(manager.state, .failed)
        try XCTUnwrap(suspended).resume(returning: nil)
        await Task.yield(); XCTAssertEqual(manager.state, .failed)
        manager.check(); await Task.yield(); XCTAssertEqual(manager.state, .unpublished)
        manager.check(); await Task.yield(); XCTAssertEqual(manager.state, .latest)
    }
    @MainActor func testPendingExportsAndUncommittedDrafts() {
        _ = NSApplication.shared
        let suite = "PinfindDraft." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsModel(snapshot: true, languageDefaults: defaults, preferences: defaults)
        settings.excludedExtensionsText = "temp tmp"
        XCTAssertTrue(settings.hasPendingChanges)
        settings.commitExcludedExtensions()
        XCTAssertFalse(settings.hasPendingChanges)
        let window = WorkCollectionWindow(store: WorkCollectionStore(defaults: defaults), snapshot: true)
        defer { window.close() }
        window.notes.string = String(repeating: "x", count: 8001)
        window.textDidChange(Notification(name: NSText.didChangeNotification))
        XCTAssertTrue(window.hasDraft)
        window.notes.string = "saved"
        window.textDidChange(Notification(name: NSText.didChangeNotification))
        XCTAssertFalse(window.hasDraft)
        PendingExports.begin(); PendingExports.begin(); PendingExports.end()
        XCTAssertTrue(PendingExports.active)
        PendingExports.end(); XCTAssertFalse(PendingExports.active)
    }
    private let base = "https://github.com/kains2866/pinfind/releases"
    private func response(_ version: String = "1.0.10", change: (inout [String: Any], inout [[String: Any]]) -> Void = { _, _ in }) throws -> Data {
        let tag = "pinfind-v" + version
        var json: [String: Any] = ["tag_name": tag, "draft": false, "prerelease": false, "html_url": base + "/tag/" + tag, "body": "New version"]
        var assets: [[String: Any]] = ["Pinfind-\(version).dmg", "appcast.xml", "Pinfind-\(version).zip"].map {
            ["name": $0, "browser_download_url": base + "/download/" + tag + "/" + $0, "state": "uploaded", "size": 100]
        }
        change(&json, &assets)
        json["assets"] = assets
        return try JSONSerialization.data(withJSONObject: json)
    }
    func testStableReleaseAndPinnedArchive() throws {
        let release = try XCTUnwrap(PinfindRelease.parse(response(), current: "1.0.9"))
        let item = try XCTUnwrap(release.installation)
        XCTAssertEqual(item.feed.absoluteString, base + "/download/pinfind-v1.0.10/appcast.xml")
        XCTAssertTrue(item.accepts(version: "1.0.10", build: "44", current: "43", url: item.archive, bytes: 100))
        for build in ["43", "42", "044", "-1", "44a"] {
            XCTAssertFalse(item.accepts(version: "1.0.10", build: build, current: "43", url: item.archive, bytes: 100))
        }
        XCTAssertFalse(item.accepts(version: "1.0.11", build: "44", current: "43", url: item.archive, bytes: 100))
        XCTAssertFalse(item.accepts(version: "1.0.10", build: "44", current: "43", url: release.download, bytes: 100))
        XCTAssertFalse(item.accepts(version: "1.0.10", build: "44", current: "43", url: item.archive, bytes: 99))
        for version in ["1.0.10", "1.0.9"] { XCTAssertNil(try PinfindRelease.parse(response(version), current: "1.0.10")) }
        for version in ["1.01.2", "1.0.1-rc", "1.0", "0.0.2+1", "1.2.3.4"] {
            XCTAssertThrowsError(try PinfindRelease.parse(response(version), current: "0.0.1"))
        }
    }
    func testInvalidOriginOrMissingDiskImageFailsClosed() throws {
        for key in ["draft", "prerelease", "tag_name", "html_url"] {
            let data = try response { entry, _ in entry[key] = key == "draft" || key == "prerelease" ? true : "https://example.org" as Any }
            XCTAssertThrowsError(try PinfindRelease.parse(data, current: "1.0.0"))
        }
        for status in [404, 403, 503, 200] {
            let http = HTTPURLResponse(url: status == 200 ? URL(string: "https://example.org")! : PinfindRelease.endpoint, statusCode: status, httpVersion: nil, headerFields: nil)!
            XCTAssertThrowsError(try PinfindRelease.validate(response(), response: http, current: "1.0.0"))
        }
        XCTAssertThrowsError(try PinfindRelease.parse(response { _, assets in assets.removeFirst() }, current: "1.0.0"))
    }
    func testIncompleteInstallationOnlyAllowsValidatedDMG() throws {
        for i in 0...2 {
            for problem in 0...4 {
                let data = try response { _, files in
                    switch problem {
                    case 0: files[i]["size"] = 0
                    case 1: files[i]["state"] = "starter"
                    case 2: files[i]["browser_download_url"] = "https://example.org"
                    case 3: files.append(files[i])
                    default: files.remove(at: i)
                    }
                }
                if i == 0 { XCTAssertThrowsError(try PinfindRelease.parse(data, current: "1.0.0")) }
                else {
                    let release = try XCTUnwrap(PinfindRelease.parse(data, current: "1.0.0"))
                    XCTAssertNil(release.installation)
                    XCTAssertEqual(release.download.absoluteString, base + "/download/pinfind-v1.0.10/Pinfind-1.0.10.dmg")
                }
            }
        }
    }

    @MainActor func testDismissedUpdateManagerDeallocatesWithoutRetainCycle() throws {
        _ = NSApplication.shared
        let release = try PinfindRelease.parse(response(), current: "1.0.9")
        weak var weakManager: UpdateManager?
        autoreleasepool {
            let manager = UpdateManager(snapshot: true)
            weakManager = manager
            manager.prepareSnapshot(.available, manifest: release)
            manager.dismiss()
            XCTAssertEqual(manager.state, .idle)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(weakManager)
    }

    #if PINFIND_SPARKLE
    @MainActor func testRetryQuitRefreshesBlockerAndConfirmsOnceClear() throws {
        let release = try XCTUnwrap(PinfindRelease.parse(response(), current: "1.0.9"))
        let offer = try XCTUnwrap(release.installation)
        var activeBlocker: UpdateBlocker? = .writing
        var phases: [TransferPhase] = []
        var focuses = 0
        var retries = 0
        let transfer = UpdateTransfer(offer: offer, blocker: { activeBlocker }, focus: { focuses += 1 },
                                      changed: { phases.append($0) }, completion: { _ in })
        transfer.showReady { _ in }
        activeBlocker = nil
        transfer.confirm()
        XCTAssertEqual(transfer.phase, .installing)
        transfer.showInstallingUpdate(withApplicationTerminated: false) { retries += 1 }
        XCTAssertEqual(transfer.phase, .retryQuit)

        let before = phases.count
        activeBlocker = .writing
        transfer.confirm()
        XCTAssertEqual(retries, 0)
        XCTAssertEqual(focuses, 1)
        XCTAssertEqual(phases.count, before + 1)
        XCTAssertEqual(phases.last, .retryQuit)

        activeBlocker = .draft
        transfer.confirm()
        XCTAssertEqual(retries, 0)
        XCTAssertEqual(focuses, 2)
        XCTAssertEqual(phases.count, before + 2)
        XCTAssertEqual(phases.last, .retryQuit)

        activeBlocker = nil
        transfer.confirm()
        XCTAssertEqual(retries, 1)
        XCTAssertEqual(transfer.phase, .installing)
    }
    #endif
}
