import AppKit

extension L10n {
    static func local(_ zh: String, _ en: String) -> String { chinese ? zh : en }
}

/// Rotate an owned glyph layer, never AppKit's backing layer: AppKit repositions
/// that backing layer during menu tracking and window/layout changes.
final class DropdownChevron: FlippedView {
    let glyph = CAShapeLayer()
    var tint: NSColor = .secondaryLabelColor {
        didSet { glyph.strokeColor = tint.cgColor }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        glyph.fillColor = nil; glyph.strokeColor = tint.cgColor
        glyph.lineWidth = 1.1; glyph.lineCap = .round; glyph.lineJoin = .round
        glyph.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer?.addSublayer(glyph)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glyph.bounds = CGRect(origin: .zero, size: bounds.size)
        glyph.position = CGPoint(x: bounds.midX, y: bounds.midY)
        glyph.contentsScale = window?.backingScaleFactor ?? 2
        let path = CGMutablePath()
        path.move(to: CGPoint(x: bounds.width * 0.2, y: bounds.height * 0.35))
        path.addLine(to: CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.65))
        path.addLine(to: CGPoint(x: bounds.width * 0.8, y: bounds.height * 0.35))
        glyph.path = path
        CATransaction.commit()
    }
    func setExpanded(_ expanded: Bool) {
        Theme.Motion.animate(glyph, "transform.rotation.z", to: expanded ? Double.pi : 0,
                             using: Theme.Motion.reduced ? nil : Theme.Motion.basic(0.16))
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// Quiet controls retain generous hit targets without permanent button blocks.
final class ToolbarButton: ChromeButton {
    enum Selection { case underline, tint, segment }
    var selection: Selection = .tint
    var shortcutHint: String? { didSet { needsLayout = true; needsDisplay = true } }
    var quietHint = false {
        didSet {
            if quietHint && hintLabel == nil { let label = Theme.label(11.5, .regular, Theme.Ink.glassDetail); addSubview(label); hintLabel = label }
            hintLabel?.isHidden = !quietHint; needsLayout = true; needsDisplay = true
        }
    }
    private var hintLabel: NSTextField?
    var shortcutWidth: CGFloat { shortcutHint.map { max(22, Theme.textWidth($0, font: .systemFont(ofSize: 10.5, weight: .medium)) + 10) } ?? 0 }
    var symbolName: String? { didSet { icon.image = symbolName.map { Theme.symbol($0, size: 14, weight: .medium) }; needsLayout = true } }
    var showsChevron = false { didSet { needsLayout = true } }
    var sortWidth: CGFloat { Theme.textWidth(title, font: font!) + 38 }
    var iconFrame: NSRect { icon.frame }
    var iconOnly = false { didSet { needsLayout = true; needsDisplay = true } }
    private let icon = NSImageView()
    let chevron = DropdownChevron(frame: .zero)
    private(set) var menuExpanded = false
    /// Keep native menu keyboard/accessibility behavior, with feedback at its anchor.
    func present(_ menu: NSMenu) {
        MenuIcons.decorate(menu)
        setMenuExpanded(true)
        defer { setMenuExpanded(false) }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height), in: self)
    }
    func setMenuExpanded(_ expanded: Bool) {
        menuExpanded = expanded; needsDisplay = true
        if showsChevron && !iconOnly { chevron.setExpanded(expanded) }
    }
    private(set) var textRect = NSRect.zero
    init(symbol: String? = nil, selection: Selection = .tint) {
        self.selection = selection
        super.init("", style: .plain, size: 12.5, weight: .medium)
        addSubview(icon); addSubview(chevron)
        symbolName = symbol; icon.image = symbol.map { Theme.symbol($0, size: 14, weight: .medium) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        icon.isHidden = symbolName == nil && trailingSymbol == nil; chevron.isHidden = !showsChevron || iconOnly
        if iconOnly {
            icon.frame = NSRect(x: (bounds.width - 18) / 2, y: (bounds.height - 18) / 2, width: 18, height: 18)
            textRect = .zero
        } else {
            let prefix: CGFloat = shortcutHint != nil ? shortcutWidth + 8 : symbolName == nil ? 0 : 22
            let suffix: CGFloat = trailingSymbol != nil ? 18 : showsChevron ? 14 : 0
            let available = max(0, bounds.width - 16 - prefix - suffix)
            let textWidth = min(available, Theme.textWidth(title, font: font!))
            let x = (bounds.width - textWidth - prefix - suffix) / 2
            if let trailingSymbol {
                icon.image = trailingSymbol
                icon.frame = NSRect(x: x + textWidth + 5, y: bounds.midY - 6, width: 12, height: 12)
            } else {
                icon.frame = NSRect(x: x, y: (bounds.height - 16) / 2, width: 16, height: 16)
            }
            let height = (title as NSString).size(withAttributes: [.font: font!]).height
            textRect = NSRect(x: x + prefix, y: (bounds.height - height) / 2, width: textWidth, height: height + 1)
            hintLabel?.stringValue = title; hintLabel?.font = font
            hintLabel?.frame = NSRect(x: textRect.minX, y: (bounds.height - 16) / 2, width: textWidth + 4, height: 16)
            chevron.frame = NSRect(x: textRect.maxX + 5, y: (bounds.height - 8) / 2, width: 8, height: 8)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let grouped = selection == .segment
        let selectedInk = grouped ? NSColor.labelColor : Theme.accentText(self)
        let ink: NSColor = active ? selectedInk : (hovered ? .labelColor : Theme.Ink.glassDetail)
        let pressed = isEnabled && (menuExpanded || cell?.isHighlighted == true)
        if (active && selection == .tint) || (isEnabled && hovered) || pressed {
            let alpha: CGFloat = pressed ? (active ? 0.24 : 0.15) : active ? (hovered ? 0.18 : 0.13) : 0.065
            (active ? selectedInk : NSColor.labelColor).withAlphaComponent(alpha).setFill()
            let radius = grouped ? Theme.Surface.controlRadius : Theme.filterCorner
            let rect = bounds.insetBy(dx: grouped ? 2 : 1, dy: grouped ? 4 : 2)
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        }
        if active && selection == .underline {
            selectedInk.setFill()
            NSBezierPath(roundedRect: NSRect(x: 12, y: bounds.height - 3, width: bounds.width - 24, height: 2), xRadius: 1, yRadius: 1).fill()
        }
        let color = isEnabled ? ink : ink.withAlphaComponent(ink.alphaComponent * 0.4)
        hintLabel?.textColor = color
        icon.contentTintColor = color; chevron.tint = color
        if let shortcutHint {
            let rect = NSRect(x: textRect.minX - shortcutWidth - 8, y: (bounds.height - 20) / 2, width: shortcutWidth, height: 20)
            NSColor.labelColor.withAlphaComponent(0.09).setFill(); NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            let font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
            let size = (shortcutHint as NSString).size(withAttributes: [.font: font])
            (shortcutHint as NSString).draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: [.font: font, .foregroundColor: color])
        }
        if !iconOnly && !quietHint {
            let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center; paragraph.lineBreakMode = .byTruncatingMiddle
            (title as NSString).draw(in: textRect, withAttributes: [.font: font!, .foregroundColor: color, .paragraphStyle: paragraph])
        }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { !isHidden && bounds.contains(convert(point, from: superview)) ? self : nil }
}

final class SearchToolsBar: FlippedView {
    let match = ToolbarButton(symbol: "text.magnifyingglass")
    var onMatch: (() -> Void)?
    let scope = ToolbarButton(symbol: "folder"), refine = ToolbarButton(symbol: "slider.horizontal.3")
    let more = ToolbarButton(symbol: "ellipsis")
    let list = ToolbarButton(symbol: "list.bullet", selection: .segment), grid = ToolbarButton(symbol: "square.grid.2x2", selection: .segment)
    var sortControl: ToolbarButton? {
        didSet {
            oldValue?.removeFromSuperview()
            if let sortControl { addSubview(sortControl, positioned: .below, relativeTo: list) }
            needsLayout = true
        }
    }
    private let viewModePlate = TintPlate(radius: Theme.filterCorner) { _ in NSColor.labelColor.withAlphaComponent(0.09) }
    private let viewModeThumb = TintPlate(radius: Theme.Surface.controlRadius, finish: .control) { _ in Theme.Surface.thumb }
    private let iconWidth: CGFloat = 32, gap: CGFloat = 2, rightInset: CGFloat = 14
    var preferredWidth: CGFloat {
        // Six icons, with no gap between the two view-mode segments.
        6 * iconWidth + 4 * gap + rightInset + (sortControl.map { $0.sortWidth + gap } ?? 0)
    }
    var onMode: ((SearchMode) -> Void)?
    var onScope: (() -> Void)?, onRefine: (() -> Void)?, onMore: (() -> Void)?
    var mode: SearchMode = .combined { didSet { localize() } }
    var folder: String? { didSet { localize() } }
    var contextFolder: String? { didSet { if oldValue != contextFolder { localize() } } }
    var refinement = AssetRefinement() { didSet { localize() } }
    var gridMode = false { didSet {
        guard gridMode != oldValue else { return }
        refreshColors()
        placeThumb(animated: window?.isVisible == true && !Theme.Motion.reduced)
    } }
    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(viewModePlate); addSubview(viewModeThumb)
        for button in [scope, refine, match, list, grid, more] {
            button.iconOnly = true; addSubview(button)
        }
        match.onPress = { [weak self] in self?.onMatch?() }
        scope.onPress = { [weak self] in self?.onScope?() }; refine.onPress = { [weak self] in self?.onRefine?() }
        more.onPress = { [weak self] in self?.onMore?() }
        localize()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func refreshColors() {
        match.active = mode != .combined
        scope.active = contextFolder != nil || folder != nil; refine.active = refinement.active
        list.active = !gridMode; grid.active = gridMode
        list.state = gridMode ? .off : .on; grid.state = gridMode ? .on : .off
        ([match, scope, refine, list, grid, more]).forEach { $0.refreshColors(); $0.needsLayout = true }
        viewModePlate.needsDisplay = true
    }
    func localize() {
        let key = mode == .combined ? "combined" : mode == .names ? "names" : "contents"
        match.title = L10n.text("tools.method", L10n.text("tools." + key))
        match.toolTip = match.title + "\n" + L10n.text("tools." + key + "Help")
        scope.title = (contextFolder ?? folder).map { URL(fileURLWithPath: $0).lastPathComponent } ?? L10n.text("project.all")
        scope.toolTip = L10n.text("filter.location") + "\n" + (contextFolder ?? folder ?? L10n.text("tools.locationHelp"))
        let count = (refinement.media == .all ? 0 : 1) + (refinement.tag.isEmpty ? 0 : 1) + (refinement.minWidth == nil ? 0 : 1) + (refinement.minHeight == nil ? 0 : 1) + (refinement.hasCaptureFilter ? 1 : 0)
        refine.title = count == 0 ? L10n.text("tools.filters") : L10n.text("tools.filterCount", String(count))
        var conditions: [String] = []
        if refinement.media != .all { conditions.append(refinement.media.title) }
        if !refinement.tag.isEmpty { conditions.append(L10n.text("asset.tags") + ": " + refinement.tag) }
        if let width = refinement.minWidth { conditions.append(L10n.text("workspace.widthOver", String(width - 1))) }
        if let height = refinement.minHeight { conditions.append(L10n.text("workspace.heightOver", String(height - 1))) }
        if refinement.hasCaptureFilter { conditions.append(refinement.captureDescription) }
        refine.toolTip = refine.title + "\n" + (conditions.isEmpty ? L10n.text("tools.filterHelp") : conditions.joined(separator: " · "))
        list.title = L10n.text("asset.list"); grid.title = L10n.text("asset.grid"); more.title = L10n.text("tools.more")
        for button in [list, grid] { button.toolTip = button.title }
        more.toolTip = L10n.text("tools.moreHelp")
        for button in [match, scope, refine, list, grid, more] {
            button.setAccessibilityLabel(button.title); button.setAccessibilityHelp(button.toolTip)
        }
        refreshColors()
    }
    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }
        var x = bounds.width - preferredWidth
        let controls: [ToolbarButton?] = [scope, refine, match, sortControl, list, grid, more]
        for case let button? in controls {
            let width = button === sortControl ? button.sortWidth : iconWidth
            button.frame = NSRect(x: x, y: bounds.midY - 16, width: width, height: 32)
            x += width + (button === list ? 0 : gap)
        }
        viewModePlate.frame = list.frame.union(grid.frame).insetBy(dx: 0, dy: 2)
        placeThumb(animated: false)
    }
    private func placeThumb(animated: Bool) {
        let frame = (gridMode ? grid : list).frame
        guard !frame.isEmpty else { return }
        let rect = frame.insetBy(dx: 2, dy: 4)
        guard rect != viewModeThumb.frame else { return }
        Theme.Motion.frame(viewModeThumb, to: rect, using: animated ? Theme.Motion.chip : nil)
    }
}
