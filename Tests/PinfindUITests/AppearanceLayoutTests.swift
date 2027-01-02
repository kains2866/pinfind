import AppKit
import XCTest
@testable import PinfindApp

final class AppearanceLayoutTests: XCTestCase {
    func testIdlePromptAndFolderShortcutsSitJustAboveCenter() throws {
        _ = NSApplication.shared
        let idle = StateView(.idle)
        let labels = idle.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }
        let title = try XCTUnwrap(labels.first { $0.stringValue == L10n.text("idle.title") })
        let body = try XCTUnwrap(labels.first { $0.stringValue == L10n.text("idle.body") })
        let buttons = idle.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }
        XCTAssertEqual(buttons.count, 4)
        for size in [NSSize(width: 960, height: 510), NSSize(width: 680, height: 478)] {
            idle.setFrameSize(size); idle.layoutSubtreeIfNeeded()
            let row = buttons.reduce(NSRect.null) { $0.union($1.frame) }
            XCTAssertEqual(title.frame.union(row).midY, idle.bounds.midY - 9)
            XCTAssertEqual(row.midX, idle.bounds.midX)
            XCTAssertEqual(body.frame.minY - title.frame.maxY, 10)
            XCTAssertEqual(row.minY - body.frame.maxY, 14)
        }
        var selected: [String] = []
        idle.onFolder = { selected.append(($0 as NSString).lastPathComponent) }
        idle.onApplications = { selected.append("Installed Apps") }
        for button in buttons { button.performClick(nil) }
        XCTAssertEqual(selected, ["Downloads", "Documents", "Desktop", "Installed Apps"])
    }
    func testCategoryTitleRenderedInkIsCentered() throws {
        _ = NSApplication.shared
        for title in ["全部", "文件夹", "应用", "文档", "图片", "视频", "音频", "代码", "压缩包", "All", "Folders", "Apps", "Documents", "Images", "Video", "Audio", "Code", "Archives"] {
            let view = FilterTitleView(frame: NSRect(x: 0, y: 0, width: 100, height: 34))
            view.font = .systemFont(ofSize: 13.5, weight: .medium); view.stringValue = title; view.textColor = .white
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 68, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
            context.cgContext.clear(CGRect(x: 0, y: 0, width: 200, height: 68))
            context.cgContext.scaleBy(x: 2, y: 2); view.draw(view.bounds)
            NSGraphicsContext.restoreGraphicsState()
            var minX = 200, maxX = -1, minY = 68, maxY = -1
            for y in 0..<68 { for x in 0..<200 where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.25 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            } }
            XCTAssertGreaterThan(maxX, minX, title)
            XCTAssertEqual(Double(minX + maxX + 1) / 2, 100, accuracy: 1, title)
            XCTAssertEqual(Double(minY + maxY + 1) / 2, 34, accuracy: 1, title)
        }
    }
    func testFooterHintsStayVisibleAndFitIdleResultsAndWarnings() {
        _ = NSApplication.shared; defer { L10n.snapshotChinese = nil }
        for chinese in [true, false] {
            L10n.snapshotChinese = chinese
            for width: CGFloat in [680, 720, 759, 760, 799, 800, 960, 1200] {
                let footer = FooterBar(frame: NSRect(x: 0, y: 0, width: width, height: Theme.footerHeight))
                for collectionCount in [0, 3, 100] {
                footer.collectionCount = collectionCount
                for actionable in [false, true] { for warning in [false, true] { for space in [false, true] {
                    footer.actionable = actionable; footer.warning = warning; footer.spacePreview = space
                    footer.text = String(repeating: "Long status / 提示文字 ", count: 10)
                    footer.layoutSubtreeIfNeeded(); footer.layout()
                    let hints = footer.subviews.filter { !($0 is NSTextField) && $0 !== footer.collectionButton }
                    XCTAssertEqual(hints.count, 5)
                    XCTAssertTrue(hints.last === footer.settings)
                    for hint in hints {
                        XCTAssertFalse(hint.isHidden)
                        XCTAssertGreaterThanOrEqual(hint.frame.minX, 22)
                        XCTAssertLessThanOrEqual(hint.frame.maxX, width - 18)
                        XCTAssertEqual(hint.frame.midY, footer.bounds.midY)
                    }
                    for pair in zip(hints, hints.dropFirst()) { XCTAssertLessThan(pair.0.frame.maxX, pair.1.frame.minX) }
                    let status = footer.subviews.compactMap { $0 as? NSTextField }.first!
                    XCTAssertGreaterThanOrEqual(status.frame.width, 100)
                    XCTAssertLessThanOrEqual(status.frame.maxX, hints[0].frame.minX)
                    XCTAssertEqual(status.toolTip, footer.text)
                    XCTAssertEqual(footer.collectionButton.isHidden, collectionCount == 0)
                    if collectionCount > 0 {
                        XCTAssertGreaterThan(footer.collectionButton.frame.width, 0)
                        XCTAssertLessThanOrEqual(footer.collectionButton.frame.maxX, status.frame.minX)
                        XCTAssertLessThan(footer.collectionButton.frame.maxX, hints[0].frame.minX)
                    }
                } } }
                }
            }
        }
    }
    func testThemeAndGlassPersistIgnoringLegacyColors() throws {
        let suite = "PinfindAppearanceTest-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("FFFF00", forKey: "appearance.accent")
        defaults.set("invalid", forKey: "appearance.mode")
        let model = AppearancePreferences(defaults: defaults)
        XCTAssertEqual(model.mode, .light)
        XCTAssertEqual(model.strength, 0.6)
        for mode in AppearancePreferences.Mode.allCases {
            model.select(mode)
            XCTAssertEqual(AppearancePreferences(defaults: defaults).mode, mode)
        }
        model.setStrength(0.72)
        XCTAssertEqual(AppearancePreferences(defaults: defaults).strength, 0.72)
        model.setStrength(2); XCTAssertEqual(model.strength, 1)
        model.setStrength(-1); XCTAssertEqual(model.strength, 0)
        model.setStrength(.nan); XCTAssertEqual(model.strength, 0)
        XCTAssertEqual(defaults.string(forKey: "appearance.accent"), "FFFF00")
    }
    func testThemeChangesNotifyOpenViews() throws {
        let suite = "PinfindNotificationTest-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppearancePreferences(defaults: defaults)
        let panel = PanelSurface(snapshot: false, preferences: model)
        let window = NSWindow(contentRect: panel.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = panel
        defer { window.close() }
        panel.layoutSubtreeIfNeeded()
        let tint = try XCTUnwrap(panel.subviews.compactMap { $0 as? TintPlate }.first)
        let effect = try XCTUnwrap(panel.subviews.first { $0 !== tint })
        model.setStrength(0)
        XCTAssertEqual(tint.color(tint).alphaComponent, 1)
        XCTAssertTrue(effect.isHidden)
        model.setStrength(1)
        XCTAssertEqual(effect.isHidden, Theme.Surface.opaque)
        if !Theme.Surface.opaque {
            XCTAssertEqual(tint.color(tint).alphaComponent, Theme.Surface.tintOpacity(dark: Theme.dark(tint), strength: 1), accuracy: 0.001)
        }
        let app = NSApplication.shared, original = app.appearance
        defer { app.appearance = original }
        model.apply(to: app)
        XCTAssertEqual(app.appearance?.name, .aqua)
        model.select(.dark); XCTAssertEqual(app.appearance?.name, .darkAqua)
        model.select(.system); XCTAssertNil(app.appearance)
    }
    func testLiveWindowTintSoftensTheDarkRimAndPreservesTheLightRim() throws {
        _ = NSApplication.shared
        let plate = TintPlate(radius: Theme.corner, finish: .window) { view in
            let dark = Theme.dark(view)
            return Theme.glassTint(dark: dark).withAlphaComponent(Theme.Surface.tintOpacity(dark: dark, strength: 1))
        }
        plate.frame = NSRect(x: 0, y: 0, width: 80, height: 80)
        for mode in [NSAppearance.Name.darkAqua, .aqua] {
            plate.appearance = NSAppearance(named: mode)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 160,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0))
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            context.cgContext.scaleBy(x: 2, y: 2)
            context.cgContext.clear(plate.bounds)
            plate.draw(plate.bounds)
            let interior = try XCTUnwrap(bitmap.colorAt(x: 80, y: 80)).alphaComponent
            XCTAssertEqual(interior, plate.color(plate).alphaComponent, accuracy: 0.005)
            for (x, y) in [(80, 0), (80, 159), (0, 80), (159, 80)] {
                let edge = try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent
                XCTAssertEqual(edge, mode == .darkAqua ? interior : 0, accuracy: 0.005, "\(mode) at \(x),\(y)")
            }
            XCTAssertEqual(try XCTUnwrap(bitmap.colorAt(x: 0, y: 0)).alphaComponent, 0)
        }
    }
    func testStrongGlassPreservesSmallTextContrastAndSliderRange() throws {
        _ = NSApplication.shared
        for (mode, dark) in [(NSAppearance.Name.aqua, false), (.darkAqua, true)] {
            let appearance = try XCTUnwrap(NSAppearance(named: mode))
            let values = (0...100).map { Theme.Surface.tintOpacity(dark: dark, strength: Double($0) / 100) }
            XCTAssertEqual(values[0], 1)
            XCTAssertTrue(zip(values, values.dropFirst()).allSatisfy { $0 > $1 })
            // Extremes sampled through clear glass over white and black backgrounds.
            let level: CGFloat = dark ? 0.74 : 0.26
            let underlay = NSColor(srgbRed: level, green: level, blue: level, alpha: 1)
            let surface = try XCTUnwrap(underlay.blended(withFraction: values[100], of: Theme.glassTint(dark: dark)))
            let bar = FilterBar(frame: NSRect(x: 0, y: 0, width: 600, height: 40))
            bar.appearance = appearance; bar.layoutSubtreeIfNeeded()
            let plate = try XCTUnwrap(bar.subviews.compactMap { $0 as? TintPlate }.first { $0.finish == .control })
            let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(plate.bounds.width), pixelsHigh: Int(plate.bounds.height),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: image))
            appearance.performAsCurrentDrawingAppearance {
                for ink in [Theme.Ink.glassDetail, Theme.accentText(NSView())] {
                    XCTAssertGreaterThanOrEqual(AppearancePreferences.contrast(ink, surface), 4.5, "\(mode)")
                }
                NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
                NSGraphicsContext.current = context
                surface.setFill(); plate.bounds.fill()
                Theme.Surface.section.setFill(); plate.bounds.fill(using: .sourceOver)
                guard let group = image.colorAt(x: 2, y: 2) else { return XCTFail("Missing section background") }
                XCTAssertGreaterThanOrEqual(AppearancePreferences.contrast(Theme.Ink.secondary, group), 4.5, "Settings notes in \(mode)")
                surface.setFill(); plate.bounds.fill(); plate.draw(plate.bounds)
                for y in 5...23 {
                    guard let background = image.colorAt(x: Int(plate.bounds.midX), y: y) else { return XCTFail("Missing plate sample") }
                    XCTAssertGreaterThanOrEqual(AppearancePreferences.contrast(Theme.accentText(plate), background), 4.5, "\(mode) at \(y)")
                }
            }
        }
    }
    func testPrimaryButtonTextMeetsMinimumContrastDuringPointerInteraction() throws {
        for fraction in [0.0, 0.06, 0.08] {
            let fill = try XCTUnwrap(Theme.accent.blended(withFraction: fraction, of: fraction == 0.08 ? .black : .white))
            XCTAssertGreaterThanOrEqual(AppearancePreferences.contrast(fill, AppearancePreferences.foreground(on: fill)), 4.5)
        }
    }
    func testHighlightResolvesAgainstDrawingAppearanceEvenBeforeViewIsAttached() throws {
        _ = NSApplication.shared
        let view = NSView(); view.appearance = NSAppearance(named: .darkAqua)
        let ink = Theme.accentText(view)
        for (name, background) in [(NSAppearance.Name.aqua, "F4F3F1"), (.darkAqua, "383633")] {
            var resolved: NSColor?
            try XCTUnwrap(NSAppearance(named: name)).performAsCurrentDrawingAppearance { resolved = ink.usingColorSpace(.sRGB) }
            XCTAssertGreaterThanOrEqual(AppearancePreferences.contrast(try XCTUnwrap(resolved), try XCTUnwrap(AppearancePreferences.color(background))), 4.5)
        }
    }
    func testEmptySearchActionsStayReadableWhenAppearanceChanges() throws {
        _ = NSApplication.shared
        let state = StateView(.empty)
        state.configure(diagnostic: nil, hasNoAccess: true, assistance: .init(title: "No results", message: "", actionTitle: "Clear Filters"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = state
        defer { window.close() }
        for name: NSAppearance.Name in [.darkAqua, .aqua, .darkAqua] {
            window.appearance = try XCTUnwrap(NSAppearance(named: name))
            state.layoutSubtreeIfNeeded()
            for button in [state.assistanceButton, state.grant] {
                let label = try XCTUnwrap(button.subviews.compactMap { $0 as? FilterTitleView }.first)
                let surface = Theme.glassTint(dark: name == .darkAqua)
                let fill = try XCTUnwrap(button.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)))
                let background = try XCTUnwrap(surface.blended(withFraction: fill.alphaComponent, of: fill.withAlphaComponent(1)))
                XCTAssertGreaterThanOrEqual(AppearancePreferences.contrast(label.textColor, background), 4.5, "\(name) \(button.title)")
            }
        }
    }
    @MainActor func testSearchFooterHoverRequiresAnUncoveredButtonInFlippedPanel() throws {
        _ = NSApplication.shared
        let panel = SearchPanel(snapshot: true)
        defer { panel.close() }
        let content = try XCTUnwrap(panel.contentView)
        content.layoutSubtreeIfNeeded()
        let button = panel.searchController.footer.settings
        let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        button.mouseEntered(with: event)
        XCTAssertTrue(button.hovered)
        let overlay = NSView(frame: button.convert(button.bounds, to: content))
        content.addSubview(overlay)
        button.mouseEntered(with: event)
        XCTAssertFalse(button.hovered)
        overlay.removeFromSuperview()
        button.mouseEntered(with: event)
        XCTAssertTrue(button.hovered)
        button.mouseExited(with: event)
        XCTAssertFalse(button.hovered)
    }

    func testToolbarFitsBothLanguagesAndSmallScreenWidth() {
        _ = NSApplication.shared
        defer { L10n.snapshotChinese = nil }
        for chinese in [true, false] {
            L10n.snapshotChinese = chinese
            for width: CGFloat in [680, 720, 900, 960, 1200] {
                let toolbar = SearchToolsBar(frame: NSRect(x: 0, y: 0, width: width, height: Theme.toolsHeight))
                toolbar.layoutSubtreeIfNeeded(); toolbar.layout()
                let buttons = [toolbar.scope, toolbar.refine, toolbar.match, toolbar.list, toolbar.grid, toolbar.more]
                for button in buttons {
                    XCTAssertTrue(button.iconOnly)
                    XCTAssertGreaterThanOrEqual(button.frame.height, 28)
                    XCTAssertEqual(button.frame.midY, toolbar.bounds.midY)
                    XCTAssertLessThanOrEqual(button.frame.maxX, width - 14)
                    XCTAssertGreaterThanOrEqual(button.frame.minX, width - toolbar.preferredWidth)
                    XCTAssertFalse((button.toolTip ?? "").isEmpty)
                }
                for pair in zip(buttons, buttons.dropFirst()) { XCTAssertLessThanOrEqual(pair.0.frame.maxX, pair.1.frame.minX) }
                toolbar.mode = .contents
                XCTAssertTrue(toolbar.match.active); XCTAssertTrue(toolbar.match.title.contains(L10n.text("tools.contents")))
            }
        }
    }
    func testSearchAccessoriesAndTextLineStayCenteredAfterClearAndResize() throws {
        _ = NSApplication.shared
        let search = SearchField(frame: NSRect(x: 0, y: 0, width: 900, height: Theme.searchHeight))
        for width: CGFloat in [900, 800, 900] {
            search.frame.size.width = width
            for text in ["", "看看", "Pinfind 2026", "很长的输入文字".repeating(20)] {
                search.text = text; search.layoutSubtreeIfNeeded(); search.layout()
                XCTAssertEqual(search.clear.frame.midY, search.bounds.midY, accuracy: 0.5)
                XCTAssertEqual(search.input.frame.midY, search.bounds.midY, accuracy: 0.5)
                let cell = try XCTUnwrap(search.input.cell)
                XCTAssertEqual(cell.drawingRect(forBounds: search.input.bounds).midY, search.input.bounds.midY, accuracy: 0.5)
                XCTAssertLessThan(search.input.frame.maxX, search.clear.frame.minX)
                XCTAssertGreaterThanOrEqual(search.clear.frame.width, 28)
            }
        }
        search.text = "看看"; var cleared = false; search.onChange = { cleared = search.text.isEmpty }
        search.clear.performClick(nil); XCTAssertTrue(cleared)
        let controller = SearchViewController(snapshot: true); _ = controller.view
        var destination: SettingsPage?
        controller.onSettings = { destination = $0 }; controller.footer.settings.performClick(nil)
        XCTAssertEqual(destination, .general)
    }
}

private extension String {
    func repeating(_ count: Int) -> String { String(repeating: self, count: count) }
}
