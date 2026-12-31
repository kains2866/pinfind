import AppKit
import Carbon
import FoxFindCore
import XCTest
@testable import FoxFindApp

final class SpotlightShortcutTests: XCTestCase {
    private func preferences() -> UserDefaults {
        let name = "PinfindShortcut-\(UUID())"
        let store = UserDefaults(suiteName: name)!
        addTeardownBlock { store.removePersistentDomain(forName: name) }
        SettingsPreferences.register(in: store)
        store.set(kVK_Space, forKey: "hotKeyCode")
        store.set(optionKey, forKey: "hotKeyModifiers")
        return store
    }

    func testSeparateOptInPreferenceAndBilingualSetting() {
        let store = preferences()
        XCTAssertEqual(store.object(forKey: "useSpotlightShortcut") as? Bool, false)
        for key in ["settings.spotlight", "settings.spotlightHint", "settings.spotlightAccess",
                    "settings.spotlightUnavailable", "settings.spotlightDuplicate",
                    "settings.spotlightReserved", "settings.accessibility"] {
            XCTAssertTrue(L10n.hasTranslation(for: key), key)
        }
        XCTAssertEqual(store.integer(forKey: "hotKeyCode"), kVK_Space)
        XCTAssertEqual(store.integer(forKey: "hotKeyModifiers"), optionKey)
    }

    func testOnlyCommandSpaceIsConsumedOnceAndItsReleaseFollowsThePress() {
        var filter = CommandSpaceFilter()
        var count = 0
        func send(_ key: Int64 = 49, _ flags: CGEventFlags = .maskCommand, up: Bool = false,
                  repeated: Bool = false, ready: Bool = true) -> Bool {
            filter.consume(key: key, flags: flags, down: !up, repeated: repeated) {
                count += 1
                return ready
            }
        }
        for extra: CGEventFlags in [.maskShift, .maskControl, .maskAlternate, .maskSecondaryFn] {
            XCTAssertFalse(send(49, [.maskCommand, extra]))
        }
        XCTAssertFalse(send(49, []))
        XCTAssertFalse(send(49, .maskAlternate))
        XCTAssertFalse(send(37))
        XCTAssertFalse(send(up: true))
        XCTAssertFalse(send(repeated: true))
        XCTAssertEqual(count, 0)
        XCTAssertTrue(send(49, [.maskCommand, .maskAlphaShift]))
        XCTAssertFalse(send(2))
        XCTAssertTrue(send(repeated: true))
        XCTAssertTrue(send(49, [], up: true))
        XCTAssertFalse(send(up: true))
        XCTAssertEqual(count, 1)
        XCTAssertFalse(send(ready: false))
        XCTAssertFalse(send(repeated: true))
        XCTAssertFalse(send(up: true))
        XCTAssertTrue(send())
        XCTAssertFalse(send(49, [])) // The prior release was lost.
        XCTAssertFalse(send(49, [], up: true))
        XCTAssertEqual(count, 3)
    }

    private final class Tap: SpotlightTap {
        var active = true
        let emit: (SpotlightTapEvent) -> Void
        init(_ emit: @escaping (SpotlightTapEvent) -> Void) { self.emit = emit }
        func invalidate() { active = false }
    }

    func testPermissionLossRecoveryAndRelaunchKeepCustomShortcut() {
        let store = preferences()
        var trusted = false, prompts = 0, opens = 0
        var taps: [Tap] = []
        func controller() -> SpotlightShortcut {
            SpotlightShortcut(defaults: store, trusted: { trusted }, requestAccess: { prompts += 1 }, connect: {
                let tap = Tap($0); taps.append(tap); return tap
            }, activate: { opens += 1 })
        }
        let first = controller()
        first.start()
        XCTAssertEqual(first.state, .off)
        first.setEnabled(true)
        XCTAssertEqual(first.state, .needsAccess)
        XCTAssertEqual(prompts, 1)
        first.refresh()
        XCTAssertTrue(taps.isEmpty)
        trusted = true
        first.refresh(); first.refresh()
        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(first.state, .active)
        taps.first?.emit(.pressed)
        XCTAssertEqual(opens, 1)
        trusted = false
        first.refresh()
        XCTAssertEqual(first.state, .needsAccess)
        XCTAssertEqual(taps.first?.active, false)
        taps.first?.emit(.pressed)
        first.stop(); first.refresh()
        XCTAssertEqual(opens, 1)
        XCTAssertTrue(store.bool(forKey: "useSpotlightShortcut"))
        let second = controller()
        second.start()
        XCTAssertEqual(second.state, .needsAccess)
        XCTAssertEqual(prompts, 1)
        trusted = true
        second.refresh()
        XCTAssertEqual(taps.count, 2)
        second.setEnabled(false)
        second.refresh()
        taps.last?.emit(.pressed)
        XCTAssertEqual(opens, 1)
        XCTAssertEqual(second.state, .off)
        XCTAssertFalse(taps.contains(where: \.active))
        XCTAssertFalse(store.bool(forKey: "useSpotlightShortcut"))
        XCTAssertEqual(store.integer(forKey: "hotKeyCode"), kVK_Space)
        XCTAssertEqual(store.integer(forKey: "hotKeyModifiers"), optionKey)
        second.stop()
    }

    func testFailureTimeoutSessionChangesAndLateCallbacks() {
        let store = preferences()
        store.set(true, forKey: "useSpotlightShortcut")
        var attempts = 0, opens = 0
        var taps: [Tap] = []
        let shortcut = SpotlightShortcut(defaults: store, trusted: { true }, connect: {
            attempts += 1
            guard attempts > 1 else { return nil }
            let tap = Tap($0); taps.append(tap); return tap
        }, activate: { opens += 1 })
        shortcut.start(); shortcut.refresh()
        XCTAssertEqual(shortcut.state, .unavailable)
        XCTAssertEqual(attempts, 1)
        shortcut.retry()
        XCTAssertEqual(shortcut.state, .active)
        taps.first?.emit(.timeout)
        XCTAssertEqual(taps.count, 2)
        taps.first?.emit(.pressed)
        taps.first?.emit(.disabled)
        XCTAssertEqual(opens, 0)
        XCTAssertEqual(shortcut.state, .active)
        taps.last?.emit(.timeout)
        XCTAssertEqual(shortcut.state, .unavailable)
        shortcut.refresh()
        XCTAssertEqual(taps.count, 2)
        shortcut.retry()
        taps.last?.emit(.disabled)
        XCTAssertEqual(shortcut.state, .unavailable)
        XCTAssertFalse(taps.contains(where: \.active))
        shortcut.retry()
        let center = NSWorkspace.shared.notificationCenter
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        center.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        shortcut.refresh()
        XCTAssertFalse(taps.contains(where: \.active))
        center.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        XCTAssertEqual(taps.filter(\.active).count, 1)
        taps.last?.active = false
        shortcut.refresh()
        XCTAssertEqual(taps.filter(\.active).count, 1)
        shortcut.stop()
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        taps.last?.emit(.pressed)
        XCTAssertFalse(taps.contains(where: \.active))
        XCTAssertEqual(opens, 0)
        XCTAssertTrue(store.bool(forKey: "useSpotlightShortcut"))
    }

    func testExistingCommandSpaceNeverCreatesASecondHandler() {
        let store = preferences()
        store.set(cmdKey, forKey: "hotKeyModifiers")
        store.set(true, forKey: "useSpotlightShortcut")
        let shortcut = SpotlightShortcut(defaults: store, trusted: { true }, connect: { _ in
            XCTFail("Duplicate binding"); return nil
        }, activate: {})
        shortcut.start()
        shortcut.setEnabled(true)
        XCTAssertEqual(shortcut.state, .off)
        XCTAssertEqual(store.integer(forKey: "hotKeyModifiers"), cmdKey)
        shortcut.stop()
    }

    func testOptInDuringSessionSwitchAndPermissionLostInCallback() throws {
        let store = preferences()
        var trusted = true, checks = 0, taps: [Tap] = []
        let shortcut = SpotlightShortcut(defaults: store, trusted: { checks += 1; return trusted },
                                         requestAccess: { XCTFail("Unexpected prompt") }, connect: {
            let tap = Tap($0); taps.append(tap); return tap
        }, activate: { XCTFail("Unexpected activation") })
        let center = NSWorkspace.shared.notificationCenter
        shortcut.start(); shortcut.start(); shortcut.refresh()
        defer { shortcut.stop() }
        center.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        shortcut.setEnabled(true)
        XCTAssertTrue(shortcut.enabled)
        XCTAssertTrue(taps.isEmpty)
        XCTAssertEqual(checks, 0)
        center.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        XCTAssertEqual(shortcut.state, .active)
        trusted = false
        let old = try XCTUnwrap(taps.last)
        old.emit(.permissionLost)
        XCTAssertEqual(shortcut.state, .needsAccess)
        XCTAssertFalse(old.active)
        trusted = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(shortcut.state, .active)
        old.emit(.pressed)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        shortcut.setEnabled(false)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(shortcut.state, .off)
        XCTAssertFalse(taps.contains(where: \.active))
    }

    func testRecordingConflictAndWindowClosePreserveBothShortcuts() throws {
        _ = NSApplication.shared
        let store = preferences()
        let shortcut = SpotlightShortcut(defaults: store, trusted: { true }, connect: Tap.init, activate: {})
        shortcut.start(); shortcut.setEnabled(true)
        let model = SettingsModel(snapshot: true, languageDefaults: store, preferences: store, spotlightShortcut: shortcut)
        model.keyCode = 49; model.modifiers = UInt32(optionKey)
        var registrations = 0
        model.registerHotKey = { code, modifiers in
            registrations += 1
            return code == kVK_Space && modifiers == optionKey
        }
        let controller = SettingsWindowController(model: model)
        let window = try XCTUnwrap(controller.window)
        defer { window.close(); shortcut.stop() }
        controller.present()
        model.beginRecording(in: window)
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        NSApp.sendEvent(key)
        XCTAssertEqual(model.shortcutError, L10n.text("settings.spotlightReserved"))
        XCTAssertTrue(model.recording)
        XCTAssertEqual(registrations, 0)
        window.close()
        XCTAssertFalse(model.recording)
        XCTAssertEqual(registrations, 1)
        controller.present()
        XCTAssertEqual(shortcut.state, .active)
        XCTAssertTrue(store.bool(forKey: "useSpotlightShortcut"))
        XCTAssertEqual(store.integer(forKey: "hotKeyModifiers"), optionKey)
    }

    func testToggleInSettingsKeepsRecorderAndShowsRecoveryWithoutScrolling() throws {
        _ = NSApplication.shared
        let previous = L10n.snapshotChinese, appearance = NSApp.appearance
        defer { L10n.snapshotChinese = previous; NSApp.appearance = appearance }
        for chinese in [true, false] {
            L10n.snapshotChinese = chinese
            var trusted = false, canConnect = true, prompts = 0
            let store = preferences()
            let shortcut = SpotlightShortcut(defaults: store, trusted: { trusted }, requestAccess: { prompts += 1 },
                                             connect: { canConnect ? Tap($0) : nil }, activate: {})
            shortcut.start()
            let model = SettingsModel(snapshot: true, languageDefaults: store, preferences: store, spotlightShortcut: shortcut)
            model.keyCode = 49; model.modifiers = UInt32(optionKey)
            model.registerHotKey = { $0 == 49 && $1 == optionKey }
            model.appearancePreferences.select(chinese ? .light : .dark)
            model.appearancePreferences.apply(to: NSApp)
            let controller = SettingsWindowController(model: model, guide: GuideModel(defaults: store, returningUser: true))
            let window = try XCTUnwrap(controller.window), view = try XCTUnwrap(window.contentView)
            defer { window.close(); shortcut.stop() }
            func children(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(children) }
            func settle(_ label: String) throws {
                RunLoop.main.run(until: Date().addingTimeInterval(0.16))
                view.layoutSubtreeIfNeeded()
                let scroll = try XCTUnwrap(children(view).compactMap { $0 as? NSScrollView }.first)
                XCTAssertLessThanOrEqual(try XCTUnwrap(scroll.documentView).frame.height, scroll.contentView.bounds.height + 1, label)
                if let folder = ProcessInfo.processInfo.environment["PINFIND_SHORTCUT_SNAPSHOTS"] {
                    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(chinese ? "zh" : "en")-\(label).png")
                    let root = view.superview ?? view
                    let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
                    window.effectiveAppearance.performAsCurrentDrawingAppearance { root.cacheDisplay(in: root.bounds, to: rep) }
                    try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
                }
            }
            try settle("off")
            let recorder = try XCTUnwrap(children(view).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "settings.shortcut" })
            let switches = children(view).compactMap { $0 as? NSSwitch }.sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
            let toggle = try XCTUnwrap(switches.first)
            let login = try XCTUnwrap(switches.dropFirst().first)
            let targetX = login.convert(login.bounds, to: nil).midX
            XCTAssertLessThan(toggle.convert(toggle.bounds, to: nil).midY, recorder.convert(recorder.bounds, to: nil).midY)
            XCTAssertEqual(toggle.state, .off)
            toggle.performClick(nil); try settle("permission")
            XCTAssertEqual(shortcut.state, .needsAccess)
            XCTAssertEqual(toggle.convert(toggle.bounds, to: nil).midX, targetX, accuracy: 1)
            XCTAssertEqual(prompts, 1)
            trusted = true; canConnect = false; model.refresh(); try settle("retry")
            XCTAssertEqual(shortcut.state, .unavailable)
            XCTAssertEqual(toggle.convert(toggle.bounds, to: nil).midX, targetX, accuracy: 1)
            canConnect = true; shortcut.retry(); try settle("active")
            XCTAssertEqual(shortcut.state, .active)
            recorder.performClick(nil); try settle("recording")
            XCTAssertTrue(model.recording)
            XCTAssertFalse(toggle.isEnabled)
            model.cancelRecording(); try settle("cancelled")
            XCTAssertEqual(recorder.title, chinese ? "⌥ 空格" : "⌥ Space")
            XCTAssertTrue(toggle.isEnabled)
            toggle.performClick(nil); try settle("disabled")
            XCTAssertEqual(shortcut.state, .off)
            XCTAssertEqual(store.integer(forKey: "hotKeyModifiers"), optionKey)
        }
    }

    func testTimeoutResetsAfterWindowAndWakeSchedulesRecovery() {
        let store = preferences()
        var clock: TimeInterval = 100
        var canConnect = true
        var taps: [Tap] = []
        let shortcut = SpotlightShortcut(defaults: store, trusted: { true }, connect: {
            guard canConnect else { return nil }
            let tap = Tap($0); taps.append(tap); return tap
        }, now: { clock }, timeoutWindow: 60, wakeRetryDelay: 0.05, activate: {})
        shortcut.start()
        defer { shortcut.stop() }
        shortcut.setEnabled(true)
        XCTAssertEqual(shortcut.state, .active)
        taps.last?.emit(.timeout)
        XCTAssertEqual(shortcut.state, .active)
        XCTAssertEqual(taps.count, 2)
        // A second timeout after the cooldown window recovers instead of permanently pausing.
        clock += 61
        taps.last?.emit(.timeout)
        XCTAssertEqual(shortcut.state, .active)
        XCTAssertEqual(taps.count, 3)
        // A back-to-back timeout inside the window pauses.
        clock += 5
        taps.last?.emit(.timeout)
        XCTAssertEqual(shortcut.state, .unavailable)
        // Sleep and wake recover from unavailable, including a transient failure right on wake.
        let center = NSWorkspace.shared.notificationCenter
        canConnect = false
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertEqual(shortcut.state, .suspended)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(shortcut.state, .unavailable)
        canConnect = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        XCTAssertEqual(shortcut.state, .active)
        XCTAssertEqual(taps.count, 4)
    }

    func testDuplicateGlobalShortcutDisablesToggleAndClosingWindowCommitsExclusions() throws {
        _ = NSApplication.shared
        let store = preferences()
        store.set(cmdKey, forKey: "hotKeyModifiers")
        let shortcut = SpotlightShortcut(defaults: store, trusted: { true }, connect: Tap.init, activate: {})
        shortcut.start()
        let model = SettingsModel(snapshot: false, languageDefaults: store, preferences: store, spotlightShortcut: shortcut)
        let controller = SettingsWindowController(model: model)
        let window = try XCTUnwrap(controller.window), view = try XCTUnwrap(window.contentView)
        defer { shortcut.stop() }
        controller.present()
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        view.layoutSubtreeIfNeeded()
        func children(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(children) }
        let switches = children(view).compactMap { $0 as? NSSwitch }.sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
        let toggle = try XCTUnwrap(switches.first)
        XCTAssertFalse(toggle.isEnabled)
        // Uncommitted excluded extensions must be committed when Settings closes so updates are not blocked.
        model.excludedExtensionsText = "log tmp"
        XCTAssertTrue(model.hasPendingChanges)
        window.close()
        XCTAssertFalse(model.hasPendingChanges)
        XCTAssertEqual(store.stringArray(forKey: "excludedExtensions"), ["log", "tmp"])
    }
}
