import AppKit
import XCTest
@testable import PinfindApp
@testable import PinfindCore

final class SearchWorkspaceTests: XCTestCase {
    func testCombinedFooterKeepsPartialSortInformationInBothLanguages() throws {
        _ = NSApplication.shared
        defer { L10n.snapshotChinese = nil }
        let names = ["", "report-a.pdf", "report-b.pdf", "notes.txt"]
        var b = ScanBuffer()
        b.ids = [0,1,2,3]; b.parents = [0,0,0,0]; b.sizes = [0,20,10,30]; b.mtimes = [0,20,10,30]
        b.flags = [1,128,128,128]; b.depths = [0,1,1,1]; b.kinds = [1,3,3,3]
        b.nameLens = names.map { UInt32($0.utf8.count) }; b.nameBytes = Array(names.joined().utf8)
        let store = IndexStore(scan: ScanOutput(buffers: [b], count: 4, homeIndex: .max, elapsed: 0, finishedAt: 0), config: IndexConfig(rootPath: "/PinfindDemo"))
        let result = SearchResult(store: store, query: .parse("report"), options: .init(), items: [1, 2], total: 2, sortedCount: 1, elapsedMs: 1, scores: [500])
        let hits = [SupplementaryHit(sourceID: "startup", entryID: 3, detail: "report")]
        for chinese in [true, false] {
            L10n.snapshotChinese = chinese
            let c = SearchViewController(snapshot: true)
            try c.prepareSnapshot(state: "results", query: "report", options: .init(), store: store, selection: 0)
            c.present(SearchPresentation(result).supplement(hits, options: .init()))
            XCTAssertTrue(c.footer.text.contains(chinese ? "含内容匹配" : "content matches"))
            XCTAssertTrue(c.footer.text.contains(chinese ? "前 1 项已排序" : "first 1 sorted"))
        }
    }
    func testSavedSearchRestoresScopeTypeModeSortAndBoundsHistory() throws {
        let suite = "PinfindLibraryTest-" + UUID().uuidString, defaults: UserDefaults
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let library = SearchLibrary(defaults: defaults)
        let value = SavedSearch(query: "合同", mode: .contents, folder: "/Volumes/Archive/项目", kind: 3, sort: "modified", ascending: true)
        library.toggleFavorite(value); library.record(value); library.record(value)
        let restored = SearchLibrary(defaults: defaults)
        XCTAssertEqual(restored.favorites, [value]); XCTAssertEqual(restored.history, [value])
        XCTAssertEqual(restored.favorites.first?.options.kind, 3); XCTAssertEqual(restored.favorites.first?.options.sort, .modified)
        for i in 0..<25 { restored.record(SavedSearch(query: "query-\(i)")) }
        XCTAssertEqual(restored.history.count, 20)
        restored.clearHistory(); restored.toggleFavorite(value)
        XCTAssertTrue(SearchLibrary(defaults: defaults).history.isEmpty); XCTAssertTrue(SearchLibrary(defaults: defaults).favorites.isEmpty)
    }
    func testDepthSurvivesHistoryReloadAlongsideLegacyScopes() throws {
        let suite = "PinfindDepth-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = SavedSearch(query: "report", folder: "/work")
        defaults.set(try JSONEncoder().encode([legacy]), forKey: "search.history")
        let library = SearchLibrary(defaults: defaults)
        var direct = legacy, recursive = legacy
        direct.includeSubfolders = false; recursive.includeSubfolders = true
        library.record(direct); library.record(recursive)
        XCTAssertEqual(SearchLibrary(defaults: defaults).history, [recursive, direct, legacy])
    }
    func testCSVPreservesCommasQuotesUnicodeAndPreventsFormulas() {
        let csv = SearchExport.csv([["name", "path"], ["项目, \"A\".txt", "/tmp/a\nb"], ["=HYPERLINK(\"bad\")", "safe"]])
        XCTAssertTrue(csv.hasPrefix("\u{feff}\"name\",\"path\"\r\n"))
        XCTAssertTrue(csv.contains("\"项目, \"\"A\"\".txt\""))
        XCTAssertTrue(csv.contains("\"'=HYPERLINK("))
        XCTAssertEqual(SearchExport.cell(" @bad"), "\"' @bad\"")
    }
    func testFolderScopeUsesLiteralBoundariesAndSurvivesSpecialCharacters() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PinfindScope-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("项目 [1] \"A\"")
        for path in [folder, root.appendingPathComponent(folder.lastPathComponent + "-other")] {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            try "test".write(to: path.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        }
        let config = IndexConfig(rootPath: root.path), scan = try XCTUnwrap(Scanner(config: IndexConfig(rootPath: root.path), threads: 1).run())
        let store = IndexStore(scan: scan, config: config)
        let found = try XCTUnwrap(Searcher.search(Query.parse("report").scoped(to: folder.path), in: store))
        XCTAssertEqual(found.total, 1)
        XCTAssertEqual(store.path(try XCTUnwrap(found.items.first)), folder.appendingPathComponent("report.txt").path)
    }
    func testContentOnlyPresentationDoesNotIncludeFilenameMatches() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PinfindMode-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for file in ["invoice.txt", "memo.txt"] { try "test".write(to: root.appendingPathComponent(file), atomically: true, encoding: .utf8) }
        let config = IndexConfig(rootPath: root.path), store = IndexStore(scan: try XCTUnwrap(Scanner(config: IndexConfig(rootPath: root.path), threads: 1).run()), config: config)
        store.write { store.buildHash() }
        let found = try XCTUnwrap(Searcher.search(Query.parse("invoice"), in: store))
        let memo = try XCTUnwrap(store.read { store.resolve(path: root.appendingPathComponent("memo.txt").path) })
        let hits = [SupplementaryHit(sourceID: "startup", entryID: memo, detail: "invoice in contents")]
        XCTAssertEqual(SearchPresentation(found).supplement(hits, options: .init()).count, 2)
        let only = SearchPresentation(found).supplement(hits, options: .init(), only: true)
        XCTAssertEqual(only.count, 1); XCTAssertEqual(only.row(0)?.id, memo)
        XCTAssertEqual(SearchPresentation(found).supplement([], options: .init(), only: true).count, 0)
    }
    func testTextPreviewIsResizableAndContainsCachedText() throws {
        _ = NSApplication.shared
        let controller = ContentPreviewWindow(preview: ExtractedTextPreview(path: "/Volumes/Archive/合同.txt", text: "缓存中的合同全文 preview739", note: "", isOnline: false), query: "合同")
        let window = try XCTUnwrap(controller.window); window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(window.contentView is PanelSurface)
        XCTAssertNil(window.appearance)
        func texts(_ view: NSView) -> [NSTextView] { (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(texts) }
        let text = try XCTUnwrap(texts(try XCTUnwrap(window.contentView)).first)
        XCTAssertEqual(text.string, "缓存中的合同全文 preview739"); XCTAssertFalse(text.isEditable)
        XCTAssertGreaterThan(text.frame.width, 100); XCTAssertTrue(window.styleMask.contains(.resizable))
        window.close()
    }
    func testLongPreviewStartsAtMatchAndNavigatesOriginalLines() throws {
        _ = NSApplication.shared
        let body = String(repeating: "long line\r\n", count: 21_000) + "甲合\r\n同\n" + String(repeating: "段", count: 700) + "乙合同"
        let controller = ContentPreviewWindow(preview: .init(path: "/test.md", text: body, note: "", isOnline: false), query: "合同")
        defer { controller.close() }
        func flatten(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(flatten) }
        let views = flatten(try XCTUnwrap(controller.window?.contentView))
        let text = try XCTUnwrap(views.compactMap { $0 as? NSTextView }.first { !$0.isEditable })
        let buttons = views.compactMap { $0 as? NSButton }
        let fold = try XCTUnwrap(buttons.first { $0.title == L10n.text("workspace.foldMatches") })
        let end = Date().addingTimeInterval(3)
        while controller.matches.count < 2 && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(controller.matches.count, 2)
        XCTAssertEqual(fold.state, .on); XCTAssertLessThan(text.string.utf16.count, 600)
        XCTAssertTrue(text.string.contains("甲合\r\n同"))
        try XCTUnwrap(buttons.first { $0.title == "↓" }).performClick(nil)
        XCTAssertEqual(controller.position, 1); XCTAssertTrue(text.string.hasSuffix("乙合同"))
        XCTAssertTrue(views.compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("21003") })
        fold.performClick(nil)
        XCTAssertEqual(text.string.utf16.count, body.utf16.count)
        XCTAssertEqual(text.selectedRange().location, body.utf16.count - 2)
    }
}
