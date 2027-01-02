import AppKit
import QuartzCore
import CoreText

// Product-wide tokens. See docs/UI-DESIGN-SYSTEM.md before adding UI.
enum Theme {
    static func neutral(_ light: CGFloat, _ dark: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            let level = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: level, green: level, blue: level, alpha: 1)
        }
    }
    enum Surface {
        static let windowRadius: CGFloat = 26, sectionRadius: CGFloat = 18, controlRadius: CGFloat = 12
        static let stroke: CGFloat = 0.5
        static let section = NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            // A charcoal overlay lifts near-black areas while keeping bright wallpaper
            // behind the group from washing out the smaller explanatory text.
            return dark ? NSColor(srgbRed: 0.23, green: 0.23, blue: 0.23, alpha: 0.38)
                        : NSColor.white.withAlphaComponent(0.38)
        }
        static let border = NSColor.labelColor.withAlphaComponent(0.13)
        static let divider = NSColor.labelColor.withAlphaComponent(0.09)
        static let rowRadius: CGFloat = 14
        static let thumb = NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return dark ? NSColor(srgbRed: 0.10, green: 0.18, blue: 0.32, alpha: 0.53)
                        : NSColor(srgbRed: 0.88, green: 0.94, blue: 1, alpha: 0.80)
        }
        static func tintOpacity(dark: Bool, strength: Double) -> CGFloat {
            // Clear glass transmits considerably more light than regular glass.
            // Ease into the upper range so the default already picks up the desktop.
            let amount = CGFloat(strength)
            return 1 - amount * (1.5 - 0.5 * amount) * (dark ? 0.4 : 0.51)
        }
        static var opaque: Bool {
            let workspace = NSWorkspace.shared
            return workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast
        }
    }
    enum Ink {
        static let primary = neutral(0.08, 0.96)
        static let body = neutral(0.17, 0.87)
        static let secondary = neutral(0.25, 0.8)
        static let muted = neutral(0.32, 0.72)
        static let icon = neutral(0.22, 0.82)
        // System tertiary labels become nearly invisible over bright desktop colors.
        static let glassDetail = neutral(0.15, 0.91)
    }
    enum Control {
        static let horizontalInset: CGFloat = 16, height: CGFloat = 36, footerHeight: CGFloat = 38
        static let secondary = NSColor.labelColor.withAlphaComponent(0.06)
        static let hover = NSColor.labelColor.withAlphaComponent(0.11), pressed = NSColor.labelColor.withAlphaComponent(0.15)
        static let primary = neutral(0.16, 0.91), primaryHover = neutral(0.24, 0.98)
        static let primaryPressed = neutral(0.08, 0.76), primaryInk = neutral(1, 0.1)
        static let border = NSColor.labelColor.withAlphaComponent(0.12), focus = NSColor.systemBlue
        static let rowHover = NSColor.labelColor.withAlphaComponent(0.05), rowSelected = NSColor.systemBlue.withAlphaComponent(0.16)
        static let textSelection = NSColor.systemBlue.withAlphaComponent(0.25)
        static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    }
    enum Space {
        static let small: CGFloat = 8, control: CGFloat = 12, group: CGFloat = 16, page: CGFloat = 24
    }
    enum Motion {
        static var panelIn: CASpringAnimation { spring(stiffness: 500, damping: 36) }
        static var selection: CASpringAnimation { spring(stiffness: 1400, damping: 64) }
        static var chip: CASpringAnimation { spring(stiffness: 900, damping: 50) }
        static let panelInFade = 0.12, panelOut = 0.13
        static let selectionRepeat = 0.045, crossfade = 0.12, press = 0.08
        static let toastIn = 0.16, toastOut = 0.12, toastStay = 2.4
        static let nudge = 0.22, hover = 0.08, keycap = 0.07, reducedFade = 0.1
        static let panelInScale: CGFloat = 0.96, panelInOffset: CGFloat = 8
        static let panelOutScale: CGFloat = 0.985, pressScale: CGFloat = 0.985
        static let accessoryScale: CGFloat = 0.8, toastOffset: CGFloat = 6, nudgeOffset: CGFloat = 9
        static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        private static func spring(stiffness: CGFloat, damping: CGFloat) -> CASpringAnimation {
            let animation = CASpringAnimation()
            animation.mass = 1; animation.stiffness = stiffness; animation.damping = damping
            animation.duration = animation.settlingDuration
            return animation
        }
        static func basic(_ duration: Double, _ curve: CAMediaTimingFunctionName = .easeInEaseOut) -> CABasicAnimation {
            let animation = CABasicAnimation(); animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: curve)
            return animation
        }
        /// Express scale and vertical offset relative to the layer's visual center in
        /// superlayer coordinates, without mutating `anchorPoint` on layer-backed views.
        static func centeredTransform(for layer: CALayer, scale: CGFloat, verticalOffset: CGFloat = 0) -> CATransform3D {
            let size = layer.bounds.size
            let tx = (1 - scale) * (0.5 - layer.anchorPoint.x) * size.width
            let ty = (1 - scale) * (0.5 - layer.anchorPoint.y) * size.height + verticalOffset
            return CATransform3DScale(CATransform3DMakeTranslation(tx, ty, 0), scale, scale, 1)
        }
        // Only sample the presentation layer while an animation for this key is active;
        // otherwise presentation() lags behind same-turn model updates until CA commits.
        static func animate(_ layer: CALayer, _ path: String, to value: Any, using animation: CABasicAnimation?, from: Any? = nil) {
            let active = layer.animation(forKey: path) != nil
            let start = from ?? (active ? layer.presentation()?.value(forKeyPath: path) : nil) ?? layer.value(forKeyPath: path)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer.setValue(value, forKeyPath: path); layer.removeAnimation(forKey: path)
            if let animation {
                animation.keyPath = path; animation.fromValue = start; animation.toValue = value
                layer.add(animation, forKey: path)
            }
            CATransaction.commit()
        }
        static func reveal(_ view: NSView) {
            view.wantsLayer = true
            guard let layer = view.layer else { return }
            animate(layer, "opacity", to: Float(1), using: basic(reduced ? 0.1 : 0.18), from: Float(0))
            if !reduced { animate(layer, "transform.translation.y", to: 0, using: basic(0.2, .easeOut), from: 6) }
        }
        static func frame(_ view: NSView, to rect: NSRect, using animation: CABasicAnimation?) {
            // Repeated layout passes must not submit the same layer geometry.
            // An in-flight animation still needs to be cancelled or retargeted.
            if view.frame == rect, view.layer?.animation(forKey: "position") == nil,
               view.layer?.animation(forKey: "bounds") == nil { return }
            guard let layer = view.layer else { view.frame = rect; return }
            let position = (layer.animation(forKey: "position") != nil ? layer.presentation()?.position : nil) ?? layer.position
            let bounds = (layer.animation(forKey: "bounds") != nil ? layer.presentation()?.bounds : nil) ?? layer.bounds
            view.frame = rect
            animate(layer, "position", to: NSValue(point: layer.position), using: animation?.copy() as? CABasicAnimation, from: NSValue(point: position))
            animate(layer, "bounds", to: NSValue(rect: layer.bounds), using: animation?.copy() as? CABasicAnimation, from: NSValue(rect: bounds))
        }
        static func opacity(_ view: NSView, to value: Float, using animation: CABasicAnimation?) {
            let active = view.layer?.animation(forKey: "opacity") != nil
            if Float(view.alphaValue) == value, !active { return }
            let start = (active ? view.layer?.presentation()?.opacity : nil) ?? Float(view.alphaValue)
            view.alphaValue = CGFloat(value)
            if let layer = view.layer { animate(layer, "opacity", to: value, using: animation, from: start) }
        }
    }
    static let panelSize = NSSize(width: 960, height: 650)
    static let corner = Surface.windowRadius
    static let searchHeight: CGFloat = 56
    static let filterHeight: CGFloat = 40
    static let toolsHeight = filterHeight
    static let footerHeight: CGFloat = 44
    static let rowHeight: CGFloat = 50
    static var accent: NSColor { AppearancePreferences.shared.accent }
    static func glassTint(dark: Bool) -> NSColor {
        let level: CGFloat = dark ? 0.09 : 0.97
        return NSColor(srgbRed: level, green: level, blue: level, alpha: 1)
    }
    private static let matchInk = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.77, green: 0.92, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0, green: 0.18, blue: 0.42, alpha: 1)
    }
    static func accentText(_ view: NSView) -> NSColor { matchInk }
    static func dark(_ view: NSView) -> Bool {
        view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
    static func pixel(_ view: NSView) -> CGFloat { 1 / (view.window?.backingScaleFactor ?? 2) }
    static func place(_ view: NSView, _ frame: NSRect) {
        if view.frame != frame { view.frame = frame }
    }
    static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight) -> NSImage {
        if let image = FunctionalIcons.image(name) { return image }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "questionmark.square", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: size, height: size))
        return image.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight)) ?? image
    }
    static let filterCorner: CGFloat = 14
    static func label(_ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.cell?.usesSingleLineMode = true
        return label
    }
    static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
}

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// A passive backing plate never intercepts a row or button's native hit testing.
final class TintPlate: FlippedView {
    enum Finish { case flat, window, control, selection }
    let radius: CGFloat
    let finish: Finish
    let color: (NSView) -> NSColor
    init(radius: CGFloat, finish: Finish = .flat, color: @escaping (NSView) -> NSColor) {
        self.radius = radius; self.finish = finish; self.color = color
        super.init(frame: .zero); wantsLayer = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        guard !bounds.isEmpty else { return }
        let fill = color(self)
        let liveWindow = finish == .window && fill.alphaComponent < 1
        // Dark glass needs the same tint over the bright rim as over the interior.
        // In light mode leave one physical pixel of the native highlight exposed.
        let inset: CGFloat = liveWindow && !Theme.dark(self) ? Theme.pixel(self) : 0
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: radius - inset, yRadius: radius - inset)
        fill.setFill(); path.fill()
        if liveWindow { return }
        guard finish != .flat, bounds.width > 1, bounds.height > 1 else { return }
        // Keep highlights on the shared backing plates. Scrolling never creates a blur per cell.
        let dark = Theme.dark(self), contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if !contrast, finish != .window {
            let glow: CGFloat = finish == .control ? (dark ? 0.06 : 0.16) : 0.038
            NSGradient(starting: .white.withAlphaComponent(dark ? glow : glow * 2),
                       ending: .white.withAlphaComponent(0))?.draw(in: path, angle: 90)
        }
        let width: CGFloat = contrast ? 1.5 : (finish == .selection ? 0.65 : 1)
        let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: width, dy: width), xRadius: max(0, radius - width), yRadius: max(0, radius - width))
        path.append(inner); path.windingRule = .evenOdd
        if contrast {
            NSColor.labelColor.withAlphaComponent(0.65).setFill(); path.fill()
        } else {
            let strength: CGFloat = finish == .selection ? 0.55 : 1
            let edge: NSColor = dark || finish == .control ? .white : .black
            let stops: [CGFloat] = finish == .control ? [0.58, 0.13, 0.06, 0.4] : dark ? [0.36, 0.12, 0.055, 0.22] : [0.14, 0.065, 0.09, 0.18]
            NSGradient(colors: stops.map { edge.withAlphaComponent($0 * strength) })?.draw(in: path, angle: 65)
        }
    }
}

final class SeparatorView: NSView {
    override func draw(_ dirtyRect: NSRect) { NSColor.separatorColor.setFill(); bounds.fill() }
}

// Center the visible glyphs, not NSTextField's line box and top inset.
// Core Text also accounts for the fallback font used for Chinese titles.
final class FilterTitleView: NSView {
    var stringValue = "" { didSet { if stringValue != oldValue { rebuild() } } }
    var font: NSFont? { didSet { rebuild() } }
    var textColor: NSColor = Theme.Ink.glassDetail { didSet { needsDisplay = true } }
    private var line: CTLine?
    private var ink = CGRect.zero
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    private func rebuild() {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 13.5, weight: .medium),
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: stringValue, attributes: attributes))
        self.line = line; ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let line, !ink.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState(); defer { context.restoreGState() }
        textColor.setFill(); context.textMatrix = .identity
        context.textPosition = CGPoint(x: bounds.midX - ink.midX, y: bounds.midY - ink.midY)
        CTLineDraw(line, context)
    }
}

// Animate only the backing layer's presentation. Native tracking and hit areas stay fixed.
class PanelButton: NSButton {
    func installHoverTracking() {
        // AppKit tracks the visible portion through scrolling, resizing and reuse.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func keyDown(with event: NSEvent) {
        if isEnabled, [36, 49, 76].contains(event.keyCode), event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            if !event.isARepeat { performClick(nil) }
        } else { super.keyDown(with: event) }
    }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled, !Theme.Motion.reduced, let layer else { super.mouseDown(with: event); return }
        let pressed = Theme.Motion.centeredTransform(for: layer, scale: 0.96)
        let active = layer.animation(forKey: "buttonPress") != nil || layer.animation(forKey: "buttonPressRelease") != nil
        let down = Theme.Motion.basic(Theme.Motion.press, .easeOut)
        down.keyPath = "transform"
        down.fromValue = (active ? layer.presentation()?.transform : nil) ?? CATransform3DIdentity
        down.toValue = pressed; down.isRemovedOnCompletion = false; down.fillMode = .forwards
        layer.removeAnimation(forKey: "buttonPressRelease")
        layer.add(down, forKey: "buttonPress")
        super.mouseDown(with: event)
        releasePress()
    }
    func releasePress() {
        guard let layer, layer.animation(forKey: "buttonPress") != nil else { return }
        let from = layer.presentation()?.transform ?? Theme.Motion.centeredTransform(for: layer, scale: 0.96)
        layer.removeAnimation(forKey: "buttonPress")
        guard !Theme.Motion.reduced else { return }
        let release = Theme.Motion.chip
        release.keyPath = "transform"; release.fromValue = from
        release.toValue = CATransform3DIdentity
        layer.add(release, forKey: "buttonPressRelease")
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: Theme.filterCorner, yRadius: Theme.filterCorner).fill()
    }
}

class ChromeButton: PanelButton {
    enum Style { case filter, plain, primary, tonal }
    let chromeStyle: Style
    var active = false { didSet { if active != oldValue { updateFilterText(); needsDisplay = true } } }
    var hovered = false { didSet { normalLabel.textColor = hovered ? .labelColor : Theme.Ink.glassDetail; needsDisplay = true } }
    var onPress: (() -> Void)?
    var trailingSymbol: NSImage?
    var leadingSymbol: NSImage? { didSet { filterIcon.image = leadingSymbol; needsLayout = true; needsDisplay = true } }
    private let filterIcon = NSImageView()
    var textTint: NSColor?
    private let normalLabel = FilterTitleView()
    private let activeLabel = FilterTitleView()
    init(_ title: String, style: Style, size: CGFloat, weight: NSFont.Weight) {
        chromeStyle = style
        super.init(frame: .zero)
        self.title = title; font = .systemFont(ofSize: size, weight: weight)
        isBordered = false; bezelStyle = .regularSquare; setButtonType(.momentaryChange)
        target = self; action = #selector(pressed)
        installHoverTracking()
        if style == .filter {
            filterIcon.imageScaling = .scaleProportionallyUpOrDown; addSubview(filterIcon)
            for label in [normalLabel, activeLabel] {
                label.stringValue = title; label.font = font; label.wantsLayer = true; addSubview(label)
            }
            activeLabel.alphaValue = 0
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func refreshColors() {
        normalLabel.stringValue = title; activeLabel.stringValue = title
        activeLabel.textColor = Theme.accentText(self); needsDisplay = true
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshColors() }
    override var acceptsFirstResponder: Bool { isEnabled && NSApp.isFullKeyboardAccessEnabled }
    @objc private func pressed() { onPress?() }
    override func mouseEntered(with event: NSEvent) {
        // hitTest takes the point in the superview's coordinates, even for a flipped content view.
        guard let content = window?.contentView, let parent = content.superview,
              let hit = content.hitTest(parent.convert(event.locationInWindow, from: nil)),
              hit === self || hit.isDescendant(of: self) else { hovered = false; return }
        hovered = true
    }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func layout() {
        super.layout()
        if chromeStyle == .filter {
            let padding: CGFloat = leadingSymbol == nil ? 10 : 16
            let inset: CGFloat = leadingSymbol == nil ? padding : 39
            filterIcon.frame = NSRect(x: 16, y: (bounds.height - 17) / 2, width: 17, height: 17)
            [normalLabel, activeLabel].forEach { $0.frame = NSRect(x: inset, y: 0, width: max(0, bounds.width - inset - padding), height: bounds.height) }
        }
    }
    private func updateFilterText() {
        guard chromeStyle == .filter else { return }
        let animation = window?.isVisible == true ? Theme.Motion.basic(Theme.Motion.crossfade) : nil
        Theme.Motion.opacity(normalLabel, to: active ? 0 : 1, using: animation)
        Theme.Motion.opacity(activeLabel, to: active ? 1 : 0, using: animation?.copy() as? CABasicAnimation)
    }
    override func draw(_ dirtyRect: NSRect) {
        let pressed = cell?.isHighlighted == true
        var color: NSColor = hovered ? .labelColor : Theme.Ink.glassDetail
        switch chromeStyle {
        case .filter:
            activeLabel.textColor = Theme.accentText(self)
            if isEnabled && (pressed || (!active && hovered)) {
                (pressed ? Theme.Control.pressed : Theme.Control.rowHover).setFill()
                NSBezierPath(roundedRect: bounds, xRadius: Theme.filterCorner, yRadius: Theme.filterCorner).fill()
            }
            filterIcon.contentTintColor = active ? Theme.accentText(self) : (hovered ? .labelColor : Theme.Ink.glassDetail)
            return
        case .primary:
            let accent = Theme.accent
            let fill = pressed ? accent.blended(withFraction: 0.08, of: .black)! : hovered ? accent.blended(withFraction: 0.06, of: .white)! : accent
            fill.setFill(); NSBezierPath(roundedRect: bounds, xRadius: Theme.Surface.controlRadius, yRadius: Theme.Surface.controlRadius).fill()
            color = AppearancePreferences.foreground(on: fill)
        case .tonal:
            let base = active ? Theme.accent : Theme.neutral(0.88, 0.24)
            let fill = hovered || pressed ? base.blended(withFraction: pressed ? 0.13 : 0.07, of: AppearancePreferences.foreground(on: base))! : base
            fill.setFill(); NSBezierPath(roundedRect: bounds, xRadius: Theme.Surface.controlRadius, yRadius: Theme.Surface.controlRadius).fill()
            let ink = AppearancePreferences.foreground(on: fill).withAlphaComponent(isEnabled ? 1 : 0.4)
            let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center; paragraph.lineBreakMode = .byTruncatingMiddle
            let textSize = (title as NSString).size(withAttributes: [.font: font!])
            (title as NSString).draw(in: NSRect(x: 8, y: (bounds.height - textSize.height) / 2, width: max(0, bounds.width - 16), height: textSize.height + 1), withAttributes: [.font: font!, .foregroundColor: ink, .paragraphStyle: paragraph])
            return
        case .plain:
            if isEnabled && (hovered || pressed) {
                (pressed ? Theme.Control.pressed : Theme.Control.rowHover).setFill()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 2), xRadius: Theme.filterCorner, yRadius: Theme.filterCorner).fill()
            }
        }
        let textSize = (title as NSString).size(withAttributes: [.font: font!])
        let extra: CGFloat = trailingSymbol == nil ? 0 : 16
        let x = (bounds.width - textSize.width - extra) / 2
        color = textTint ?? color
        (title as NSString).draw(at: NSPoint(x: x, y: (bounds.height - textSize.height) / 2), withAttributes: [.font: font!, .foregroundColor: isEnabled ? color : color.withAlphaComponent(0.4)])
        if let trailingSymbol {
            let rect = NSRect(x: x + textSize.width + 6, y: (bounds.height - 10) / 2, width: 10, height: 10)
            let tinted = trailingSymbol.copy() as! NSImage
            tinted.lockFocus(); color.set(); NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop); tinted.unlockFocus()
            tinted.draw(in: rect)
        }
    }
}
