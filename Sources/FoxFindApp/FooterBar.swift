import AppKit
import QuartzCore
import FoxFindCore

final class KeyHint: FlippedView {
    let label = Theme.label(11.5, .regular, Theme.Ink.glassDetail)
    let cap = FilterTitleView()
    private let keyFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    private var capWidth: CGFloat { max(28, Theme.textWidth(cap.stringValue, font: keyFont) + 10) }
    // NSTextField draws its text two points inside each edge. Space the visible ink.
    private static let labelInset: CGFloat = 2, gap: CGFloat = 6
    var desiredWidth: CGFloat { capWidth + Self.gap + label.intrinsicContentSize.width }
    var key: String { didSet { if oldValue != key { updateKey() } } }
    private func updateKey() {
        cap.stringValue = key.replacingOccurrences(of: "⌘", with: "⌘\u{2009}")
        label.setAccessibilityLabel("\(label.stringValue) \(key)")
        needsLayout = true
    }
    func localize(_ text: String) { label.stringValue = text; updateKey() }
    init(_ key: String, _ text: String) {
        self.key = key; super.init(frame: .zero)
        cap.font = keyFont; cap.wantsLayer = true; cap.layer?.cornerRadius = 6; cap.layer?.cornerCurve = .continuous
        cap.setAccessibilityElement(false); addSubview(cap); addSubview(label)
        label.stringValue = text; updateKey(); refreshColors()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refreshColors() }
    private func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            cap.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.09).cgColor
        }
    }
    override func layout() {
        super.layout()
        cap.frame = NSRect(x: 0, y: bounds.midY - 10, width: capWidth, height: 20)
        let size = label.intrinsicContentSize
        label.frame = NSRect(x: capWidth + Self.gap - Self.labelInset, y: bounds.midY - size.height / 2,
                             width: size.width + 2 * Self.labelInset, height: size.height)
    }
}

final class FooterBar: FlippedView {
    enum Context { case files, application, calculation, link, conversations }
    var context: Context = .files { didSet { if context != oldValue { localize() } } }
    private let toast = Theme.label(11.5, .regular, .labelColor)
    private var toastTimer: Timer?
    private var toastContent: (ToastKind, String)?
    private let status = Theme.label(11.5, .regular, Theme.Ink.glassDetail)
    private let hints = [KeyHint("↩", L10n.text("hint.open")), KeyHint("⌘Y", L10n.text("hint.preview"))]
    let actions = ChromeButton("", style: .plain, size: 11.5, weight: .regular)
    private let actionHint = KeyHint("⌘K", L10n.text("hint.actions"))
    let settings = ToolbarButton(symbol: "gearshape")
    var onSettings: (() -> Void)?
    var onActions: (() -> Void)?
    let collectionButton = ToolbarButton(symbol: "tray")
    var onCollection: (() -> Void)?
    var collectionCount = 0 { didSet { updateCollection() } }
    private func updateCollection() {
        collectionButton.isHidden = collectionCount == 0
        collectionButton.title = L10n.local("已收集 \(collectionCount)", "Collected \(collectionCount)")
        collectionButton.setAccessibilityLabel(collectionButton.title)
        collectionButton.toolTip = L10n.local("打开收集篮 · 跨多次搜索暂存文件与摘录 · ⌘⇧B", "Open collection · Keep files and excerpts across searches · ⇧⌘B")
        needsLayout = true
    }
    private let syntax = KeyHint("⌘/", L10n.text("hint.help"))
    var spacePreview = false { didSet { updatePreviewKey() } }
    var previewKey: String { spacePreview ? L10n.text("hint.space") : "⌘Y" }
    private func updatePreviewKey() { hints[1].key = previewKey; needsLayout = true }
    var warning = false { didSet { status.textColor = warning ? .systemOrange : Theme.Ink.glassDetail; needsLayout = true } }
    var statusHelp = "" { didSet { if oldValue != statusHelp { updateHelp() } } }
    var text = "" {
        didSet {
            compactRanking = nil
            if text != oldValue { status.stringValue = text; updateHelp(); needsLayout = true }
        }
    }
    private var compactRanking: String? { didSet { if oldValue != compactRanking { needsLayout = true } } }
    func prioritizeRanking(total: Int, sorted: Int) {
        let count = Presentation.countText(total), prefix = Presentation.countText(sorted)
        compactRanking = L10n.local("\(count) 项 · 前 \(prefix) 已排序", "\(count) · first \(prefix) sorted")
    }
    private func updateHelp() {
        status.toolTip = text + (statusHelp.isEmpty ? "" : "\n" + statusHelp)
        status.setAccessibilityHelp(status.toolTip)
    }
    // Hints explain the keyboard controls even when there is no selected result.
    // Action availability remains controlled by the search controller.
    var actionable = false
    override init(frame: NSRect) {
        super.init(frame: frame)
        status.wantsLayer = true; toast.wantsLayer = true; toast.alphaValue = 0
        status.lineBreakMode = .byTruncatingMiddle
        toast.lineBreakMode = .byTruncatingMiddle
        addSubview(status); addSubview(toast); hints.forEach(addSubview); addSubview(syntax); addSubview(actions)
        actions.addSubview(actionHint); actions.toolTip = L10n.text("workspace.actions")
        actions.setAccessibilityLabel(L10n.text("workspace.actions"))
        actions.onPress = { [weak self] in self?.onActions?() }
        addSubview(settings); settings.font = .systemFont(ofSize: 11.5, weight: .medium)
        settings.onPress = { [weak self] in self?.onSettings?() }
        localizeSettings()
        addSubview(collectionButton); collectionButton.onPress = { [weak self] in self?.onCollection?() }; updateCollection()
        actionable = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func showToast(_ kind: ToastKind, value: String, snapshot: Bool = false) {
        toastContent = (kind, value)
        toastTimer?.invalidate()
        toast.stringValue = Presentation.toastText(kind, value: value, chinese: L10n.chinese)
        let wasVisible = (toast.layer?.presentation()?.opacity ?? Float(toast.alphaValue)) > 0
        Theme.Motion.opacity(status, to: 0, using: snapshot ? nil : Theme.Motion.basic(Theme.Motion.toastIn))
        Theme.Motion.opacity(toast, to: 1, using: snapshot ? nil : Theme.Motion.basic(Theme.Motion.toastIn))
        if let layer = toast.layer, !Theme.Motion.reduced {
            Theme.Motion.animate(layer, "transform.translation.y", to: 0, using: snapshot ? nil : Theme.Motion.basic(Theme.Motion.toastIn, .easeOut), from: wasVisible ? nil : Theme.Motion.toastOffset)
        }
        if !snapshot {
            toastTimer = Timer.scheduledTimer(withTimeInterval: Theme.Motion.toastIn + Theme.Motion.toastStay, repeats: false) { [weak self] _ in
                guard let self else { return }
                Theme.Motion.opacity(self.toast, to: 0, using: Theme.Motion.basic(Theme.Motion.toastOut))
                Theme.Motion.opacity(self.status, to: 1, using: Theme.Motion.basic(Theme.Motion.toastOut))
            }
        }
    }
    private func localizeSettings() {
        settings.title = L10n.text("panel.settings")
        settings.setAccessibilityLabel(settings.title)
        settings.toolTip = settings.title + " · ⌘,"
    }
    func localize() {
        localizeSettings()
        updateCollection()
        updatePreviewKey()
        for (hint, key) in zip(hints, ["open", "preview"]) { hint.localize(L10n.text("hint." + key)) }
        if context == .calculation { hints[0].localize(L10n.text("quick.copy")) }
        if context == .application { hints[0].localize(L10n.text("quick.launch")) }
        syntax.localize(L10n.text("hint.help"))
        actionHint.localize(L10n.text("hint.actions")); actions.toolTip = L10n.text("workspace.actions")
        actions.setAccessibilityLabel(L10n.text("workspace.actions"))
        if let (kind, value) = toastContent { toast.stringValue = Presentation.toastText(kind, value: value, chinese: L10n.chinese) }
        needsLayout = true
    }
    deinit { toastTimer?.invalidate() }
    override func layout() {
        super.layout()
        var visibleHints = (context == .calculation || context == .link || context == .application ? [hints[0]] : hints) + [syntax]
        let buttonInset = Theme.Space.small, margin: CGFloat = 28, groupGap: CGFloat = 20
        let actionWidth = actionHint.desiredWidth + 2 * buttonInset
        let center = bounds.midY
        let iconOnly = bounds.width < 760 && collectionCount > 0
        if settings.iconOnly != iconOnly { settings.iconOnly = iconOnly }
        let settingsWidth = iconOnly ? 32 : Theme.textWidth(settings.title, font: settings.font!) + 38
        settings.frame = NSRect(x: bounds.width - margin + buttonInset - settingsWidth, y: center - 15, width: settingsWidth, height: 30)
        actions.frame = NSRect(x: settings.frame.minX - groupGap + 2 * buttonInset - actionWidth, y: center - 15, width: actionWidth, height: 30)
        actionHint.frame = actions.bounds.insetBy(dx: buttonInset, dy: 5)
        let collectionWidth: CGFloat = collectionCount == 0 ? 0 : Theme.textWidth(collectionButton.title, font: collectionButton.font!) + 38
        collectionButton.frame = NSRect(x: margin - buttonInset, y: center - 15, width: collectionWidth, height: 30)
        let statusX = collectionCount == 0 ? margin - 2 : collectionButton.frame.maxX + Theme.Space.small
        let end = actions.frame.minX + buttonInset
        let room = end - statusX - Theme.Space.group
        var available = room - visibleHints.reduce(0) { $0 + $1.desiredWidth }
        var gap = groupGap
        var label = text
        if let compactRanking, Theme.textWidth(text, font: status.font!) + 6 > available - gap * CGFloat(visibleHints.count) {
            label = compactRanking
        }
        // Reserve room for status and toast text, even when a collection is open.
        let required = compactRanking == nil ? 112 : Theme.textWidth(label, font: status.font!) + 6
        while required > available - Theme.Space.control * CGFloat(visibleHints.count), let last = visibleHints.popLast() {
            available += last.desiredWidth
        }
        if !visibleHints.isEmpty { gap = min(groupGap, floor((available - required) / CGFloat(visibleHints.count))) }
        for hint in hints + [syntax] { hint.isHidden = !visibleHints.contains(where: { $0 === hint }) }
        if status.stringValue != label { status.stringValue = label }
        let statusWidth = max(0, available - gap * CGFloat(visibleHints.count))
        var x = statusX + statusWidth + Theme.Space.group
        let height = status.intrinsicContentSize.height
        status.frame = NSRect(x: statusX, y: center - height / 2, width: statusWidth, height: height)
        toast.frame = status.frame
        for hint in visibleHints { hint.frame = NSRect(x: x, y: center - 10, width: hint.desiredWidth, height: 20); x += hint.desiredWidth + gap }
    }
}
