import AppKit
import XCTest
import PinfindCore
@testable import PinfindApp

final class CompactNavigationTests: XCTestCase {
    override func setUp() { super.setUp(); _ = NSApplication.shared }

    private func controller() -> SearchViewController {
        let suite = "CompactNavigation-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let controller = SearchViewController(snapshot: true, preferences: defaults)
        controller.view.frame = NSRect(origin: .zero, size: Theme.panelSize)
        return controller
    }

    func testReturnActivatesFocusedButtonInsteadOfOpeningSearchResult() throws {
        let c = controller()
        let window = NSWindow(contentRect: c.view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentViewController = c
        defer { window.close() }
        c.searchField.text = "report"; c.view.layoutSubtreeIfNeeded()
        let button = c.searchField.clear
        XCTAssertTrue(window.makeFirstResponder(button))
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertFalse(c.handleKey(event))
        button.keyDown(with: event)
        XCTAssertTrue(c.searchField.text.isEmpty)
    }

    func testCategoryAndToolFramesShareOneRowInBothLanguages() {
        let old = L10n.snapshotChinese; defer { L10n.snapshotChinese = old }
        for chinese in [true, false] {
            L10n.snapshotChinese = chinese
            let c = controller(), tools = c.toolsBar
            for width: CGFloat in [960, 680, 720, 1200, 960] {
                c.view.setFrameSize(NSSize(width: width, height: 650))
                c.view.needsLayout = true; c.view.layoutSubtreeIfNeeded()
                XCTAssertEqual(c.filters.frame.minY, 56)
                XCTAssertEqual(c.filters.frame.height, 40)
                XCTAssertEqual(c.filters.frame.midY, tools.frame.midY)
                XCTAssertLessThanOrEqual(c.filters.frame.maxX, tools.frame.minX)
                XCTAssertEqual(c.results.frame.minY, 96)
                let visible = c.filters.subviews.compactMap { $0 as? ChromeButton }.filter { !$0.isHidden }
                let categories = visible.filter { $0 !== c.filters.moreButton }
                if chinese && width >= 960 {
                    XCTAssertEqual(categories.count, FilterBar.names.count)
                    XCTAssertTrue(c.filters.moreButton.isHidden)
                }
                if width == 680 { XCTAssertFalse(c.filters.moreButton.isHidden) }
                for category in categories {
                    XCTAssertNil(category.leadingSymbol)
                    XCTAssertGreaterThanOrEqual(category.frame.width, Theme.textWidth(category.title, font: category.font!) + 20)
                }
                let buttons: [ChromeButton] = [tools.scope, tools.refine, tools.match, c.filters.sortButton, tools.list, tools.grid, tools.more]
                for button in buttons {
                    XCTAssertTrue(button.superview === tools)
                    XCTAssertTrue(tools.bounds.contains(button.frame))
                    XCTAssertFalse(button.isHidden)
                    XCTAssertFalse((button.accessibilityLabel() ?? "").isEmpty)
                }
                let frames = (visible + buttons).map { $0.convert($0.bounds, to: c.view) }.sorted { $0.minX < $1.minX }
                for (left, right) in zip(frames, frames.dropFirst()) { XCTAssertLessThanOrEqual(left.maxX, right.minX) }
            }
        }
    }

    func testOverflowPreservesCategoryOrderAndConversationsRestoreTheToolbar() throws {
        let old = L10n.snapshotChinese; defer { L10n.snapshotChinese = old }
        L10n.snapshotChinese = false
        let c = controller(), bar = c.filters
        c.view.setFrameSize(NSSize(width: 680, height: 650))
        bar.showsConversations = true
        c.view.needsLayout = true; c.view.layoutSubtreeIfNeeded()
        let menu = bar.makeTypesMenu()
        XCTAssertEqual(menu.items.filter { !$0.isSeparatorItem }.count, FilterBar.names.count + 1)
        let archive = try XCTUnwrap(menu.items.firstIndex { $0.title == L10n.text("filter.archive") })
        menu.performActionForItem(at: archive); c.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.options.kind, 8)
        XCTAssertTrue(bar.subviews.compactMap { $0 as? ChromeButton }.contains { !$0.isHidden && $0.active && $0.title == L10n.text("filter.archive") })
        XCTAssertTrue(c.contextBar.isHidden)
        func pressTab(_ flags: NSEvent.ModifierFlags) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: 0, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
            if NSApp.isFullKeyboardAccessEnabled {
                XCTAssertFalse(c.handleKey(event))
                bar.cycle(flags.contains(.shift) ? -1 : 1)
            } else {
                XCTAssertTrue(c.handleKey(event))
            }
            c.view.layoutSubtreeIfNeeded()
        }
        try pressTab([])
        XCTAssertTrue(bar.aiSelected); XCTAssertFalse(bar.conversationsButton.isHidden)
        XCTAssertTrue(c.toolsBar.isHidden); XCTAssertTrue(c.contextBar.isHidden)
        XCTAssertEqual(bar.frame.width, c.view.bounds.width)
        try pressTab(.shift)
        XCTAssertFalse(c.toolsBar.isHidden); XCTAssertEqual(bar.options.kind, 8)
        XCTAssertLessThanOrEqual(bar.frame.maxX, c.toolsBar.frame.minX)
        bar.showsConversations = false
        XCTAssertFalse(bar.makeTypesMenu().items.contains { $0.title == L10n.text("topicsTitle") })
    }

    func testConditionOverflowRemovesTheCorrectItemWhenManualTypeIsHidden() throws {
        let bar = SearchContextBar(frame: NSRect(x: 0, y: 0, width: 680, height: 32))
        let tags = (1...8).map { ActiveSearchCondition(id: "tag-\($0)", title: "Long filter condition \($0)") }
        bar.update(text: nil, browsing: false, canBack: false, canForward: false, recursive: false,
                   conditions: [.init(id: "kind", title: "Archives")] + tags)
        bar.layoutSubtreeIfNeeded()
        let first = try XCTUnwrap(bar.chipButtons.firstIndex { $0.isHidden })
        let overflow = bar.makeOverflowMenu()
        XCTAssertEqual(overflow.items.compactMap { $0.identifier?.rawValue }, tags.dropFirst(first).map(\.id))
        var removed: String?
        bar.onRemove = { removed = $0 }
        overflow.performActionForItem(at: 0)
        XCTAssertEqual(removed, tags[first].id)
    }

    func testManualCategoryDoesNotDuplicateChipsOrLoseClearAll() throws {
        let c = controller()
        c.searchField.text = "sample-query"
        c.filters.select(8)
        XCTAssertTrue(c.contextBar.isHidden)
        XCTAssertEqual(c.contextBar.conditions.map(\.id), ["kind"])
        XCTAssertTrue(c.contextBar.chipButtons.isEmpty)
        let menu = c.makeRefinementMenu()
        let clear = try XCTUnwrap(menu.items.firstIndex { $0.title == L10n.text("tools.clearConditions") })
        menu.performActionForItem(at: clear)
        XCTAssertNil(c.filters.options.kind); XCTAssertEqual(c.searchField.text, "sample-query")
        c.toolsBar.refinement.tag = "Fixture"
        c.filters.select(8)
        XCTAssertFalse(c.contextBar.isHidden)
        XCTAssertEqual(c.contextBar.chipButtons.count, 1)
        try XCTUnwrap(c.contextBar.chipButtons.first).performClick(nil)
        XCTAssertTrue(c.toolsBar.refinement.tag.isEmpty); XCTAssertEqual(c.filters.options.kind, 8)
        XCTAssertTrue(c.contextBar.isHidden)
    }

    func testSortMenuReversesOnlyTheSelectedFieldAndPreservesType() {
        let bar = FilterBar(frame: NSRect(x: 0, y: 0, width: 720, height: 40))
        bar.select(8)
        let menu = bar.makeSortMenu()
        XCTAssertEqual(menu.items.count, 4)
        menu.performActionForItem(at: 1)
        XCTAssertEqual(bar.options.sort, .name); XCTAssertTrue(bar.options.ascending)
        let updated = bar.makeSortMenu()
        XCTAssertEqual(updated.items.filter { $0.state == .on }.map(\.tag), [1])
        updated.performActionForItem(at: 1)
        XCTAssertFalse(bar.options.ascending); XCTAssertEqual(bar.options.kind, 8)
        XCTAssertEqual(bar.sortButton.title, L10n.text("sort.name"))
    }
}
