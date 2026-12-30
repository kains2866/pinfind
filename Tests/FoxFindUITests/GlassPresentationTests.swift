import AppKit
import XCTest
import FoxFindCore
@testable import FoxFindApp

// A synthetic background inside our window lets WindowServer render the glass
// without capturing any part of the user's desktop or running the real indexer.
private final class GlassTestBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let colors = [NSColor(srgbRed: 0.12, green: 0.15, blue: 0.35, alpha: 1),
                      NSColor(srgbRed: 0.29, green: 0.5, blue: 0.72, alpha: 1),
                      NSColor(srgbRed: 0.9, green: 0.69, blue: 0.48, alpha: 1)]
        NSGradient(colors: colors)?.draw(in: bounds, angle: 30)
        NSColor.white.withAlphaComponent(0.38).setFill()
        NSBezierPath(ovalIn: NSRect(x: 680, y: 310, width: 480, height: 480)).fill()
        for i in 0..<3 {
            let band = NSBezierPath()
            band.move(to: .zero); band.line(to: NSPoint(x: 0, y: 460 - 100 * i))
            band.curve(to: NSPoint(x: 1100, y: 280 - 70 * i), controlPoint1: NSPoint(x: 300, y: 540 - 130 * i), controlPoint2: NSPoint(x: 500, y: -80 + 60 * i))
            band.line(to: NSPoint(x: 1100, y: 0)); band.close()
            colors[0].withAlphaComponent(0.32).setFill(); band.fill()
        }
    }
}

final class GlassPresentationTests: XCTestCase {
    private func fixture() -> IndexStore {
        let names = ["", "春季设计提案.pdf", "设计规范.md", "设计评审纪要.docx", "设计素材", "封面设计.png", "设计交付清单.xlsx", "展台设计.sketch"]
        var buffer = ScanBuffer()
        buffer.ids = names.indices.map(UInt32.init); buffer.parents = names.map { _ in 0 }
        buffer.sizes = [0, 9728200, 6170, 1245800, 0, 3056980, 73960, 28270802]
        buffer.mtimes = names.indices.map { 1_797_300_000 - UInt32($0 * 92000) }
        buffer.flags = [1, 128, 128, 128, 129, 128, 128, 128]; buffer.depths = [0, 1, 1, 1, 1, 1, 1, 1]
        buffer.kinds = [1, 3, 3, 3, 1, 4, 3, 8]
        buffer.nameLens = names.map { UInt32($0.utf8.count) }; buffer.nameBytes = Array(names.joined().utf8)
        let scan = ScanOutput(buffers: [buffer], count: names.count, homeIndex: .max, elapsed: 0, finishedAt: 0)
        return IndexStore(scan: scan, config: IndexConfig(rootPath: "/FoxFindDemo/Projects/春季展览"))
    }

    func testLiveGlassOnSyntheticBackground() throws {
        guard let directory = ProcessInfo.processInfo.environment["FOX_GLASS_SNAPSHOTS"] else { throw XCTSkip("Opt-in compositor snapshots") }
        _ = NSApplication.shared
        guard CGPreflightScreenCaptureAccess() else { throw XCTSkip("Window capture is unavailable") }
        try render(directory: directory, live: true)
    }

    func testOffscreenControlsOnSyntheticBackground() throws {
        guard let directory = ProcessInfo.processInfo.environment["FOX_GLASS_OFFSCREEN"] else { throw XCTSkip("Opt-in AppKit snapshots") }
        _ = NSApplication.shared
        try render(directory: directory, live: false)
    }

    private func render(directory: String, live: Bool) throws {
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let suite = "FoxGlass-" + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { L10n.snapshotChinese = nil; defaults.removePersistentDomain(forName: suite) }
        let store = fixture()
        for chinese in [true, false] {
            L10n.snapshotChinese = chinese
            let controller = SearchViewController(snapshot: true, preferences: defaults)
            let frame = NSRect(x: 0, y: 0, width: 1080, height: 770)
            let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.hidesOnDeactivate = false
            defer { window.orderOut(nil); window.close() }
            window.appearance = NSAppearance(named: chinese ? .darkAqua : .aqua)
            let scene = GlassTestBackground(frame: frame)
            window.contentView = scene
            // Keep all snapshot safeguards. Only replace the opaque test backing plate.
            let content = controller.view
            let plate = try XCTUnwrap(content.subviews.first { ($0 as? TintPlate)?.finish == .window })
            plate.isHidden = true
            let backing = PanelSurface(snapshot: false)
            for case let blur as NSVisualEffectView in backing.subviews { blur.blendingMode = .withinWindow }
            content.addSubview(backing, positioned: .below, relativeTo: plate)
            content.frame = frame.insetBy(dx: 60, dy: 60); backing.frame = content.bounds
            scene.addSubview(content)
            try controller.prepareSnapshot(state: "results", query: "设计", options: .init(), store: store, selection: 1)
            if live { window.center(); window.orderFront(nil) }
            content.needsLayout = true; content.layoutSubtreeIfNeeded()
            XCTAssertEqual(controller.results.result?.count, 7)
            RunLoop.main.run(until: Date().addingTimeInterval(0.45))
            let name = (live ? "live-" : "offscreen-") + (chinese ? "zh.png" : "en.png")
            let destination = URL(fileURLWithPath: directory).appendingPathComponent(name)
            if !live {
                // Draw only the fixture hierarchy. This path cannot measure WindowServer refraction.
                let bitmap = try XCTUnwrap(scene.bitmapImageRepForCachingDisplay(in: scene.bounds))
                window.appearance?.performAsCurrentDrawingAppearance { scene.cacheDisplay(in: scene.bounds, to: bitmap) }
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: destination)
                continue
            }
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), destination.path]
            try capture.run(); capture.waitUntilExit()
            XCTAssertEqual(capture.terminationStatus, 0)
            let image = try XCTUnwrap(NSImage(contentsOf: destination))
            XCTAssertEqual(image.size.width / image.size.height, frame.width / frame.height, accuracy: 0.01)
        }
    }
}
