import AppKit
import QuartzCore

final class SearchEditor: NSTextView {
    var handleKey: ((NSEvent) -> Bool)?
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), handleKey?(event) == true { return }
        super.keyDown(with: event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !hasMarkedText(), handleKey?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

// Center the text cell and its field editor in the same line box. The stock
// borderless cell aligns to its top inset, which shifts Chinese text upward.
final class CenteredSearchCell: NSTextFieldCell {
    override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
        let text = super.setUpFieldEditorAttributes(textObj)
        // AppKit reapplies field-editor traits when editing begins, so set the
        // query-specific behavior here rather than only during view creation.
        if #available(macOS 15.0, *), let editor = text as? NSTextView { editor.writingToolsBehavior = .none }
        return text
    }
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var result = super.drawingRect(forBounds: rect)
        let height = ceil(NSLayoutManager().defaultLineHeight(for: font ?? .systemFont(ofSize: 21)))
        result.origin.y = rect.midY - height / 2
        result.size.height = height
        return result
    }
    override func select(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {
        super.select(withFrame: drawingRect(forBounds: rect), in: view, editor: editor, delegate: delegate, start: start, length: length)
    }
    override func edit(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: drawingRect(forBounds: rect), in: view, editor: editor, delegate: delegate, event: event)
    }
}

final class SearchIconButton: PanelButton {
    private let icon = NSImageView()
    private var tracking: NSTrackingArea?
    private var hovered = false
    private let symbolSize: CGFloat
    var active = false { didSet { if active != oldValue { updateAppearance() } } }
    var symbolName: String { didSet { if symbolName != oldValue { updateAppearance() } } }
    var onPress: (() -> Void)?
    init(symbol: String, size: CGFloat) {
        self.symbolName = symbol
        self.symbolSize = size
        super.init(frame: .zero)
        title = ""; isBordered = false; setButtonType(.momentaryChange)
        target = self; action = #selector(pressed)
        icon.imageScaling = .scaleProportionallyUpOrDown; icon.imageAlignment = .alignCenter
        addSubview(icon)
        updateAppearance()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { isEnabled && !isHidden && alphaValue > 0 }
    @objc private func pressed() { onPress?() }
    private func updateAppearance() {
        icon.image = Theme.symbol(symbolName, size: symbolSize, weight: active ? .medium : .regular)
        icon.contentTintColor = active ? Theme.accent : (hovered ? .labelColor : .secondaryLabelColor)
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        icon.frame = NSRect(x: (bounds.width - 20) / 2, y: (bounds.height - 20) / 2, width: 20, height: 20)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isEnabled, !isHidden, alphaValue > 0 else { return nil }
        return NSPointInRect(convert(point, from: superview), bounds) ? self : nil
    }
    override func draw(_ dirtyRect: NSRect) {
        if active {
            Theme.accent.withAlphaComponent(hovered ? 0.20 : 0.14).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: Theme.filterCorner, yRadius: Theme.filterCorner).fill()
        } else if hovered || cell?.isHighlighted == true {
            NSColor.labelColor.withAlphaComponent(cell?.isHighlighted == true ? 0.12 : 0.06).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: Theme.filterCorner, yRadius: Theme.filterCorner).fill()
        }
        if window?.firstResponder === self {
            Theme.accentText(self).setStroke()
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: Theme.filterCorner - 1, yRadius: Theme.filterCorner - 1)
            ring.lineWidth = 2; ring.stroke()
        }
    }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!); super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; updateAppearance() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateAppearance() }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return super.resignFirstResponder() }
}

private final class PassiveProgressIndicator: NSProgressIndicator {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class SearchField: FlippedView, NSTextFieldDelegate {
    let input = NSTextField()
    let editor = SearchEditor()
    private let glass = NSImageView()
    let clear = SearchIconButton(symbol: "xmark.circle.fill", size: 18)
    let pin = SearchIconButton(symbol: "pin", size: 15)
    private let progress = PassiveProgressIndicator()
    private var selectionObserver: NSObjectProtocol?
    private var clearVisible = false, progressVisible = false
    var onSelectionChange: (() -> Void)?
    var onChange: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    var onPin: (() -> Void)?
    var pinned = false {
        didSet {
            guard pinned != oldValue else { return }
            pin.active = pinned
            pin.symbolName = pinned ? "pin.fill" : "pin"
            localizePin()
        }
    }
    var indexing = false { didSet { updateAccessory() } }
    var text: String {
        get { input.stringValue }
        set { input.stringValue = newValue; updateAccessory() }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        glass.image = Theme.symbol("magnifyingglass", size: 19, weight: .medium)
        glass.contentTintColor = .secondaryLabelColor
        input.cell = CenteredSearchCell(textCell: "")
        input.isEditable = true; input.isSelectable = true
        input.font = .systemFont(ofSize: 21, weight: .regular); input.textColor = .labelColor
        input.isBordered = false; input.drawsBackground = false; input.focusRingType = .none
        input.cell?.isScrollable = true; input.cell?.usesSingleLineMode = true
        input.lineBreakMode = .byClipping
        input.delegate = self
        editor.isFieldEditor = true
        // Queries are literal input. Do not start the system rewriting UI while
        // focusing a search field or changing the result presentation.
        if #available(macOS 15.0, *) { editor.writingToolsBehavior = .none }
        editor.textContainerInset = .zero; editor.textContainer?.lineFragmentPadding = 0
        selectionObserver = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: editor, queue: .main) { [weak self] _ in self?.onSelectionChange?() }
        editor.handleKey = { [weak self] event in self?.onKey?(event) ?? false }
        clear.onPress = { [weak self] in self?.clearText() }
        pin.onPress = { [weak self] in self?.onPin?() }
        progress.style = .spinning; progress.controlSize = .small; progress.isDisplayedWhenStopped = false
        [clear, progress].forEach { $0.wantsLayer = true; $0.alphaValue = 0 }
        [glass, input, clear, pin, progress].forEach(addSubview)
        localize(); updateAccessory()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func localizePin() {
        let label = pinned
            ? L10n.local("取消钉住窗口", "Unpin Window")
            : L10n.local("钉住窗口", "Pin Window")
        let help = pinned
            ? L10n.local("已钉住 · 切换应用时保持显示 · ⌘⇧P", "Pinned · Stay open when switching apps · ⇧⌘P")
            : L10n.local("钉住窗口 · 切换应用时保持显示，方便拖放对照 · ⌘⇧P", "Pin window · Stay open when switching apps for drag and drop · ⇧⌘P")
        pin.setAccessibilityLabel(label); pin.toolTip = help
    }
    func localize() {
        input.placeholderAttributedString = NSAttributedString(string: L10n.text("placeholder"), attributes: [.font: input.font!, .foregroundColor: NSColor.secondaryLabelColor])
        clear.toolTip = L10n.local("清除搜索", "Clear Search"); clear.setAccessibilityLabel(clear.toolTip)
        localizePin()
        input.setAccessibilityLabel(L10n.local("搜索文件与内容", "Search files and content"))
    }
    override func layout() {
        super.layout()
        glass.frame = NSRect(x: 21, y: bounds.midY - 11, width: 22, height: 22)
        pin.frame = NSRect(x: bounds.width - 48, y: bounds.midY - 16, width: 32, height: 32)
        clear.frame = NSRect(x: pin.frame.minX - 34, y: bounds.midY - 16, width: 32, height: 32)
        input.frame = NSRect(x: 53, y: bounds.midY - 21, width: max(0, clear.frame.minX - 61), height: 42)
        progress.frame = NSRect(x: clear.frame.midX - 8, y: bounds.midY - 8, width: 16, height: 16)
    }
    func focus(selectAll: Bool = false) {
        guard let window else { return }
        if input.currentEditor() == nil || input.currentEditor() !== window.firstResponder { window.makeFirstResponder(input) }
        if selectAll { input.selectText(nil) }
    }
    deinit { if let selectionObserver { NotificationCenter.default.removeObserver(selectionObserver) } }
    func controlTextDidEndEditing(_ obj: Notification) { onSelectionChange?() }
    func controlTextDidChange(_ obj: Notification) { updateAccessory(); onChange?() }
    @objc private func clearText() { text = ""; focus(); onChange?() }
    private func accessory(_ view: NSView, visible: Bool) {
        let animate = window?.isVisible == true && !Theme.Motion.reduced
        view.isHidden = false
        Theme.Motion.opacity(view, to: visible ? 1 : 0, using: animate ? Theme.Motion.basic(Theme.Motion.crossfade) : nil)
    }
    private func updateAccessory() {
        let showClear = !indexing && !text.isEmpty
        if clearVisible != showClear { clearVisible = showClear; accessory(clear, visible: showClear) }
        clear.isEnabled = showClear
        if progressVisible != indexing {
            progressVisible = indexing
            if indexing { progress.startAnimation(nil) }
            accessory(progress, visible: indexing)
            if !indexing {
                DispatchQueue.main.asyncAfter(deadline: .now() + Theme.Motion.crossfade) { [weak self] in
                    if self?.indexing == false { self?.progress.stopAnimation(nil) }
                }
            }
        }
    }
}
