import AppKit
import Combine
import QuartzCore
import SwiftUI

#if compiler(>=6.2)
@available(macOS 26.0, *)
private final class WindowGlass: NSGlassEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#endif

struct PanelBackground: NSViewRepresentable {
    var snapshot = false
    var preferences = AppearancePreferences.shared
    var withinWindow = false
    func makeNSView(context: Context) -> PanelSurface {
        let surface = PanelSurface(snapshot: snapshot, preferences: preferences)
        if withinWindow {
            for case let blur as NSVisualEffectView in surface.subviews { blur.blendingMode = .withinWindow }
        }
        return surface
    }
    func updateNSView(_ nsView: PanelSurface, context: Context) {}
}

final class PanelSurface: FlippedView {
    private let effect: NSView?
    private let tint: TintPlate
    private var strengthObservation: AnyCancellable?
    private var strength: Double
    init(snapshot: Bool, preferences: AppearancePreferences = .shared) {
        strength = preferences.strength
        effect = snapshot ? nil : Self.backdrop()
        tint = TintPlate(radius: Theme.corner, finish: .window) { view in
            let dark = Theme.dark(view)
            let alpha = snapshot || Theme.Surface.opaque ? 1 : Theme.Surface.tintOpacity(dark: dark, strength: preferences.strength)
            return Theme.glassTint(dark: dark).withAlphaComponent(alpha)
        }
        super.init(frame: NSRect(origin: .zero, size: Theme.panelSize))
        wantsLayer = true; layer?.cornerRadius = Theme.corner; layer?.cornerCurve = .continuous; layer?.masksToBounds = true
        if let effect {
            effect.setAccessibilityElement(false)
            addSubview(effect)
        }
        addSubview(tint)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        if !snapshot {
            strengthObservation = preferences.$strength.sink { [weak self] value in
                self?.strength = value
                self?.displayOptionsChanged()
            }
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private static func backdrop() -> NSView {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = WindowGlass(frame: .zero)
            glass.style = .clear; glass.cornerRadius = Theme.corner
            return glass
        }
        #endif
        let blur = NSVisualEffectView()
        blur.material = .popover; blur.blendingMode = .behindWindow; blur.state = .active
        let radius = Theme.corner, diameter = 2 * radius + 2
        let mask = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            NSColor.black.setFill(); NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill(); return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch; blur.maskImage = mask
        return blur
    }
    @objc private func displayOptionsChanged() {
        effect?.isHidden = Theme.Surface.opaque || strength == 0
        tint.needsDisplay = true
    }
    override func layout() {
        super.layout()
        if let effect { Theme.place(effect, bounds) }
        Theme.place(tint, bounds)
    }
}

enum PanelSource: String {
    case hotkey, menu, reopen, welcome, settings, indexing, interaction
}

// NSWindow has no public presentation layer. NSAnimation keeps alphaValue at the
// displayed value, allowing a reversal to start from that exact alpha.
private final class WindowFade: NSAnimation, NSAnimationDelegate {
    weak var window: NSWindow?
    let startAlpha: CGFloat, endAlpha: CGFloat
    var completion: (() -> Void)?
    init(window: NSWindow, target: CGFloat, duration: Double, curve: NSAnimation.Curve, completion: (() -> Void)? = nil) {
        self.window = window; startAlpha = window.alphaValue; endAlpha = target; self.completion = completion
        super.init(duration: duration, animationCurve: curve)
        animationBlockingMode = .nonblocking; frameRate = 60; delegate = self
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var currentProgress: NSAnimation.Progress {
        get { super.currentProgress }
        set {
            super.currentProgress = newValue
            window?.alphaValue = startAlpha + (endAlpha - startAlpha) * CGFloat(currentValue)
        }
    }
    func animationDidEnd(_ animation: NSAnimation) { window?.alphaValue = endAlpha; completion?() }
}

final class SearchPanel: NSPanel {
    let searchController: SearchViewController
    private let activating: Bool
    private(set) var hiding = false
    private var animationGeneration = 0
    private var fade: WindowFade?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { activating }
    init(snapshot: Bool = false, preferences: UserDefaults = .standard, activating: Bool = false) {
        self.activating = activating
        searchController = SearchViewController(snapshot: snapshot, preferences: preferences)
        super.init(contentRect: NSRect(origin: .zero, size: Theme.panelSize), styleMask: activating ? [.borderless] : [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false; hidesOnDeactivate = false; isOpaque = false; backgroundColor = .clear; hasShadow = true
        isReleasedWhenClosed = false
        contentViewController = searchController; delegate = searchController
        searchController.hidePanel = { [weak self] in self?.hide(source: .interaction) }
        if let layer = contentView?.layer {
            let frame = layer.frame; layer.anchorPoint = CGPoint(x: 0.5, y: 0.5); layer.frame = frame
        }
        invalidateShadow()
    }
    func toggle(source: PanelSource = .hotkey) {
        if isVisible && isKeyWindow && !hiding { hide(source: source) } else { show(source: source) }
    }
    func show(source: PanelSource = .interaction) {
        let cold = !isVisible
        if cold {
            let mouse = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
            let size = NSSize(width: min(Theme.panelSize.width, screen.visibleFrame.width - 48), height: min(Theme.panelSize.height, screen.visibleFrame.height - 80))
            let frame = NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: (screen.frame.midY - size.height / 2).rounded(), width: size.width, height: size.height)
            setFrame(frame, display: false)
        }
        if searchController.guide?.active == true, let screen,
           screen.visibleFrame.width >= frame.width + 306 + 18 + 48,
           frame.maxX + 324 > screen.visibleFrame.maxX - 12 {
            setFrameOrigin(NSPoint(x: (screen.visibleFrame.midX - (frame.width + 324) / 2).rounded(), y: frame.minY))
        }
        AppLog.logger.info("panel show source=\(source.rawValue, privacy: .public)")
        animationGeneration += 1; hiding = false; fade?.stop()
        contentView?.layoutSubtreeIfNeeded()
        if let layer = contentView?.layer {
            if cold {
                alphaValue = 0
                let transform = CATransform3DScale(CATransform3DMakeTranslation(0, Theme.Motion.panelInOffset, 0), Theme.Motion.panelInScale, Theme.Motion.panelInScale, 1)
                Theme.Motion.animate(layer, "transform", to: NSValue(caTransform3D: Theme.Motion.reduced ? CATransform3DIdentity : transform), using: nil)
            }
            Theme.Motion.animate(layer, "transform", to: NSValue(caTransform3D: CATransform3DIdentity), using: Theme.Motion.reduced ? nil : Theme.Motion.panelIn)
        }
        orderFrontRegardless(); makeKey()
        searchController.guideOverlay?.needsLayout = true
        searchController.panelWillShow(); searchController.searchField.focus(selectAll: true)
        fade = WindowFade(window: self, target: 1, duration: Theme.Motion.reduced ? Theme.Motion.reducedFade : Theme.Motion.panelInFade, curve: .easeOut)
        fade?.start()
    }
    func hide(source: PanelSource = .interaction) {
        guard isVisible, !hiding else { return }
        AppLog.logger.info("panel hide source=\(source.rawValue, privacy: .public)")
        animationGeneration += 1; let token = animationGeneration
        searchController.aiTopics?.visibilityChanged(false)
        searchController.panelWillHide()
        hiding = true; fade?.stop(); searchController.guideOverlay?.hideDetached(); searchController.inlinePreview.clear(); searchController.results.cancelPress()
        if let layer = contentView?.layer {
            let target = CATransform3DMakeScale(Theme.Motion.panelOutScale, Theme.Motion.panelOutScale, 1)
            Theme.Motion.animate(layer, "transform", to: NSValue(caTransform3D: Theme.Motion.reduced ? CATransform3DIdentity : target), using: Theme.Motion.reduced ? nil : Theme.Motion.basic(Theme.Motion.panelOut, .easeIn))
        }
        fade = WindowFade(window: self, target: 0, duration: Theme.Motion.reduced ? Theme.Motion.reducedFade : Theme.Motion.panelOut, curve: .easeIn) { [weak self] in
            guard let self, self.hiding, self.animationGeneration == token else { return }
            self.orderOut(nil); self.searchController.quickLook.close(returnToOwner: false); self.hiding = false
        }
        fade?.start()
    }
    /// Preserve query, result selection and frame when returning from a tool.
    func restoreFromAuxiliary() {
        animationGeneration += 1; hiding = false; fade?.stop(); alphaValue = 1
        contentView?.layer?.transform = CATransform3DIdentity
        orderFrontRegardless(); makeKey()
        searchController.panelWillShow()
        searchController.searchField.focus(selectAll: false)
    }
    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
            searchController.dismissActions(outside: event.locationInWindow)
        }
        super.sendEvent(event)
    }
    override func keyDown(with event: NSEvent) {
        if !searchController.handleKey(event) { super.keyDown(with: event) }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // AppKit also asks the main window when a sheet or another panel is key.
        // Calling super here traverses SearchEditor and steals that panel's edits.
        guard isKeyWindow, attachedSheet == nil else { return false }
        if !searchController.searchField.editor.hasMarkedText(), searchController.handleKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
}
