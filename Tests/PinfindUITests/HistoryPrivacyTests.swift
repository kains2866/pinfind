import AppKit
import XCTest
@testable import PinfindApp

final class HistoryPrivacyTests: XCTestCase {
    private func isolated(_ body: (UserDefaults) throws -> Void) throws {
        _ = NSApplication.shared
        let suite = "PinfindHistory-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }

    func testRecordingPreferencesAreIndependentAndAlsoProtectLearning() throws {
        try isolated { defaults in
            let library = SearchLibrary(defaults: defaults), usage = SearchUsage(defaults: defaults)
            func record(_ text: String) {
                library.record(SavedSearch(query: text))
                library.recordOpened(sourceID: "startup", path: "/synthetic/\(text)")
                usage.record(query: text, target: "file:startup|/synthetic/\(text)")
            }
            record("before")
            defaults.set(false, forKey: "recordSearchHistory")
            record("file")
            usage.record(query: "hidden", target: "app:/synthetic/App.app")
            XCTAssertEqual(library.history.map(\.query), ["before"])
            XCTAssertEqual(library.recentFiles.map(\.name), ["file", "before"])
            XCTAssertEqual(usage.entries.map(\.query), ["before"])
            defaults.set(false, forKey: "recordRecentFiles")
            record("neither")
            library.toggleFavorite(SavedSearch(query: "saved"))
            defaults.set(true, forKey: "recordSearchHistory")
            record("search")
            let restored = SearchLibrary(defaults: defaults)
            XCTAssertEqual(restored.history.map(\.query), ["search", "before"])
            XCTAssertEqual(restored.recentFiles.map(\.name), ["file", "before"])
            XCTAssertEqual(restored.favorites.map(\.query), ["saved"])
            XCTAssertEqual(SearchUsage(defaults: defaults).entries.map(\.query), ["before"])
            defaults.set(true, forKey: "recordRecentFiles")
            record("after")
            XCTAssertEqual(usage.entries.map(\.query), ["after", "before"])
        }
    }

    func testIndividualHomePreferencesApplyBeforeDeduplicationAndKeepHistory() throws {
        try isolated { defaults in
            let c = SearchViewController(snapshot: true, preferences: defaults)
            _ = c.view
            c.library.record(SavedSearch(query: "saved"))
            let file = FileFavorite(sourceID: "startup", path: "/synthetic/favorite")
            c.fileFavorites.toggle(file)
            c.library.recordOpened(sourceID: file.sourceID, path: file.path)
            c.library.recordOpened(sourceID: file.sourceID, path: "/synthetic/recent")
            defaults.set(false, forKey: "showHomeSearches")
            defaults.set(false, forKey: "showHomeFavorites")
            c.refreshIdleHome()
            XCTAssertEqual(c.idle.idleData?.recentSearches, [])
            XCTAssertEqual(c.idle.idleData?.files.map(\.name), ["recent", "favorite"])
            XCTAssertEqual(c.idle.idleData?.files.map(\.isFavorite), [false, false])
            defaults.set(false, forKey: "showHomeRecentFiles")
            c.refreshIdleHome()
            XCTAssertFalse(c.idle.hasIdleActivityVisible)
            defaults.set(true, forKey: "showHomeFavorites")
            c.refreshIdleHome()
            XCTAssertEqual(c.idle.idleData?.files.map(\.isFavorite), [true])
            XCTAssertEqual(c.library.history.count, 1)
            XCTAssertEqual(c.library.recentFiles.count, 2)
        }
    }

    func testSettingsRespectLegacyMasterAndRefreshAnOpenHomeImmediately() throws {
        try isolated { defaults in
            defaults.set(false, forKey: "showHomeActivity")
            let c = SearchViewController(snapshot: true, preferences: defaults)
            _ = c.view
            let model = SettingsModel(snapshot: true, languageDefaults: defaults, preferences: defaults)
            XCTAssertFalse(model.showHomeActivity)
            c.library.record(SavedSearch(query: "existing"))
            model.setHistoryOption(.showHomeRecentFiles, false)
            XCTAssertFalse(c.idle.hasIdleActivityVisible)
            model.setShowHomeActivity(true)
            XCTAssertTrue(c.idle.hasIdleActivityVisible)
            model.setHistoryOption(.showHomeSearches, false)
            XCTAssertFalse(c.idle.hasIdleActivityVisible)
            c.library.record(SavedSearch(query: "hidden"))
            model.setShowHomeActivity(false)
            model.setShowHomeActivity(true)
            XCTAssertFalse(c.idle.hasIdleActivityVisible)
            model.setHistoryOption(.showHomeSearches, true)
            XCTAssertEqual(c.idle.idleData?.recentSearches.map(\.query), ["hidden", "existing"])
            let reopened = SettingsModel(snapshot: true, languageDefaults: defaults, preferences: defaults)
            XCTAssertFalse(reopened.historyEnabled(.showHomeRecentFiles))
            XCTAssertTrue(reopened.historyEnabled(.showHomeFavorites))
        }
    }

    func testHidingFavoritesKeepsIdentityChecksForSharedRecentPaths() throws {
        try isolated { defaults in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("PinfindHistory-\(UUID()).txt")
            try Data().write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            let c = SearchViewController(snapshot: true, preferences: defaults)
            _ = c.view
            c.openResource = { _ in XCTFail("A replaced favorite must not open through Recent"); return false }
            c.fileFavorites.toggle(FileFavorites.tracked(.init(sourceID: "startup", path: file.path)))
            c.library.recordOpened(sourceID: "startup", path: file.path)
            let model = SettingsModel(snapshot: true, languageDefaults: defaults, preferences: defaults)
            model.setHistoryOption(.showHomeFavorites, false)
            let recent = try XCTUnwrap(c.idle.idleData?.files.first)
            XCTAssertFalse(recent.isFavorite)
            try Data("replacement".utf8).write(to: file, options: .atomic)
            c.idle.onOpenFile?(recent, false)
            XCTAssertEqual(c.footer.text, L10n.text("file.unavailable"))
        }
    }

    func testClearRemovesOnlyActivityAndRejectsEarlierAppLaunchCompletions() throws {
        try isolated { defaults in
            let panel = SearchPanel(snapshot: true, preferences: defaults)
            defer { panel.close() }
            let c = panel.searchController
            let model = SettingsModel(snapshot: true, languageDefaults: defaults, preferences: defaults)
            let saved = SavedSearch(query: "saved")
            let file = FileFavorite(sourceID: "startup", path: "/synthetic/kept")
            c.library.toggleFavorite(saved)
            c.fileFavorites.toggle(file)
            c.library.record(SavedSearch(query: "old"))
            c.library.recordOpened(sourceID: "startup", path: "/synthetic/old")
            c.usage.record(query: "old", target: "file:startup|/synthetic/old")
            c.refreshIdleHome()
            var complete: ((Bool) -> Void)?
            c.launchApplication = { _, done in complete = done }
            c.hidePanel = {}
            c.searchField.text = "late"
            c.quickResults.show([.application(.init(path: "/synthetic/Late.app", name: "Late", bundleID: "demo.late"))], selection: 0)
            let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            XCTAssertTrue(c.handleKey(enter))
            model.clearAllHistory()
            try XCTUnwrap(complete)(true)
            XCTAssertTrue(c.library.history.isEmpty && c.library.recentFiles.isEmpty && c.usage.entries.isEmpty)
            XCTAssertEqual(c.idle.idleData?.recentSearches, [])
            XCTAssertEqual(c.idle.idleData?.files.map(\.path), [file.path])
            XCTAssertEqual(FileFavorites(defaults: defaults).files.map(\.path), [file.path])
            XCTAssertEqual(SearchLibrary(defaults: defaults).favorites, [saved])
            for key in ["search.history", "search.recentFiles", "search.usage"] { XCTAssertNil(defaults.object(forKey: key)) }
            XCTAssertTrue(c.handleKey(enter))
            model.setHistoryOption(.recordSearchHistory, false)
            model.setHistoryOption(.recordSearchHistory, true)
            try XCTUnwrap(complete)(true)
            XCTAssertTrue(c.library.history.isEmpty && c.usage.entries.isEmpty)
            c.library.record(SavedSearch(query: "new"))
            XCTAssertEqual(SearchLibrary(defaults: defaults).history.map(\.query), ["new"])
        }
    }

    func testClearWorksWithoutASearchWindowAndCannotReviveCachedRecords() throws {
        try isolated { defaults in
            let library = SearchLibrary(defaults: defaults), usage = SearchUsage(defaults: defaults)
            library.record(SavedSearch(query: "old"))
            library.recordOpened(sourceID: "startup", path: "/synthetic/old")
            usage.record(query: "old", target: "app:/synthetic/Old.app")
            let model = SettingsModel(snapshot: true, languageDefaults: defaults, preferences: defaults)
            model.clearAllHistory()
            XCTAssertTrue(SearchLibrary(defaults: defaults).history.isEmpty)
            XCTAssertTrue(SearchLibrary(defaults: defaults).recentFiles.isEmpty)
            XCTAssertTrue(SearchUsage(defaults: defaults).entries.isEmpty)
            library.record(SavedSearch(query: "new"))
            library.recordOpened(sourceID: "startup", path: "/synthetic/new")
            usage.record(query: "new", target: "app:/synthetic/New.app")
            XCTAssertEqual(SearchLibrary(defaults: defaults).history.map(\.query), ["new"])
            XCTAssertEqual(SearchLibrary(defaults: defaults).recentFiles.map(\.name), ["new"])
            XCTAssertEqual(SearchUsage(defaults: defaults).entries.map(\.query), ["new"])
        }
    }
}
