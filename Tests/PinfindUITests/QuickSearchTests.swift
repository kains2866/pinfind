import AppKit
import XCTest
import PinfindCore
@testable import PinfindApp

final class QuickSearchTests: XCTestCase {
    private let safari = LauncherApplication(path: "/Applications/Safari.app", name: "Safari", bundleID: "com.apple.Safari", aliases: ["浏览器"])
    private func controller() -> SearchViewController {
        _ = NSApplication.shared
        let suite = "PinfindQuickTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let c = SearchViewController(snapshot: true, preferences: defaults); _ = c.view
        c.applicationCatalog.replace([safari])
        return c
    }
    private func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }
    func testArithmeticPrecedenceFunctionsAndFormatting() {
        for (input, expected) in [("128*3", "384"), ("(12+8)*3", "60"), ("2^3^2", "512"), ("-2^2", "-4"), ("2^-2", "0.25"), ("0.1+0.2", "0.3"), ("200*15%", "30"), ("15% of 85", "12.75"), ("sqrt(144)", "12"), ("√144", "12"), ("sin(pi/2)", "1"), ("log(1000)", "3"), ("1e3/4", "250"), ("=42", "42"), ("1−2", "-1")] {
            XCTAssertEqual(QuickCalculator.evaluate(input)?.value, expected, input)
        }
    }
    func testUnitsAndDimensions() {
        for (input, output) in [("10 cm to in", "3.93700787402 in"), ("32F to C", "0 °C"), ("100摄氏度转华氏度", "212 °F"), ("2公斤转斤", "4 斤"), ("2 h in min", "120 min"), ("1 GiB to MB", "1073.741824 MB"), ("1GB to MB", "1000 MB")] {
            XCTAssertEqual(QuickCalculator.evaluate(input)?.output, output, input)
        }
        XCTAssertEqual(QuickCalculator.evaluate("1 kg to m")?.errorKey, "quick.unitMismatch")
        XCTAssertEqual(QuickCalculator.evaluate("-274C to K")?.errorKey, "quick.domain")
        XCTAssertEqual(QuickCalculator.evaluate("1e-12 mm to m")?.output, "1e-15 m")
    }
    func testInvalidMathAndFileQueriesStaySafe() {
        XCTAssertEqual(QuickCalculator.evaluate("1/0")?.errorKey, "quick.divideZero")
        XCTAssertEqual(QuickCalculator.evaluate("sqrt(-1)")?.errorKey, "quick.domain")
        XCTAssertEqual(QuickCalculator.evaluate("10^1000")?.errorKey, "quick.domain")
        XCTAssertEqual(QuickCalculator.evaluate("=1+")?.errorKey, "quick.incomplete")
        for query in ["", "42", "2026-10-14", "2026/10/14", "readme.md", "*.jpg", "ext:png", "/Users/test", "1+", "Math.sqrt(4)", "sin", "C++", "1;exit", "pi.txt", String(repeating: "(", count: 1000)] {
            XCTAssertNil(QuickCalculator.evaluate(query), query)
        }
        XCTAssertNil(QuickCalculator.evaluate(String(repeating: "(", count: 100) + "1" + String(repeating: ")", count: 100)))
    }
    func testApplicationNamesAliasesPinyinRankingAndNoQueryIO() {
        let catalog = ApplicationCatalog()
        catalog.replace([.init(path: "/Applications/Safari Technology Preview.app", name: "Safari Technology Preview", bundleID: "preview"), safari])
        XCTAssertEqual(catalog.matches("Safari").first, safari)
        XCTAssertEqual(catalog.matches("SAF").count, 2)
        XCTAssertEqual(catalog.matches("浏览器").first, safari)
        XCTAssertEqual(catalog.matches("liulanqi").first, safari)
        XCTAssertEqual(catalog.matches("llq").first, safari)
        XCTAssertTrue(catalog.matches("*.app").isEmpty)
        XCTAssertEqual(catalog.matches("Safari.app").first, safari)
        XCTAssertTrue(catalog.matches("").isEmpty)
    }
    func testExplicitAppSuffixRequiresACompleteBundleName() {
        let c = controller()
        let xcode = LauncherApplication(path: "/Applications/Xcode.app", name: "Xcode", bundleID: "test.dev")
        c.applicationCatalog.replace([xcode])
        c.launchApplication = { _, _ in XCTFail("An explicit X.app query must not launch Xcode") }
        c.searchField.text = "X.app"; c.startSearch()
        XCTAssertTrue(c.quickResults.items.isEmpty)
        XCTAssertTrue(c.handleKey(key(36, "\r")))
        let x = LauncherApplication(path: "/Applications/X.app", name: "X", bundleID: "test.x")
        c.applicationCatalog.replace([xcode, x, safari])
        XCTAssertEqual(c.applicationCatalog.matches("x.APP"), [x])
        XCTAssertTrue(c.applicationCatalog.matches("llq.app").isEmpty)
        XCTAssertTrue(c.applicationCatalog.matches("X").contains(xcode))
    }
    func testOnlyVisibleLaunchersAreRemovedFromDiskResultsAcrossCatalogChanges() throws {
        let c = controller()
        let apps = ["Chrome", "Ego", "Other", "Work"].map { (browser: String) in
            LauncherApplication(path: "/Applications/\(browser)/X.app", name: "X", bundleID: "test.\(browser)", browser: browser)
        }
        let disk = ApplicationIndex(apps)
        c.additionalSources = { [.init(id: "startup", displayName: "", isOnline: true, store: disk.store)] }
        func check(_ expected: [LauncherApplication], file: StaticString = #filePath, line: UInt = #line) throws {
            let deadline = Date().addingTimeInterval(2)
            while c.searchInFlight && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
            XCTAssertFalse(c.searchInFlight, file: file, line: line)
            let result = try XCTUnwrap(c.results.result)
            let paths = (0..<result.count).compactMap { c.results.item(at: $0)?.path }
            XCTAssertEqual(c.quickResults.items, expected.map(QuickResult.application), file: file, line: line)
            XCTAssertEqual(Set(paths), Set(apps.map(\.path)).subtracting(expected.map(\.path)), file: file, line: line)
            XCTAssertEqual(result.total, apps.count - expected.count, file: file, line: line)
            XCTAssertEqual(result.sortedCount, result.count, file: file, line: line)
        }
        c.applicationCatalog.replace(apps)
        c.filters.select(2); c.searchField.text = "X"; c.startSearch()
        try check(Array(apps.prefix(3)))
        XCTAssertTrue(c.handleKey(key(119, "\u{f72b}")))
        XCTAssertEqual(c.results.selectedItem?.path, apps.last?.path)
        c.applicationCatalog.replace([]); try check([])
        XCTAssertEqual(c.results.selectedItem?.path, apps.last?.path)
        c.applicationCatalog.replace(Array(apps.prefix(2))); try check(Array(apps.prefix(2)))
        XCTAssertEqual(c.results.selectedItem?.path, apps.last?.path)
        c.enterFolder("/Applications/Chrome")
        let deadline = Date().addingTimeInterval(2)
        while c.searchInFlight && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertTrue(c.quickResults.items.isEmpty); XCTAssertEqual(c.results.selectedItem?.path, apps.first?.path)
    }
    func testGridArrowsDoNotSelectAFileBehindTheActiveLauncher() throws {
        let c = controller()
        let preview = LauncherApplication(path: "/Applications/Safari Preview.app", name: "Safari Preview", bundleID: "test.preview")
        let disk = ApplicationIndex([safari, preview])
        c.setGridMode(true)
        try c.prepareSnapshot(state: "results", query: "Safari", options: .init(kind: 2), store: disk.store, selection: 0)
        XCTAssertEqual(c.results.result?.count, 1)
        XCTAssertEqual(c.results.item(at: 0)?.path, preview.path)
        XCTAssertTrue(c.handleKey(key(125, "\u{f701}")))
        XCTAssertTrue(c.handleKey(key(126, "\u{f700}")))
        XCTAssertEqual(c.quickResults.selectedIndex, 0)
        _ = c.handleKey(key(124, "\u{f703}"))
        XCTAssertNil(c.results.selectedItem); XCTAssertTrue(c.results.grid.collection.selectionIndexPaths.isEmpty)
    }
    func testInstalledApplicationNamesSearchAliasesAndRestoreFromFavorites() throws {
        let c = controller()
        let idle = try XCTUnwrap(c.view.subviews.compactMap { $0 as? StateView }.first { $0.state == .idle })
        try XCTUnwrap(idle.subviews.compactMap { $0 as? NSButton }.first { $0.tag == 3 }).performClick(nil)
        c.filters.options.sort = .name; c.filters.options.ascending = true
        c.searchField.text = "浏览器"; c.searchField.onChange?()
        func checkSafari() {
            let end = Date().addingTimeInterval(2)
            while (c.results.result == nil || c.results.actionsSuspended) && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            XCTAssertEqual(c.results.selectedItem?.path, safari.path)
            XCTAssertTrue(c.quickResults.items.isEmpty)
        }
        checkSafari()
        XCTAssertTrue(c.handleKey(key(2, "d", [.command, .shift])))
        c.enterFolder("/Applications")
        let menu = c.makeSearchLibraryMenu()
        let position = try XCTUnwrap(menu.items.firstIndex { ($0.representedObject as? SavedSearch)?.query == "浏览器" })
        menu.performActionForItem(at: position)
        checkSafari()
        XCTAssertTrue(c.contextBar.depth.isHidden); XCTAssertFalse(c.browsingFolder)
    }
    func testInstalledApplicationsSortByContentsWithoutFollowingSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let apps = try ["Alpha", "Beta"].enumerated().map { i, name in
            let bundle = root.appendingPathComponent(name + ".app")
            let resources = bundle.appendingPathComponent("Contents/Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            try Data(repeating: 1, count: i == 0 ? 512 : 256_000).write(to: resources.appendingPathComponent("file"))
            try Data([1, 2]).write(to: bundle.appendingPathComponent(".hidden"))
            return LauncherApplication(path: bundle.path, name: name, bundleID: "test." + name)
        }
        try FileManager.default.createSymbolicLink(atPath: apps[0].path + "/alias", withDestinationPath: apps[1].path)
        let index = ApplicationIndex(apps)
        func sizes(_ text: String, ascending: Bool = false) throws -> [UInt64] {
            let options = SearchOptions(sort: .size, ascending: ascending, kind: 2)
            let result = try XCTUnwrap(index.search(.parse(text), options: options, cancelled: { false }))
            return result.items.map { index.store.size($0) }
        }
        XCTAssertNil(index.search(.parse("*"), options: .init(sort: .size, kind: 2), cancelled: { true }))
        XCTAssertEqual(try sizes("*"), [256_002, 514])
        XCTAssertEqual(try sizes("a", ascending: true), [514, 256_002])
        XCTAssertEqual(try sizes("*.app"), [256_002, 514])
        let filtered = try XCTUnwrap(ApplicationIndex(apps).search(.parse("size:>1kb"), options: .init(kind: 2), cancelled: { false }))
        XCTAssertEqual(filtered.total, 1)
    }
    func testInstalledApplicationSearchRespectsPinyinPreference() throws {
        let c = controller()
        let index = try XCTUnwrap(c.applicationCatalog.index)
        for enabled in [true, false] {
            c.filters.options.pinyin = enabled
            for query in ["浏览器", "llq", "liulanqi"] {
                let expected = enabled || query == "浏览器" ? 1 : 0
                let result = try XCTUnwrap(index.search(.parse(query), options: SearchOptions(kind: 2, pinyin: enabled), cancelled: { false }))
                XCTAssertEqual(result.total, expected, query)
                c.searchField.text = query; c.startSearch()
                XCTAssertEqual(c.quickResults.items.count, expected, query)
            }
        }
    }
    func testBrowserTitleArrivesAfterFileResultsAndScopeUsesContainingFolder() throws {
        let c = controller()
        let folder = "/Users/demo/Applications/ego (lite) Apps.localized"
        let app = LauncherApplication(path: folder + "/X.app", name: "X", bundleID: "test.x", browser: "Ego")
        let store = ApplicationIndex([app]).store
        c.view.setFrameSize(Theme.panelSize)
        c.present(try XCTUnwrap(Searcher.search(.parse("X.app"), in: store)))
        c.view.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(c.results.subviews.compactMap { $0 as? ResultScrollView }.first)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        func rowTitle() throws -> String? {
            let cell = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ResultCell)
            return cell.displayedResult?.displayName
        }
        XCTAssertEqual(try rowTitle(), "X.app")
        c.applicationCatalog.replace([app]); c.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(try rowTitle(), "X · Ego")
        let menu = c.makeScopeMenu()
        let item = try XCTUnwrap(menu.items.first { $0.title == L10n.local("选中结果所在文件夹", "Folder of Selected Result") })
        XCTAssertEqual(item.representedObject as? String, folder)
    }
    func testAppDiscoveryStopsAtBundlesAndSkipsBackgroundOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func bundle(_ relative: String, background: Bool = false, menu: Bool = false) throws {
            let app = root.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
            let plist: [String: Any] = ["CFBundlePackageType": "APPL", "CFBundleName": "Browser", "CFBundleIdentifier": relative, "CFBundleExecutable": "run", "LSBackgroundOnly": background, "LSUIElement": menu]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
            let executable = app.appendingPathComponent("Contents/MacOS/run")
            try Data().write(to: executable); try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        }
        try bundle("Real.app"); try bundle("Real.app/Contents/Helpers/Hidden.app"); try bundle("Daemon.app", background: true)
        try bundle("Folder/Menu.app", menu: true)
        let resources = root.appendingPathComponent("Real.app/Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["zh_CN": ["CFBundleDisplayName": "浏览器"]], format: .binary, options: 0).write(to: resources.appendingPathComponent("InfoPlist.loctable"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Alias.app"), withDestinationURL: root.appendingPathComponent("Real.app"))
        let apps = ApplicationCatalog.discover(roots: [root])
        XCTAssertEqual(apps.count, 2)
        XCTAssertTrue(apps.contains { $0.path.hasSuffix("Menu.app") })
        XCTAssertEqual(apps.filter { $0.searchNames.contains("浏览器") }.count, 1)
        XCTAssertTrue(apps.contains { $0.searchNames.contains("liulanqi") })
    }
    func testHomeApplicationsListsBrowserAppsOnceAndOpensTheSelectedBundle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folders = ["Applications", "Users/demo/Applications", "System/Applications"].map { root.appendingPathComponent($0) }
        let chrome = folders[1].appendingPathComponent("Chrome Apps.localized/X.app")
        let ego = folders[1].appendingPathComponent("ego (lite) Apps.localized/X.app")
        let paths = [folders[0].appendingPathComponent("Example.app"), chrome, ego, folders[2].appendingPathComponent("Notes.app")]
        for app in paths {
            let executable = app.appendingPathComponent("Contents/MacOS/run")
            try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: executable); try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            var info = ["CFBundlePackageType": "APPL", "CFBundleExecutable": "run", "CFBundleName": app.deletingPathExtension().lastPathComponent]
            if app == chrome || app == ego {
                info["CrBundleIdentifier"] = app == chrome ? "com.google.Chrome" : "com.citrolabs.ego.lite"
                info["CrAppModeShortcutID"] = "sample"
            }
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        }
        let c = controller()
        let apps = ApplicationCatalog.discover(roots: folders)
        // Directory enumeration can return /private/var for a fixture created in /var.
        let egoPath = try XCTUnwrap(apps.first { $0.path.hasSuffix("/ego (lite) Apps.localized/X.app") }).path
        let chromePath = try XCTUnwrap(apps.first { $0.path.hasSuffix("/Chrome Apps.localized/X.app") }).path
        c.applicationCatalog.replace(apps)
        c.searchField.text = "x"; c.startSearch()
        XCTAssertEqual(c.quickResults.items.prefix(2).map(\.title), ["X · Chrome", "X · Ego"])
        c.searchField.clear.performClick(nil)
        let idle = try XCTUnwrap(c.view.subviews.compactMap { $0 as? StateView }.first { $0.state == .idle })
        let button = try XCTUnwrap(idle.subviews.compactMap { $0 as? NSButton }.first { $0.tag == 3 })
        button.performClick(nil)
        XCTAssertNil(c.toolsBar.folder); XCTAssertFalse(c.browsingFolder)
        XCTAssertTrue(c.toolsBar.scope.active); XCTAssertEqual(c.toolsBar.scope.title, L10n.installedApps)
        XCTAssertEqual(c.filters.options.kind, 2)
        func rows(_ count: Int) throws -> [ResultItem] {
            let end = Date().addingTimeInterval(2)
            while (c.results.result?.count != count || c.results.actionsSuspended) && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            XCTAssertEqual(c.results.result?.count, count); XCTAssertTrue(c.quickResults.items.isEmpty)
            return try (0..<count).map { try XCTUnwrap(c.results.item(at: $0)) }
        }
        let all = try rows(4)
        XCTAssertEqual(Set(all.map(\.path)), Set(apps.map(\.path)))
        for query in ["X", "x", "X.app"] {
            c.searchField.text = query; c.searchField.onChange?()
            let items = try rows(query == "X.app" ? 2 : 3)
            XCTAssertEqual(Set(items.prefix(2).map(\.path)), [egoPath, chromePath])
            XCTAssertEqual(Set(items.prefix(2).map(\.displayName)), ["X · Ego", "X · Chrome"])
        }
        c.navigateBack(); XCTAssertNil(c.filters.options.kind); XCTAssertTrue(c.searchField.text.isEmpty)
        c.navigateForward()
        let items = try rows(2)
        let selected = try XCTUnwrap(items.firstIndex { $0.path == egoPath })
        XCTAssertEqual(items[selected].name, "X.app")
        var opened: URL?
        c.openResource = { opened = $0; return true }
        c.results.select(selected); XCTAssertTrue(c.handleKey(key(36, "\r")))
        let deadline = Date().addingTimeInterval(1)
        while opened == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(opened?.path, egoPath)
        c.applicationCatalog.replace(apps.filter { $0.path != chromePath })
        XCTAssertEqual(try rows(1).first?.path, egoPath)
        c.filters.select(0); c.searchField.text = "X"; c.startSearch()
        XCTAssertFalse(c.toolsBar.scope.active)
        XCTAssertEqual(c.quickResults.items.first?.title, "X · Ego")
        c.enterFolder("/Applications"); c.searchField.text = "X"; c.startSearch()
        XCTAssertEqual(c.toolsBar.folder, "/Applications"); XCTAssertTrue(c.quickResults.items.isEmpty)
    }
    func testAllLocationsExitsDirectoryBrowsingAndRestoresLaunchers() throws {
        let c = controller()
        c.enterFolder("/Applications"); c.filters.select(2)
        c.searchField.text = "Safari"; c.searchField.onChange?()
        XCTAssertTrue(c.browsingFolder); XCTAssertTrue(c.quickResults.items.isEmpty)
        XCTAssertFalse(c.contextBar.depth.isHidden)
        let menu = c.makeScopeMenu()
        XCTAssertEqual(c.toolsBar.folder, "/Applications")
        menu.performActionForItem(at: 0)
        XCTAssertNil(c.toolsBar.folder); XCTAssertFalse(c.browsingFolder)
        XCTAssertTrue(c.contextBar.depth.isHidden); XCTAssertTrue(c.contextBar.up.isHidden)
        XCTAssertEqual(c.filters.options.kind, 2); XCTAssertEqual(c.searchField.text, "Safari")
        XCTAssertEqual(c.quickResults.items, [.application(safari)])
    }
    func testCalculatorWithoutFileIndexCopiesAndClears() throws {
        let c = controller(), pasteboard = NSPasteboard.withUniqueName(); c.resultPasteboard = pasteboard
        defer { pasteboard.releaseGlobally() }
        c.searchField.text = "128*3"; c.startSearch()
        XCTAssertEqual(c.quickResults.items.count, 1); XCTAssertEqual(c.quickResults.selectedIndex, 0)
        XCTAssertEqual(c.footer.context, .calculation); XCTAssertNil(c.results.result)
        XCTAssertTrue(c.handleKey(key(36, "\r")))
        XCTAssertEqual(pasteboard.string(forType: .string), "384")
        c.searchField.text = "1/0"; c.startSearch(); c.handleKey(key(36, "\r"))
        XCTAssertEqual(pasteboard.string(forType: .string), "384")
        c.searchField.clear.performClick(nil)
        XCTAssertTrue(c.quickResults.items.isEmpty); XCTAssertNil(c.quickResults.selectedIndex)
        XCTAssertEqual(c.footer.context, .files); XCTAssertFalse(c.footer.actionable)
        c.applicationCatalog.replace([safari]); c.panelWillShow()
        XCTAssertTrue(c.quickResults.items.isEmpty)
    }
    func testApplicationLaunchWithoutFileIndexAndFailure() {
        let c = controller(); var opened: URL?, hidden = false
        c.launchApplication = { url, completion in opened = url; completion(true) }
        c.hidePanel = { hidden = true }
        c.searchField.text = "saf"; c.startSearch()
        XCTAssertEqual(c.quickResults.items, [.application(safari)])
        c.handleKey(key(36, "\r")); XCTAssertEqual(opened?.path, safari.path); XCTAssertTrue(hidden)
        c.launchApplication = { _, completion in completion(false) }; hidden = false
        c.handleKey(key(36, "\r")); XCTAssertFalse(hidden); XCTAssertTrue(c.footer.warning)
        XCTAssertEqual(c.footer.text, L10n.text("quick.failed"))
    }
    func testLaunchIsSingleFlightAndOldCallbacksCannotChangeANewSearch() throws {
        let c = controller()
        var requests = [(Bool) -> Void](), hides = 0
        c.launchApplication = { _, done in requests.append(done) }
        c.hidePanel = { hides += 1 }
        c.searchField.text = "Safari"; c.startSearch()
        for _ in 0..<2 { XCTAssertTrue(c.handleKey(key(36, "\r"))) }
        XCTAssertEqual(requests.count, 1)
        c.searchField.text = "report"; c.startSearch()
        try XCTUnwrap(requests.first)(true)
        XCTAssertEqual(hides, 0)
        c.searchField.text = "Safari"; c.startSearch()
        XCTAssertTrue(c.handleKey(key(36, "\r")))
        c.panelWillHide(); c.panelWillShow()
        try XCTUnwrap(requests.last)(false)
        XCTAssertFalse(c.footer.warning)
        XCTAssertTrue(c.handleKey(key(36, "\r")))
        try XCTUnwrap(requests.last)(true)
        XCTAssertEqual(hides, 1)
    }
    func testCatalogRemovalInvalidatesPaletteAndDoesNotArmAnotherLauncher() throws {
        let c = controller()
        let preview = LauncherApplication(path: "/Applications/Safari Preview.app", name: "Safari Preview", bundleID: "test.preview")
        c.applicationCatalog.replace([safari, preview])
        c.searchField.text = "Safari"; c.startSearch()
        c.launchApplication = { _, _ in XCTFail("A stale action must not launch the replacement") }
        XCTAssertTrue(c.handleKey(key(40, "k", .command)))
        let open = try XCTUnwrap(c.actionPalette.actions.first { $0.id == "open" })
        c.applicationCatalog.replace([preview])
        XCTAssertTrue(c.actionPalette.isHidden); XCTAssertNil(c.quickResults.selectedIndex)
        c.startSearch(preserveSelection: true)
        XCTAssertTrue(c.handleKey(key(36, "\r")))
        XCTAssertTrue(c.handleKey(key(125, "\u{f701}")))
        XCTAssertEqual(c.quickResults.selectedIndex, 0)
        open.run()
    }
    func testQuickAnswersRespectContentScopeAndCategory() {
        let c = controller(); c.searchField.text = "128*3"
        c.toolsBar.mode = .contents; c.startSearch(); XCTAssertTrue(c.quickResults.items.isEmpty)
        c.toolsBar.mode = .combined; c.toolsBar.folder = "/Applications"; c.startSearch(); XCTAssertTrue(c.quickResults.items.isEmpty)
        c.toolsBar.folder = nil; c.filters.options.kind = 4; c.startSearch(); XCTAssertTrue(c.quickResults.items.isEmpty)
        c.filters.options.kind = nil; c.startSearch(); XCTAssertEqual(c.quickResults.items.count, 1)
        c.toolsBar.refinement = AssetRefinement(media: .landscape, tag: ""); c.startSearch(); XCTAssertTrue(c.quickResults.items.isEmpty)
    }
    func testQuickPanelLayoutInBothLanguagesAndThemes() {
        defer { L10n.snapshotChinese = nil }
        for chinese in [true, false] { for width: CGFloat in [720, 800, 900] { for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            L10n.snapshotChinese = chinese
            let c = controller(); c.view.frame = NSRect(x: 0, y: 0, width: width, height: 600); c.view.appearance = NSAppearance(named: appearance)
            for query in ["safari", "(12345+6789)*1000", "32F to C", "1/0"] {
                c.searchField.text = query; c.startSearch(); c.view.layoutSubtreeIfNeeded()
                XCTAssertLessThanOrEqual(c.quickResults.frame.maxY, c.footer.frame.minY)
                XCTAssertGreaterThanOrEqual(c.results.frame.minY, c.quickResults.frame.maxY)
                XCTAssertFalse(c.quickResults.isHidden)
                c.toggleSyntax(true); XCTAssertTrue(c.quickResults.isHidden)
                c.toggleSyntax(false); XCTAssertFalse(c.quickResults.isHidden)
            }
        } } }
    }
    func testKeyboardMovesBetweenAppsAndFilesAndClearRemovesBoth() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent("Safari-notes.txt"))
        let config = IndexConfig(rootPath: root.path)
        let store = IndexStore(scan: try XCTUnwrap(Scanner(config: config, threads: 1).run()), config: config)
        for grid in [false, true] {
            let c = controller(); c.setGridMode(grid)
            c.additionalSources = { [.init(id: "fixture", displayName: "", isOnline: true, store: store)] }
            c.searchField.text = "Safari"; c.startSearch()
            let deadline = Date().addingTimeInterval(2)
            while c.results.result == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
            XCTAssertEqual(c.results.result?.count, 1); XCTAssertNil(c.results.selectedItem)
            XCTAssertEqual(c.quickResults.selectedIndex, 0)
            c.handleKey(key(125, "\u{f701}"))
            XCTAssertNil(c.quickResults.selectedIndex); XCTAssertEqual(c.results.selectedItem?.name, "Safari-notes.txt")
            XCTAssertEqual(c.footer.context, .files)
            c.handleKey(key(126, "\u{f700}"))
            XCTAssertEqual(c.quickResults.selectedIndex, 0); XCTAssertNil(c.results.selectedItem)
            c.results.onPointerSelection?(); c.results.select(0)
            XCTAssertNil(c.quickResults.selectedIndex); XCTAssertNotNil(c.results.selectedItem)
            c.applicationCatalog.replace([safari])
            XCTAssertNil(c.quickResults.selectedIndex, "A catalog refresh must not steal a file selection")
            c.searchField.clear.performClick(nil); c.sourcesChanged()
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            XCTAssertNil(c.results.result); XCTAssertTrue(c.quickResults.items.isEmpty)
        }
    }
    func testQuickSearchPerformanceBudget() {
        let catalog = ApplicationCatalog()
        catalog.replace((0..<500).map { .init(path: "/Applications/Application\($0).app", name: "Application \($0)", bundleID: "test.\($0)") })
        var samples: [Double] = []
        for i in 0..<500 {
            let start = CFAbsoluteTimeGetCurrent()
            _ = catalog.matches("Application \(i)")
            _ = QuickCalculator.evaluate("(128+72)*15%")
            samples.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        samples.sort()
        print("PINFIND_QUICK_PERF cached_apps=500 samples=500 p95_ms=\(samples[475])")
        XCTAssertLessThan(samples[475], 10, "Cached application matching and calculation must fit the input frame budget")
    }
}
