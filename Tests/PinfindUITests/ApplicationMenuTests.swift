import AppKit
import SwiftUI
import XCTest
@testable import PinfindApp

final class ApplicationMenuTests: XCTestCase {
    func testDefaultFilterCycleShowsFilesOnly() {
        _ = NSApplication.shared
        let bar = FilterBar(frame: NSRect(x: 0, y: 0, width: 1200, height: 50))
        bar.layout()
        XCTAssertTrue(bar.conversationsButton.isHidden)
        bar.cycle(-1)
        XCTAssertEqual(bar.options.kind, 8)
        XCTAssertFalse(bar.aiSelected)
        bar.cycle(1)
        XCTAssertNil(bar.options.kind)
    }
    private final class Extension: ApplicationExtension {
        var chinese = true
        var visible = true
        var clicks = 0
        var onSettingsMenuItemChange: (() -> Void)?
        var settingsMenuItem: ApplicationMenuItem? {
            ApplicationMenuItem(title: chinese ? "扩展设置…" : "Extension Settings…", isVisible: visible) { [weak self] in self?.clicks += 1 }
        }
        func start(chinese: Bool, showSettings: @escaping () -> Void) { self.chinese = chinese }
        func stop() { }
        func handle(_ url: URL) { }
        func languageDidChange(chinese: Bool) { self.chinese = chinese; onSettingsMenuItemChange?() }
        func settingsSection(window: @escaping () -> NSWindow?) -> AnyView { AnyView(EmptyView()) }
    }
    private final class EmptyExtension: ApplicationExtension {
        func start(chinese: Bool, showSettings: @escaping () -> Void) { }
        func stop() { }
        func handle(_ url: URL) { }
        func languageDidChange(chinese: Bool) { }
        func settingsSection(window: @escaping () -> NSWindow?) -> AnyView { AnyView(EmptyView()) }
    }

    func testDefaultExtensionLeavesMenuUnchanged() {
        _ = NSApplication.shared
        let plain = AppDelegate(), extended = AppDelegate(appExtension: EmptyExtension())
        let first = plain.makeMenu(), second = extended.makeMenu()
        XCTAssertEqual(first.items.map(\.title), second.items.map(\.title))
        XCTAssertEqual(first.items.map(\.isHidden), second.items.map(\.isHidden))
        XCTAssertEqual(first.items.filter { $0.title == L10n.text("update.check") && !$0.isHidden && $0.isEnabled }.count, 1)
    }

    func testItemPlacementActionAndImmediateVisibilityUpdates() throws {
        _ = NSApplication.shared
        let ext = Extension(), delegate = AppDelegate(appExtension: ext)
        let menu = delegate.makeMenu()
        let settings = try XCTUnwrap(menu.items.firstIndex { $0.action == #selector(AppDelegate.showSettings) })
        let supplied = menu.items[settings + 1]
        XCTAssertEqual(supplied.title, "扩展设置…")
        menu.performActionForItem(at: settings + 1)
        XCTAssertEqual(ext.clicks, 1)
        ext.visible = false; ext.onSettingsMenuItemChange?()
        XCTAssertTrue(supplied.isHidden)
        ext.visible = true; ext.onSettingsMenuItemChange?()
        XCTAssertFalse(supplied.isHidden)
    }

    func testLanguageChangeRefreshesBothExistingMenuItems() throws {
        _ = NSApplication.shared
        let name = "ApplicationMenuTests-\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
        let original = L10n.language, snapshot = L10n.snapshotChinese
        L10n.snapshotChinese = nil
        defer { L10n.setLanguage(original, in: defaults); L10n.snapshotChinese = snapshot; defaults.removePersistentDomain(forName: name) }
        L10n.setLanguage(.chinese, in: defaults)
        let ext = Extension(), delegate = AppDelegate(appExtension: ext), menu = delegate.makeMenu()
        let settings = try XCTUnwrap(menu.items.firstIndex { $0.action == #selector(AppDelegate.showSettings) })
        L10n.setLanguage(.english, in: defaults)
        XCTAssertEqual(menu.items[settings].title, "Settings…")
        XCTAssertEqual(menu.items[settings + 1].title, "Extension Settings…")
        L10n.setLanguage(.chinese, in: defaults)
        XCTAssertEqual(menu.items[settings].title, "设置…")
        XCTAssertEqual(menu.items[settings + 1].title, "扩展设置…")
    }

    private final class StubTap: SpotlightTap {
        var active = true
        func invalidate() { active = false }
    }

    func testSpotlightMenuItemVisibilityLocalizationAndRetry() throws {
        _ = NSApplication.shared
        let suite = "ApplicationMenuSpotlight-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let original = L10n.language, snapshot = L10n.snapshotChinese
        L10n.snapshotChinese = nil
        defer {
            L10n.setLanguage(original, in: defaults)
            L10n.snapshotChinese = snapshot
            defaults.removePersistentDomain(forName: suite)
        }
        L10n.setLanguage(.chinese, in: defaults)
        var trusted = false, canConnect = false
        let shortcut = SpotlightShortcut(defaults: defaults, trusted: { trusted }, requestAccess: {},
                                         connect: { _ in canConnect ? StubTap() : nil }, activate: {})
        shortcut.start()
        defer { shortcut.stop() }
        let delegate = AppDelegate(spotlightShortcut: shortcut)
        let menu = delegate.makeMenu()
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title == L10n.text("menu.spotlightPaused") })
        let status = menu.items[index]
        XCTAssertTrue(status.isHidden)

        shortcut.setEnabled(true)
        delegate.menuWillOpen(menu)
        XCTAssertEqual(shortcut.state, .needsAccess)
        XCTAssertFalse(status.isHidden)
        XCTAssertEqual(status.title, "⌘ 空格需要辅助功能权限…")

        L10n.setLanguage(.english, in: defaults)
        XCTAssertEqual(status.title, "⌘ Space needs Accessibility access…")

        trusted = true
        delegate.menuWillOpen(menu)
        XCTAssertEqual(shortcut.state, .unavailable)
        XCTAssertFalse(status.isHidden)
        XCTAssertEqual(status.title, "⌘ Space paused — click to retry")

        canConnect = true
        menu.performActionForItem(at: index)
        XCTAssertEqual(shortcut.state, .active)
        XCTAssertTrue(status.isHidden)
    }
}
