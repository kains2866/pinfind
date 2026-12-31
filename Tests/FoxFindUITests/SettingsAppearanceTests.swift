import AppKit
import SwiftUI
import XCTest
@testable import FoxFindApp

final class SettingsAppearanceTests: XCTestCase {
    func testAboutLinksToPersonalFork() {
        XCTAssertEqual(AboutSettingsView.repositoryURL.absoluteString, "https://github.com/kains2866/fox-find")
    }

    func testSettingsSnapshotUsesOnlyItsInjectedPreferences() throws {
        let suite = "FoxFindSettings-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SettingsModel(snapshot: true, languageDefaults: defaults, preferences: defaults)
        model.setPinyin(false)
        XCTAssertEqual(defaults.object(forKey: "pinyinEnabled") as? Bool, false)
        model.setLogin(true)
        XCTAssertFalse(model.launchAtLogin)
        let priorLanguage = L10n.snapshotChinese
        defer { L10n.snapshotChinese = priorLanguage }
        for chinese in [true, false] {
            L10n.snapshotChinese = chinese
            let preview = SettingsModel(snapshot: true, languageDefaults: defaults, preferences: defaults)
            XCTAssertEqual(preview.language, chinese ? .chinese : .english)
        }
    }

    func testAppearanceRowsLeaveRoomForContentSearchInBothLanguages() throws {
        _ = NSApplication.shared
        let suite = "FoxFindSettingsAppearance-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let originalLanguage = L10n.snapshotChinese
        defer {
            defaults.removePersistentDomain(forName: suite)
            L10n.snapshotChinese = originalLanguage
        }
        let preferences = AppearancePreferences(defaults: defaults)
        for chinese in [true, false] {
            L10n.snapshotChinese = chinese
            for mode in AppearancePreferences.Mode.allCases {
                preferences.select(mode)
                preferences.setStrength(mode == .dark ? 1 : 0)
                let host = NSHostingView(rootView: AppearanceSettingsView(model: preferences)
                    .settingsButtons()
                    .frame(width: 540 - 2 * Theme.Space.page).fixedSize(horizontal: false, vertical: true))
                host.appearance = mode.appearance
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.fittingSize.height, 96, accuracy: 1, "\(mode), Chinese: \(chinese)")
            }
        }
    }

    func testSettingsWindowAndShellShareTheSameViewport() throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController(model: SettingsModel(snapshot: true))
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        content.layoutSubtreeIfNeeded()
        XCTAssertEqual(window.frame.size, NSSize(width: 540, height: 628))
        XCTAssertEqual(content.bounds.size, window.frame.size)
        XCTAssertEqual(controller.model.pages, [.general, .index, .scope, .drives, .about])
        for missing in [SettingsPage.content, .chats] {
            controller.model.selectPage(.about, in: window)
            controller.model.selectPage(missing, in: window)
            XCTAssertEqual(controller.model.page, .general)
        }
    }
}
