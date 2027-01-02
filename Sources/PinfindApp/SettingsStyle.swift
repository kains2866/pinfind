import AppKit
import SwiftUI

public struct SettingsGroup<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    private let header: AnyView?, footer: AnyView?
    private let rows: Bool
    private let content: Content
    /// In row groups each row provides its own vertical inset and separator.
    public init(_ title: String? = nil, rows: Bool = false, @ViewBuilder content: () -> Content) {
        header = title.map { AnyView(Text($0)) }; footer = nil
        self.rows = rows; self.content = content()
    }
    public init<Header: View, Footer: View>(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.header = AnyView(header()); self.footer = AnyView(footer()); rows = false; self.content = content()
    }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Surface.sectionRadius, style: .continuous)
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            if let header {
                header.font(.system(size: 14, weight: .semibold)).frame(minHeight: 18).padding(.horizontal, Theme.Space.group)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: rows ? 0 : Theme.Space.control) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Space.group).padding(.vertical, rows ? 0 : Theme.Space.group)
                .background(Color(nsColor: Theme.Surface.section), in: shape)
                .overlay {
                    shape.strokeBorder(contrast == .increased ? Color.primary.opacity(0.65) : Color.white.opacity(0.22),
                                       lineWidth: contrast == .increased ? 1 : Theme.Surface.stroke).allowsHitTesting(false)
                }
            if let footer { footer.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, Theme.Space.group) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Align the SF Symbol with the first line, even when the explanation wraps.
public struct SettingsOptionLabel: View {
    static let iconWidth: CGFloat = 20, gap: CGFloat = 10
    private let title: String, symbol: String, note: String?
    public init(_ title: String, symbol: String, note: String? = nil) {
        self.title = title; self.symbol = symbol; self.note = note
    }
    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.gap) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                .frame(width: Self.iconWidth).foregroundStyle(Color(nsColor: Theme.Ink.body)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let note {
                    Text(note).font(.system(size: 12)).foregroundStyle(Color(nsColor: Theme.Ink.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

extension View {
    func settingsRow(first: Bool = false) -> some View {
        padding(.vertical, Theme.Space.small).frame(minHeight: 48)
            .overlay(alignment: .top) {
                if !first { Divider().padding(.leading, SettingsOptionLabel.iconWidth + SettingsOptionLabel.gap) }
            }
    }

    @ViewBuilder func settingsButtons() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.regular)
        } else {
            self.buttonStyle(SettingsButtonStyle())
        }
        #else
        self.buttonStyle(SettingsButtonStyle())
        #endif
    }
}

struct SettingsButtonStyle: ButtonStyle {
    var minHeight: CGFloat = 28
    func makeBody(configuration: Configuration) -> some View {
        SettingsButtonBody(configuration: configuration, minHeight: minHeight)
    }
}

private struct SettingsButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let minHeight: CGFloat
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Surface.controlRadius, style: .continuous)
        let pressed = enabled && configuration.isPressed
        let highlight = pressed ? Theme.Control.pressed : hovered && enabled ? Theme.Control.hover : NSColor.clear
        configuration.label.font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.primary.opacity(enabled ? 1 : 0.38))
            .padding(.horizontal, Theme.Space.control).frame(minHeight: minHeight)
            .background(Color(nsColor: highlight), in: shape)
            .background(Color.white.opacity(scheme == .dark ? 0.13 : 0.9), in: shape)
            .overlay {
                shape.strokeBorder(Color(nsColor: focused && enabled ? Theme.Control.focus : Theme.Control.border),
                                   lineWidth: focused && enabled ? 2 : Theme.Surface.stroke).allowsHitTesting(false)
            }
            .scaleEffect(pressed && !reduceMotion ? Theme.Motion.pressScale : 1)
            .contentShape(shape)
            .onHover { hovered = $0 && enabled }
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.Motion.hover), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.Motion.press), value: pressed)
    }
}

struct SettingsShell<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var model: SettingsModel
    @ViewBuilder var content: Content
    var body: some View {
        ZStack {
            // Only the material extends under AppKit's native title and toolbar.
            PanelBackground(snapshot: model.snapshot && !previewGlass, preferences: model.appearancePreferences, withinWindow: previewGlass)
                .overlay(alignment: .top) {
                    // Preserve the contrast of AppKit's small accent-colored labels on clear glass.
                    let dark = scheme == .dark
                    let tint = Color(nsColor: Theme.glassTint(dark: dark)).opacity(dark ? 0.8 : 0.55)
                    LinearGradient(stops: [.init(color: tint, location: 0.5), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom).frame(height: 160)
                }
                #if DEBUG
                .background {
                    if previewGlass {
                        // Synthetic opaque wallpaper keeps the desktop out of WindowServer samples.
                        LinearGradient(colors: [Color(red: 0.12, green: 0.15, blue: 0.35), Color(red: 0.29, green: 0.5, blue: 0.72),
                                                Color(red: 0.9, green: 0.69, blue: 0.48)], startPoint: .bottomLeading, endPoint: .topTrailing)
                    }
                }
                #endif
                .clipShape(RoundedRectangle(cornerRadius: Theme.Surface.windowRadius, style: .continuous))
                .ignoresSafeArea().allowsHitTesting(false)
            content.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, Theme.Space.small)
        }
        .accessibilityHidden(previewGlass).allowsHitTesting(!previewGlass)
    }
    private var previewGlass: Bool {
        #if DEBUG
        model.previewGlass
        #else
        false
        #endif
    }
}

struct SettingsToggleStyle<Accessory: View>: ToggleStyle {
    private let accessory: Accessory
    init() where Accessory == EmptyView { accessory = EmptyView() }
    init(@ViewBuilder accessory: () -> Accessory) { self.accessory = accessory() }

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 0) {
            configuration.label.fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
            Spacer(minLength: Theme.Space.control)
            accessory
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .labelsHidden().toggleStyle(.switch).controlSize(.regular).frame(minHeight: 28)
        }
    }
}

/// Adapts SwiftUI's native scroll container without replacing its keyboard or accessibility behavior.
struct SettingsScrollStyling: NSViewRepresentable {
    func makeNSView(context: Context) -> SettingsScrollBridge { SettingsScrollBridge() }
    func updateNSView(_ view: SettingsScrollBridge, context: Context) { view.attachWhenReady() }
}

final class SettingsScrollBridge: NSView {
    private weak var scroll: NSScrollView?
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    private var lastOrigin = NSPoint.zero
    private var lastMovement = Date.distantPast
    private var dragging = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attachWhenReady() }
    func attachWhenReady() { DispatchQueue.main.async { [weak self] in self?.attach() } }
    private func attach() {
        guard let viewport = enclosingScrollView, scroll !== viewport else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        timer?.invalidate(); timer = nil
        scroll = viewport; lastOrigin = viewport.contentView.bounds.origin
        viewport.scrollerStyle = .overlay; viewport.autohidesScrollers = true
        let thumb = TransientResultScroller(); thumb.scrollerStyle = .overlay; thumb.alphaValue = 0
        thumb.onDrag = { [weak self] active in self?.dragging = active; self?.reveal() }
        viewport.verticalScroller = thumb
        viewport.contentView.postsBoundsChangedNotifications = true
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: viewport.contentView, queue: .main) { [weak self] _ in
            guard let self, let viewport = self.scroll else { return }
            let origin = viewport.contentView.bounds.origin
            if origin != self.lastOrigin { self.lastOrigin = origin; self.reveal() }
            viewport.verticalScroller?.needsDisplay = true
        }
    }
    private func reveal() {
        guard let thumb = scroll?.verticalScroller else { return }
        lastMovement = Date()
        if thumb.alphaValue != 1 { Theme.Motion.opacity(thumb, to: 1, using: Theme.Motion.basic(0.1)) }
        guard timer == nil else { return }
        let idle = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !self.dragging && Date().timeIntervalSince(self.lastMovement) > 0.75 {
                self.timer?.invalidate(); self.timer = nil
                if let thumb = self.scroll?.verticalScroller { Theme.Motion.opacity(thumb, to: 0, using: Theme.Motion.basic(0.2)) }
            }
        }
        timer = idle; RunLoop.main.add(idle, forMode: .common)
    }
    deinit { timer?.invalidate(); if let observer { NotificationCenter.default.removeObserver(observer) } }
}
