import AppKit
import XCTest
@testable import FoxFindApp
@testable import FoxFindContent

final class SettingsPresentationTests: XCTestCase {
    func testNavigationStaysVisibleAndReopensTheRequestedPage() throws {
        _ = NSApplication.shared
        let suite = "FoxSettingsNavigation-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SettingsModel(snapshot: true, languageDefaults: defaults, preferences: defaults)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        model.aiTopics = AITopicManager(defaults: defaults, url: root.appendingPathComponent("topics.sqlite"),
                                        locations: .init(home: root), detectProviders: { [] })
        let content = LocalFindExtension(snapshotID: suite)
        let guide = GuideModel(defaults: defaults, returningUser: true)
        let controller = SettingsWindowController(model: model, appExtension: content, guide: guide)
        let window = try XCTUnwrap(controller.window), view = try XCTUnwrap(window.contentView)
        defer { window.close() }
        func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.06)); view.layoutSubtreeIfNeeded()
        }
        settle()
        let tabs = try XCTUnwrap(descendants(view).compactMap { $0 as? SettingsNavigation.Control }.first)
        let frame = tabs.convert(tabs.bounds, to: view)
        XCTAssertNil(tabs.enclosingScrollView)
        XCTAssertEqual(tabs.segmentCount, 7)
        XCTAssertEqual(model.page, .general)
        for (index, page) in SettingsPage.allCases.enumerated() {
            tabs.selectedSegment = index
            XCTAssertTrue(tabs.sendAction(tabs.action, to: tabs.target)); settle()
            XCTAssertEqual(model.page, page)
            XCTAssertEqual(tabs.label(forSegment: index), page.title)
            let scroll = try XCTUnwrap(descendants(view).compactMap { $0 as? NSScrollView }.first)
            let document = try XCTUnwrap(scroll.documentView)
            XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1)
            if page == .general { XCTAssertLessThanOrEqual(document.frame.height, scroll.contentView.bounds.height + 1) }
            if page == .content {
                XCTAssertGreaterThan(document.frame.height, scroll.contentView.bounds.height)
                scroll.contentView.scroll(to: NSPoint(x: 0, y: document.frame.height - scroll.contentView.bounds.height))
                scroll.reflectScrolledClipView(scroll.contentView); settle()
            }
            XCTAssertEqual(tabs.convert(tabs.bounds, to: view), frame)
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
        XCTAssertEqual(model.page, .general); XCTAssertEqual(tabs.selectedSegment, 0)
    }

    func testAppearanceControlsWithContentSettingsOpen() throws {
        guard let folder = ProcessInfo.processInfo.environment["FOX_SETTINGS_SNAPSHOTS"] else { throw XCTSkip("Opt-in settings window interaction") }
        let app = NSApplication.shared, priorAppearance = app.appearance, priorLanguage = L10n.snapshotChinese
        let suite = "FoxSettings-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            app.appearance = priorAppearance; L10n.snapshotChinese = priorLanguage
            defaults.removePersistentDomain(forName: suite)
        }
        let content = LocalFindExtension(snapshotID: suite)
        XCTAssertNil(content.supplementarySearchProvider)
        XCTAssertEqual(content.settings.folders, ["/FoxFindDemo/Projects"])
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
            if #available(macOS 26.0, *) {
                let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
                XCTAssertEqual(window.frame.height - close.convert(close.bounds, to: nil).midY, 26, accuracy: 2)
            }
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
                if CGPreflightScreenCaptureAccess(), ProcessInfo.processInfo.environment["FOX_GLASS_SNAPSHOTS"] != nil {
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
