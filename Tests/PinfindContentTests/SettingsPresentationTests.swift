import AppKit
import XCTest
@testable import PinfindApp
@testable import PinfindContent

final class SettingsPresentationTests: XCTestCase {
    func testNavigationStaysVisibleAndReopensTheRequestedPage() throws {
        _ = NSApplication.shared
        let suite = "PinfindSettingsNavigation-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SettingsModel(snapshot: true, languageDefaults: defaults, preferences: defaults)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        model.aiTopics = AITopicManager(defaults: defaults, url: root.appendingPathComponent("topics.sqlite"),
                                        locations: .init(home: root), detectProviders: { [] })
        let content = PinfindExtension(snapshotID: suite)
        let guide = GuideModel(defaults: defaults, returningUser: true)
        let controller = SettingsWindowController(model: model, appExtension: content, guide: guide)
        let window = try XCTUnwrap(controller.window), view = try XCTUnwrap(window.contentView)
        defer { window.close() }
        func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.06)); view.layoutSubtreeIfNeeded()
        }
        settle()
        let tabs = try XCTUnwrap(window.toolbar)
        let material = try XCTUnwrap(descendants(view).compactMap { $0 as? PanelSurface }.first)
        XCTAssertEqual(material.convert(material.bounds, to: nil), NSRect(origin: .zero, size: window.frame.size))
        let frame = window.contentLayoutRect
        XCTAssertEqual(window.toolbarStyle, .preference)
        XCTAssertEqual(tabs.displayMode, .iconAndLabel)
        XCTAssertEqual(tabs.items.map(\.itemIdentifier), SettingsPage.allCases.map(\.identifier))
        XCTAssertEqual(tabs.selectedItemIdentifier, SettingsPage.general.identifier)
        XCTAssertEqual(model.page, .general)
        for (index, page) in SettingsPage.allCases.enumerated() {
            let item = tabs.items[index]
            XCTAssertNotNil(item.image); XCTAssertEqual(item.label, page.title)
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)); settle()
            XCTAssertEqual(model.page, page)
            XCTAssertEqual(tabs.selectedItemIdentifier, page.identifier)
            let scroll = try XCTUnwrap(descendants(view).compactMap { $0 as? NSScrollView }.first)
            XCTAssertLessThanOrEqual(scroll.convert(scroll.bounds, to: nil).maxY, frame.maxY + 1)
            let document = try XCTUnwrap(scroll.documentView)
            XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1)
            if page == .general { XCTAssertLessThanOrEqual(document.frame.height, scroll.contentView.bounds.height + 1) }
            if page == .content {
                XCTAssertGreaterThan(document.frame.height, scroll.contentView.bounds.height)
                scroll.contentView.scroll(to: NSPoint(x: 0, y: document.frame.height - scroll.contentView.bounds.height))
                scroll.reflectScrolledClipView(scroll.contentView); settle()
            }
            XCTAssertEqual(window.contentLayoutRect, frame)
        }
        content.start(chinese: true) { [weak controller] in controller?.present(page: .content) }
        defer { content.stop() }
        try XCTUnwrap(content.settingsMenuItem).action(); settle()
        XCTAssertEqual(model.page, .content)
        let previous = try XCTUnwrap(descendants(view).compactMap { $0 as? NSScrollView }.first)
        previous.contentView.scroll(to: NSPoint(x: 0, y: 180))
        previous.reflectScrolledClipView(previous.contentView); settle()
        XCTAssertGreaterThan(previous.contentView.bounds.minY, 0)
        controller.close()
        guide.send(.replay); guide.send(.configureContent)
        controller.present(page: .content); settle()
        XCTAssertEqual(model.page, .content); XCTAssertEqual(guide.step, .contentSetup)
        let guided = try XCTUnwrap(descendants(view).compactMap { $0 as? NSScrollView }.first)
        XCTAssertEqual(guided.contentView.bounds.minY, 0, accuracy: 1)
        model.selectPage(.chats, in: window); settle()
        XCTAssertFalse(guide.active)
        controller.close(); controller.present(); settle()
        XCTAssertEqual(model.page, .general); XCTAssertEqual(tabs.selectedItemIdentifier, SettingsPage.general.identifier)
        XCTAssertEqual(tabs.visibleItems?.map(\.label), model.pages.map(\.title))
        if ProcessInfo.processInfo.environment["PINFIND_SETTINGS_SNAPSHOTS"] != nil {
            // Exercise the actual title-bar hit area in the opt-in window test. With seven
            // centered toolbar items, the middle of the toolbar is the Content button.
            let point = NSPoint(x: window.frame.width / 2, y: window.contentLayoutRect.maxY + 32)
            let target = try XCTUnwrap(view.superview?.hitTest(point))
            func mouse(_ kind: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            NSApp.postEvent(try mouse(.leftMouseUp), atStart: true)
            target.mouseDown(with: try mouse(.leftMouseDown)); settle()
            XCTAssertEqual(model.page, .content)
            XCTAssertEqual(tabs.selectedItemIdentifier, SettingsPage.content.identifier)
        }
    }

    func testAppearanceControlsWithContentSettingsOpen() throws {
        guard let folder = ProcessInfo.processInfo.environment["PINFIND_SETTINGS_SNAPSHOTS"] else { throw XCTSkip("Opt-in settings window interaction") }
        let app = NSApplication.shared, priorAppearance = app.appearance, priorLanguage = L10n.snapshotChinese
        let suite = "PinfindSettings-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            app.appearance = priorAppearance; L10n.snapshotChinese = priorLanguage
            defaults.removePersistentDomain(forName: suite)
        }
        let content = PinfindExtension(snapshotID: suite)
        XCTAssertNil(content.supplementarySearchProvider)
        XCTAssertEqual(content.settings.folders, ["/PinfindDemo/Projects"])
        let destination = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for chinese in [true, false] {
            L10n.snapshotChinese = chinese
            content.languageDidChange(chinese: chinese)
            let model = SettingsModel(snapshot: true, languageDefaults: defaults, preferences: defaults)
            let preferences = model.appearancePreferences
            preferences.apply(to: app)
            let guide = GuideModel(defaults: defaults, returningUser: true)
            let controller = SettingsWindowController(model: model, appExtension: content, guide: guide)
            let window = try XCTUnwrap(controller.window), view = try XCTUnwrap(window.contentView)
            window.center(); window.makeKeyAndOrderFront(nil)
            defer { window.close() }
            func settle() {
                RunLoop.main.run(until: Date().addingTimeInterval(0.35))
                view.layoutSubtreeIfNeeded(); window.displayIfNeeded()
            }
            func controls(_ root: NSView) -> [NSControl] {
                ([root as? NSControl].compactMap { $0 }) + root.subviews.flatMap(controls)
            }
            settle()
            XCTAssertEqual(view.bounds.size, NSSize(width: 540, height: 628))
            let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
            XCTAssertGreaterThan(close.convert(close.bounds, to: nil).minY, window.contentLayoutRect.maxY)
            let toolbar = try XCTUnwrap(window.toolbar)
            XCTAssertEqual(toolbar.visibleItems?.map(\.label), model.pages.map(\.title))
            XCTAssertEqual(toolbar.items.count, 6)
            for (segment, mode) in AppearancePreferences.Mode.allCases.enumerated() {
                let picker = try XCTUnwrap(controls(view).compactMap { $0 as? NSSegmentedControl }.first { $0.segmentCount == 3 })
                picker.selectedSegment = segment
                XCTAssertTrue(picker.sendAction(picker.action, to: picker.target)); settle()
                XCTAssertEqual(preferences.mode, mode)
                XCTAssertEqual(window.frame.size, NSSize(width: 540, height: 628))
                XCTAssertEqual(Theme.dark(view), app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
                let name = "settings-\(chinese ? "zh" : "en")-\(mode.rawValue).png"
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                window.effectiveAppearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: bitmap) }
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: destination.appendingPathComponent(name))
                if CGPreflightScreenCaptureAccess(), ProcessInfo.processInfo.environment["PINFIND_GLASS_SNAPSHOTS"] != nil {
                    // Capture this opaque test window only, including its native title-bar controls.
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), destination.appendingPathComponent("window-" + name).path]
                    try capture.run(); capture.waitUntilExit()
                    XCTAssertEqual(capture.terminationStatus, 0)
                }
            }
            let picker = try XCTUnwrap(controls(view).compactMap { $0 as? NSSegmentedControl }.first { $0.segmentCount == 3 })
            for segment in [1, 0, 2, 1] {
                picker.selectedSegment = segment
                XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
            }
            settle()
            XCTAssertEqual(preferences.mode, .dark)
            XCTAssertEqual(AppearancePreferences(defaults: defaults).mode, .dark)
            XCTAssertTrue(Theme.dark(view))
            if !Theme.Surface.opaque {
                for value in [83.0, 22.0] {
                    let slider = try XCTUnwrap(controls(view).compactMap { $0 as? NSSlider }.first)
                    XCTAssertTrue(slider.isContinuous)
                    slider.doubleValue = value
                    XCTAssertTrue(slider.sendAction(slider.action, to: slider.target)); settle()
                    XCTAssertEqual(preferences.strength, value / 100, accuracy: 0.001)
                }
                preferences.setStrength(AppearancePreferences.defaultStrength)
            }
        }
    }
}
