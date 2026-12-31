import AppKit
import SwiftUI

/// One native glass surface per window; interior groups use inexpensive neutral
/// plates, never another live blur or the system's colored selection material.
final class GlassSection: FlippedView {
    var showsFocus = false { didSet { if oldValue != showsFocus { refresh() } } }
    init(radius: CGFloat = Theme.Surface.sectionRadius) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius; layer?.cornerCurve = .continuous
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh() }
    private func refresh() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Theme.Surface.section.cgColor
            layer?.borderColor = (showsFocus ? Theme.Control.focus : Theme.Surface.border).cgColor
            layer?.borderWidth = showsFocus ? 2 : Theme.Surface.stroke
        }
    }
}

extension NSTextView {
    func applyGlassSelection() {
        selectedTextAttributes = [.backgroundColor: Theme.Control.textSelection, .foregroundColor: Theme.Ink.primary]
        insertionPointColor = Theme.Ink.primary
    }
}

final class GlassButton: PanelButton {
    enum Emphasis {
        case primary, secondary, quiet
        var ink: NSColor {
            switch self {
            case .primary: return Theme.Control.primaryInk
            case .secondary: return Theme.Ink.primary
            case .quiet: return Theme.Ink.secondary
            }
        }
        func fill(pressed: Bool, hovered: Bool) -> NSColor {
            if self == .primary {
                return pressed ? Theme.Control.primaryPressed : hovered ? Theme.Control.primaryHover : Theme.Control.primary
            }
            return pressed ? Theme.Control.pressed : hovered ? Theme.Control.hover : self == .quiet ? .clear : Theme.Control.secondary
        }
        func border(focused: Bool) -> NSColor {
            focused ? Theme.Control.focus : self == .quiet ? .clear : Theme.Control.border
        }
    }
    let emphasis: Emphasis
    var onPress: (() -> Void)?
    private let label = FilterTitleView(), icon = NSImageView()
    private let symbol: String?
    private var tracking: NSTrackingArea?
    private var hovered = false
    private var focused = false
    init(_ title: String, symbol: String? = nil, emphasis: Emphasis = .secondary) {
        self.symbol = symbol; self.emphasis = emphasis
        super.init(frame: .zero)
        self.title = title; isBordered = false; setButtonType(.momentaryChange)
        target = self; action = #selector(pressed); font = Theme.Control.font
        wantsLayer = true; layer?.cornerRadius = Theme.Surface.controlRadius; layer?.cornerCurve = .continuous
        focusRingType = .none
        label.font = font; label.stringValue = title; addSubview(label)
        if let symbol { icon.image = Theme.symbol(symbol, size: 14, weight: .medium); addSubview(icon) }
        icon.imageScaling = .scaleProportionallyUpOrDown
        setAccessibilityLabel(title); refresh(animated: false)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { isEnabled }
    override var isEnabled: Bool { didSet { if oldValue != isEnabled { refresh(animated: false) } } }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    @objc private func pressed() { onPress?() }
    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        focused = true; refresh(animated: false); return true
    }
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        focused = false; refresh(animated: false); return true
    }
    override func highlight(_ flag: Bool) { super.highlight(flag); refresh(animated: true) }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!); super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; refresh(animated: true) }
    override func mouseExited(with event: NSEvent) { hovered = false; refresh(animated: true) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh(animated: false) }
    private func refresh(animated: Bool) {
        guard let layer else { return }
        let down = isEnabled && cell?.isHighlighted == true
        let fill = emphasis.fill(pressed: down, hovered: isEnabled && hovered)
        let showFocus = isEnabled && focused
        alphaValue = isEnabled ? 1 : 0.46
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let ink = emphasis.ink.usingColorSpace(.sRGB) ?? emphasis.ink
            label.textColor = ink; icon.contentTintColor = ink
            layer.borderColor = emphasis.border(focused: showFocus).cgColor
            layer.borderWidth = showFocus ? 2 : Theme.Surface.stroke
            let animate = animated && isEnabled && !Theme.Motion.reduced
            Theme.Motion.animate(layer, "backgroundColor", to: fill.cgColor,
                using: animate ? Theme.Motion.basic(down ? Theme.Motion.press : Theme.Motion.hover) : nil)
        }
    }
    override func layout() {
        super.layout()
        label.stringValue = title
        let gap: CGFloat = symbol == nil ? 0 : 22
        let width = min(Theme.textWidth(title, font: font!), max(0, bounds.width - 2 * Theme.Control.horizontalInset - gap))
        let x = (bounds.width - width - gap) / 2
        icon.frame = NSRect(x: x, y: (bounds.height - 14) / 2, width: 14, height: 14)
        label.frame = NSRect(x: x + gap, y: 0, width: width, height: bounds.height)
    }
    override func draw(_ dirtyRect: NSRect) {}
}

/// The guide and update windows use SwiftUI buttons with the same states as GlassButton.
struct GlassActionStyle: ButtonStyle {
    var emphasis: GlassButton.Emphasis = .secondary
    var height: CGFloat = Theme.Control.height
    var fullWidth = false
    var circular = false
    func makeBody(configuration: Configuration) -> some View {
        GlassActionBody(configuration: configuration, style: self)
    }
}

private struct GlassActionBody: View {
    let configuration: ButtonStyleConfiguration
    let style: GlassActionStyle
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        let emphasis = style.emphasis
        let shape = RoundedRectangle(cornerRadius: style.circular ? style.height / 2 : Theme.Surface.controlRadius,
                                     style: style.circular ? .circular : .continuous)
        let pressed = enabled && configuration.isPressed
        let showFocus = enabled && focused
        configuration.label.font(.system(size: emphasis == .quiet ? 11 : 12, weight: .medium))
            .foregroundStyle(Color(nsColor: emphasis.ink))
            .padding(.horizontal, style.circular || style.fullWidth ? 0 : Theme.Control.horizontalInset)
            .frame(width: style.circular ? style.height : nil, height: style.height).frame(maxWidth: style.fullWidth ? .infinity : nil)
            .background(Color(nsColor: emphasis.fill(pressed: pressed, hovered: enabled && hovered)), in: shape)
            .overlay {
                shape.strokeBorder(Color(nsColor: emphasis.border(focused: showFocus)), lineWidth: showFocus ? 2 : Theme.Surface.stroke)
                    .allowsHitTesting(false)
            }
            .scaleEffect(pressed && !reduceMotion ? Theme.Motion.pressScale : 1)
            .contentShape(shape).opacity(enabled ? 1 : 0.46)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.Motion.hover), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.Motion.press), value: pressed)
    }
}

final class GlassListRow: NSTableRowView {
    private var hovered = false
    private var tracking: NSTrackingArea?
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    private var outline: NSBezierPath {
        let shape = RoundedRectangle(cornerRadius: Theme.Surface.rowRadius, style: .continuous)
        return NSBezierPath(cgPath: shape.path(in: bounds.insetBy(dx: 4, dy: 3)).cgPath)
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!); super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func drawBackground(in dirtyRect: NSRect) {
        if hovered && !isSelected {
            Theme.Control.rowHover.setFill()
            outline.fill()
        }
    }
    override func drawSelection(in dirtyRect: NSRect) {
        let shape = outline
        Theme.Control.rowSelected.setFill(); shape.fill()
        Theme.Control.border.setStroke(); shape.lineWidth = Theme.Surface.stroke; shape.stroke()
    }
}
