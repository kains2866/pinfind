import AppKit
import XCTest
@testable import FoxFindApp
@testable import FoxFindContent

final class SettingsPresentationTests: XCTestCase {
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
                let picker = try XCTUnwrap(controls(view).compactMap { $0 as? NSSegmentedControl }.first)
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
            let picker = try XCTUnwrap(controls(view).compactMap { $0 as? NSSegmentedControl }.first)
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
