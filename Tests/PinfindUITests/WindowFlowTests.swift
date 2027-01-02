import AppKit
import XCTest
@testable import PinfindApp

final class WindowFlowTests: XCTestCase {
    private func fixture(_ run: (SearchPanel, UserDefaults) throws -> Void) rethrows {
        _ = NSApplication.shared
        let suite = "PinfindWindowFlow-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let panel = SearchPanel(snapshot: true, preferences: defaults, activating: true)
        defer {
            panel.searchController.auxiliaryWindows.suspend()
            panel.close(); defaults.removePersistentDomain(forName: suite)
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        try run(panel, defaults)
    }
    private func drain() { RunLoop.main.run(until: Date().addingTimeInterval(0.06)) }
    func testCollectionCloseReturnsToSearchAndDoesNotResurrectEarlierTool() throws {
        try fixture { panel, _ in
            let c = panel.searchController
            c.searchField.text = "Studio"
            panel.makeKeyAndOrderFront(nil)
            c.showCollection()
            let collection = try XCTUnwrap(c.auxiliaryWindows.active)
            XCTAssertTrue(collection.isVisible); XCTAssertTrue(collection.canBecomeKey)
            XCTAssertFalse(panel.isVisible)
            // Opening search again hides the collection without deleting its data.
            panel.restoreFromAuxiliary()
            XCTAssertFalse(collection.isVisible); XCTAssertNil(c.auxiliaryWindows.active)
            let preview = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 160), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            preview.isReleasedWhenClosed = false
            c.auxiliaryWindows.present(preview, from: panel)
            preview.close(); drain()
            XCTAssertTrue(panel.isVisible); XCTAssertFalse(collection.isVisible)
            XCTAssertEqual(c.searchField.text, "Studio")
            c.showCollection(); XCTAssertTrue(c.auxiliaryWindows.active === collection)
            collection.close(); drain()
            XCTAssertTrue(panel.isVisible); XCTAssertTrue(panel.canBecomeKey)
        }
    }
    func testReplacingOrLeavingPreviewCancelsItsPendingReturn() {
        _ = NSApplication.shared
        let flow = AuxiliaryWindows()
        var returns = 0; flow.onReturn = { returns += 1 }
        let one = NSWindow(), two = NSWindow()
        one.isReleasedWhenClosed = false; two.isReleasedWhenClosed = false
        defer { flow.suspend(); one.close(); two.close() }
        flow.present(one, from: nil); one.close()
        flow.present(two, from: nil); drain()
        XCTAssertEqual(returns, 0); XCTAssertTrue(two.isVisible)
        two.close(); flow.suspend(); drain()
        XCTAssertEqual(returns, 0)
    }
    func testPaletteAndNativeMenusKeepBackgroundHoverSuspendedUntilBothClose() {
        fixture { panel, _ in
            let c = panel.searchController, menu = NSMenu()
            c.actionPalette.show([SearchAction(id: "noop", title: "Action", run: {})], title: "File")
            XCTAssertTrue(c.results.menuTracking)
            c.menuWillOpen(menu)
            c.actionPalette.isHidden = true
            XCTAssertTrue(c.results.menuTracking)
            c.menuDidClose(menu); drain()
            XCTAssertFalse(c.results.menuTracking)
            c.actionPalette.show([], title: "Tools")
            XCTAssertTrue(c.results.menuTracking)
            c.dismissActions(outside: NSPoint(x: 0, y: 0))
            XCTAssertTrue(c.actionPalette.isHidden); XCTAssertFalse(c.results.menuTracking)
        }
    }
    func testEveryAppMenuBranchHasAnIconInBothLanguages() {
        fixture { panel, _ in
            func check(_ menu: NSMenu) {
                for item in menu.items where !item.isSeparatorItem {
                    XCTAssertNotNil(item.image, item.title)
                    XCTAssertEqual(item.image?.size, NSSize(width: 14, height: 14), item.title)
                    if let submenu = item.submenu { check(submenu) }
                }
            }
            for chinese in [true, false] {
                L10n.snapshotChinese = chinese
                defer { L10n.snapshotChinese = nil }
                let c = panel.searchController
                for menu in [c.makeMoreMenu(), c.makeRefinementMenu(), c.contextMenu(), c.makeMatchMenu()] {
                    MenuIcons.decorate(menu); check(menu)
                }
                let edit = NSMenu()
                for action in ["undo:", "redo:", "cut:", "copy:", "paste:", "selectAll:"] {
                    edit.addItem(NSMenuItem(title: action, action: Selector(action), keyEquivalent: ""))
                }
                MenuIcons.decorate(edit); check(edit)
            }
        }
    }
    func testCollectionShortcutAndCopyAreScopedToTheirWindow() throws {
        try fixture { panel, _ in
            let c = panel.searchController
            let pasteboard = NSPasteboard.withUniqueName(); c.resultPasteboard = pasteboard
            defer { pasteboard.releaseGlobally() }
            c.workCollection.add(WorkFile(path: "/Example/Studio.png"))
            panel.makeKeyAndOrderFront(nil)
            let open = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
            XCTAssertTrue(c.handleKey(open))
            let collection = try XCTUnwrap(c.auxiliaryWindows.active)
            let copy = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: collection.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            XCTAssertFalse(panel.performKeyEquivalent(with: copy))
            XCTAssertTrue(collection.performKeyEquivalent(with: copy))
            XCTAssertTrue(pasteboard.string(forType: .string)?.contains("/Example/Studio.png") == true)
            collection.close(); drain()
            let priorClipboard = pasteboard.string(forType: .string)
            c.filters.selectConversations()
            let collect = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
            XCTAssertTrue(c.handleKey(collect))
            XCTAssertEqual(c.workCollection.value.count, 1)
            XCTAssertEqual(pasteboard.string(forType: .string), priorClipboard)
            XCTAssertNil(c.auxiliaryWindows.active)
        }
    }
    func testCompactStatusLayoutAndSnapshotsInBothLanguages() throws {
        _ = NSApplication.shared
        for chinese in [true, false] {
            L10n.snapshotChinese = chinese
            defer { L10n.snapshotChinese = nil }
            let status = StateView(.empty)
            status.frame = NSRect(x: 0, y: 0, width: 640, height: 350)
            status.appearance = NSAppearance(named: .darkAqua)
            status.configure(diagnostic: nil, hasNoAccess: true, assistance: .init(
                title: L10n.local("部分文件需要重试", "Some files need a retry"),
                message: L10n.local("已处理的内容仍可搜索。打开内容设置，查看并重试失败项目。", "Processed content is still searchable. Review and retry failed files in content settings."),
                actionTitle: L10n.local("查看内容设置…", "Content settings…"), canSearch: false, indexedFiles: 12))
            status.layoutSubtreeIfNeeded()
            XCTAssertTrue(status.bounds.contains(status.assistanceButton.frame))
            XCTAssertTrue(status.bounds.contains(status.grant.frame))
            XCTAssertFalse(status.grant.frame.intersects(status.assistanceButton.frame))
            var clicks = 0; status.onAssistance = { clicks += 1 }; status.assistanceButton.performClick(nil)
            XCTAssertEqual(clicks, 1)
            guard let directory = ProcessInfo.processInfo.environment["PINFIND_WORKFLOW_SNAPSHOTS"] else { continue }
            let window = NSWindow(contentRect: status.bounds, styleMask: [], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.appearance = status.appearance
            let surface = PanelSurface(snapshot: true); window.contentView = surface; surface.addSubview(status)
            surface.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(surface.bitmapImageRepForCachingDisplay(in: surface.bounds))
            window.appearance?.performAsCurrentDrawingAppearance { surface.cacheDisplay(in: surface.bounds, to: bitmap) }
            let url = URL(fileURLWithPath: directory); try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url.appendingPathComponent(chinese ? "status-zh.png" : "status-en.png"))
            window.close()
        }
    }
    func testPanelShowFloatsUpFromCenterAndHideShrinksToCenter() throws {
        try fixture { panel, _ in
            let layer = try XCTUnwrap(panel.contentView?.layer)

            // Verify centeredTransform directly regardless of anchorPoint or size.
            for anchor in [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.5)] {
                let probe = CALayer()
                probe.bounds = CGRect(x: 0, y: 0, width: 960, height: 650)
                probe.anchorPoint = anchor
                probe.position = CGPoint(x: anchor.x * 960, y: anchor.y * 650)
                probe.transform = SearchPanel.centeredTransform(for: probe, scale: Theme.Motion.panelInScale, verticalOffset: -Theme.Motion.panelInOffset)
                XCTAssertEqual(probe.frame.midX, 480, accuracy: 0.01)
                XCTAssertEqual(probe.frame.midY, 325 - Theme.Motion.panelInOffset, accuracy: 0.01)
                XCTAssertEqual(probe.frame.width, 960 * Theme.Motion.panelInScale, accuracy: 0.01)
                XCTAssertEqual(probe.frame.height, 650 * Theme.Motion.panelInScale, accuracy: 0.01)
                XCTAssertEqual(probe.frame.minX, 960 - probe.frame.maxX, accuracy: 0.01)
                XCTAssertGreaterThan(probe.frame.minY, 0)
            }

            // Exercise first show -> hide -> second cold show so AppKit resets anchorPoint to (0, 0).
            panel.show(source: .interaction)
            drain()
            panel.hide(source: .interaction)
            if !Theme.Motion.reduced {
                let expectedHide = SearchPanel.centeredTransform(for: layer, scale: Theme.Motion.panelOutScale)
                XCTAssertEqual(layer.transform.m11, expectedHide.m11, accuracy: 0.001)
                XCTAssertEqual(layer.transform.m41, expectedHide.m41, accuracy: 0.01)
                XCTAssertEqual(layer.transform.m42, expectedHide.m42, accuracy: 0.01)
                XCTAssertEqual(layer.frame.midX, layer.bounds.midX, accuracy: 0.01)
                XCTAssertEqual(layer.frame.midY, layer.bounds.midY, accuracy: 0.01)
            }
            let hideDeadline = Date().addingTimeInterval(1.0)
            while panel.isVisible && Date() < hideDeadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            XCTAssertFalse(panel.isVisible)
            XCTAssertTrue(CATransform3DIsIdentity(layer.transform))

            panel.show(source: .interaction)
            if !Theme.Motion.reduced {
                let animation = try XCTUnwrap(layer.animation(forKey: "transform") as? CASpringAnimation)
                let start = try XCTUnwrap((animation.fromValue as? NSValue)?.caTransform3DValue)
                let end = try XCTUnwrap((animation.toValue as? NSValue)?.caTransform3DValue)
                XCTAssertTrue(CATransform3DIsIdentity(end))
                XCTAssertTrue(CATransform3DIsIdentity(layer.transform))

                // Apply the recorded start transform to an identical probe layer to verify true visual geometry.
                let probe = CALayer()
                probe.bounds = layer.bounds
                probe.anchorPoint = layer.anchorPoint
                probe.position = layer.position
                probe.transform = start
                let expectedLift = min(Theme.Motion.panelInOffset, (1 - Theme.Motion.panelInScale) * layer.bounds.height / 2)
                XCTAssertEqual(probe.frame.width, layer.bounds.width * Theme.Motion.panelInScale, accuracy: 0.01)
                XCTAssertEqual(probe.frame.height, layer.bounds.height * Theme.Motion.panelInScale, accuracy: 0.01)
                XCTAssertEqual(probe.frame.midX, layer.bounds.midX, accuracy: 0.01)
                XCTAssertEqual(probe.frame.midY, layer.bounds.midY - expectedLift, accuracy: 0.01)
                XCTAssertEqual(probe.frame.minX, layer.bounds.width - probe.frame.maxX, accuracy: 0.01)
                XCTAssertGreaterThanOrEqual(probe.frame.minY, -0.01)

                // Restoring from an auxiliary window must cancel any in-flight transform animation.
                panel.restoreFromAuxiliary()
                XCTAssertNil(layer.animation(forKey: "transform"))
                XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
            }
            panel.restoreFromAuxiliary()
            panel.orderOut(nil)
        }
    }
}
