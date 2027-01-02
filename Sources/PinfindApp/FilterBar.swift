import AppKit
import PinfindCore

final class FilterBar: FlippedView, NSMenuDelegate {
    static let names = ["all", "folder", "app", "document", "image", "video", "audio", "code", "archive"]
    private static let sortKeys: [SortKey] = [.relevance, .name, .modified, .size]
    private var buttons: [ChromeButton] = []
    private var buttonWidths: [CGFloat] = []
    private let capsule = TintPlate(radius: Theme.filterCorner, finish: .control) { _ in Theme.Surface.thumb }
    private var animateSelection = false
    let conversationsButton = ChromeButton("", style: .filter, size: 13, weight: .medium)
    private(set) var aiSelected = false
    var showsConversations = false {
        didSet {
            needsLayout = true
            if !showsConversations && aiSelected { select(0) }
        }
    }
    let moreButton = ToolbarButton(symbol: "chevron.down")
    let sortButton = ToolbarButton()
    var selectedIndex: Int {
        if aiSelected { return Self.names.count }
        let index = Int(options.kind ?? interpretedKind ?? 0)
        return Self.names.indices.contains(index) ? index : 0
    }
    var onChange: (() -> Void)?
    var onKindChange: (() -> Void)?
    var interpretedKind: UInt8? { didSet { if oldValue != interpretedKind { refresh() } } }
    var onMenuTracking: ((Bool) -> Void)?
    var onSortChange: (() -> Void)?
    var options = SearchOptions() { didSet { refresh() } }
    var isEnabled = true {
        didSet { alphaValue = isEnabled ? 1 : 0.4; (buttons + [sortButton, moreButton, conversationsButton]).forEach { $0.isEnabled = isEnabled } }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(capsule)
        conversationsButton.onPress = { [weak self] in self?.selectConversations() }
        for i in Self.names.indices {
            let button = ChromeButton("", style: .filter, size: 13, weight: .medium)
            button.onPress = { [weak self] in self?.select(i) }
            buttons.append(button); addSubview(button)
        }
        addSubview(conversationsButton)
        sortButton.font = .systemFont(ofSize: 13, weight: .medium)
        sortButton.onPress = { [weak self] in self?.showSortMenu() }
        addSubview(sortButton)
        moreButton.iconOnly = true
        moreButton.onPress = { [weak self] in
            guard let self else { return }
            self.moreButton.present(self.makeTypesMenu())
        }
        addSubview(moreButton); localize()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    static func sortName(_ key: SortKey) -> String {
        switch key { case .relevance: return "relevance"; case .name: return "name"; case .modified: return "modified"; case .size: return "size" }
    }
    func localize() {
        conversationsButton.title = L10n.text("topicsTitle"); conversationsButton.refreshColors()
        conversationsButton.setAccessibilityLabel(conversationsButton.title)
        moreButton.title = L10n.local("更多类型", "More types"); moreButton.setAccessibilityLabel(moreButton.title)
        moreButton.toolTip = moreButton.title
        for (i, button) in buttons.enumerated() {
            button.title = L10n.text("filter." + Self.names[i])
            button.toolTip = button.title + " · ⌘\(i + 1)"; button.setAccessibilityLabel(button.title)
            button.refreshColors()
        }
        buttonWidths = (buttons + [conversationsButton]).map { Theme.textWidth($0.title, font: $0.font!) + 22 }
        capsule.needsDisplay = true; refresh(); needsLayout = true
    }
    private func refresh() {
        let selected = selectedIndex
        for (i, button) in (buttons + [conversationsButton]).enumerated() where button.active != (i == selected) {
            button.active = i == selected
            button.state = button.active ? .on : .off
            animateSelection = !capsule.frame.isEmpty && window?.isVisible == true
        }
        let field = L10n.text("sort." + Self.sortName(options.sort))
        let order = options.ascending ? L10n.local("升序", "Ascending") : L10n.local("降序", "Descending")
        let label = L10n.text("sort.label", field) + (options.sort == .relevance ? "" : " · " + order)
        sortButton.toolTip = label + "\n" + L10n.text("sort.help")
        sortButton.setAccessibilityLabel(label); sortButton.setAccessibilityHelp(L10n.text("sort.help"))
        sortButton.trailingSymbol = Theme.symbol(options.sort == .relevance ? "arrow.up.arrow.down" : options.ascending ? "arrow.up" : "arrow.down", size: 11, weight: .medium)
        if sortButton.title != field {
            sortButton.title = field
            sortButton.superview?.needsLayout = true; superview?.needsLayout = true
        }
        sortButton.needsLayout = true; sortButton.needsDisplay = true; needsLayout = true
    }
    override func layout() {
        super.layout()
        let inset: CGFloat = 14, gap: CGFloat = 2, moreWidth: CGFloat = 32
        var right = bounds.width
        if sortButton.superview === self {
            sortButton.isHidden = aiSelected
            if !aiSelected {
                right -= inset + sortButton.sortWidth
                sortButton.frame = NSRect(x: right, y: bounds.midY - 16, width: sortButton.sortWidth, height: 32)
            }
        }
        let candidates = buttons + (showsConversations ? [conversationsButton] : [])
        conversationsButton.isHidden = !showsConversations
        let available = max(0, right - inset - 8)
        let required = buttonWidths.prefix(candidates.count).reduce(0, +) + gap * CGFloat(candidates.count - 1)
        moreButton.isHidden = required <= available
        var remaining = available - (moreButton.isHidden ? 0 : moreWidth + gap)
        let selected = selectedIndex
        // Reserve the active category first, then place every visible item in shortcut order.
        if candidates.indices.contains(selected) { remaining -= buttonWidths[selected] + gap }
        var x = inset
        for (index, button) in candidates.enumerated() {
            let width = buttonWidths[index]
            button.isHidden = index != selected && width > remaining
            guard !button.isHidden else { continue }
            if index != selected { remaining -= width + gap }
            button.frame = NSRect(x: x, y: bounds.midY - 14, width: width, height: 28)
            x += width + gap
        }
        moreButton.frame = NSRect(x: x, y: bounds.midY - 16, width: moreWidth, height: 32)
        let wasHidden = capsule.isHidden
        capsule.isHidden = !candidates.indices.contains(selected)
        if !capsule.isHidden {
            let target = candidates[selected].frame
            if animateSelection || wasHidden || capsule.frame != target {
                Theme.Motion.frame(capsule, to: target, using: animateSelection && !wasHidden && !Theme.Motion.reduced ? Theme.Motion.chip : nil)
            }
        }
        animateSelection = false
    }
    // Restore the category and file options together without firing a second search.
    func restore(_ search: SavedSearch) {
        aiSelected = search.conversations == true
        options = search.options
    }
    func select(_ index: Int) {
        guard !isHidden, isEnabled, Self.names.indices.contains(index) else { return }
        aiSelected = false
        options.kind = index == 0 ? nil : UInt8(index)
        onKindChange?(); onChange?()
    }
    func selectConversations() {
        guard !isHidden, isEnabled else { return }
        aiSelected = true; options.kind = nil
        onKindChange?(); onChange?()
    }
    func cycle(_ delta: Int) {
        let count = Self.names.count + (showsConversations ? 1 : 0)
        let index = (selectedIndex + delta + count) % count
        if index == Self.names.count { selectConversations() } else { select(index) }
    }
    func showSortMenu() {
        guard isEnabled, !aiSelected else { return }
        sortButton.present(makeSortMenu())
    }
    func makeSortMenu() -> NSMenu {
        let menu = NSMenu(); menu.delegate = self
        for (i, key) in Self.sortKeys.enumerated() {
            let item = NSMenuItem(title: L10n.text("sort." + Self.sortName(key)), action: #selector(sortSelected(_:)), keyEquivalent: "")
            item.tag = i; item.target = self; item.state = options.sort == key ? .on : .off
            menu.addItem(item)
        }
        return menu
    }
    func makeTypesMenu() -> NSMenu {
        let menu = NSMenu(); menu.delegate = self
        for (index, name) in Self.names.enumerated() {
            let item = NSMenuItem(title: L10n.text("filter." + name), action: #selector(typeSelected(_:)), keyEquivalent: "")
            item.target = self; item.tag = index; item.state = selectedIndex == index ? .on : .off
            menu.addItem(item)
        }
        if showsConversations {
            menu.addItem(.separator())
            let topics = NSMenuItem(title: L10n.text("topicsTitle"), action: #selector(topicsSelected), keyEquivalent: "")
            topics.target = self; topics.state = aiSelected ? .on : .off; topics.image = FunctionalIcons.image("face-conversation"); menu.addItem(topics)
        }
        return menu
    }
    @objc private func topicsSelected() { selectConversations() }
    @objc private func typeSelected(_ item: NSMenuItem) { select(item.tag) }
    @objc private func sortSelected(_ item: NSMenuItem) {
        guard isEnabled, !aiSelected, Self.sortKeys.indices.contains(item.tag) else { return }
        let key = Self.sortKeys[item.tag]
        var next = options
        next.ascending = options.sort == key && key != .relevance ? !options.ascending : key == .name
        next.sort = key; options = next; onSortChange?(); onChange?()
    }
    func menuWillOpen(_ menu: NSMenu) { MenuIcons.decorate(menu); onMenuTracking?(true) }
    func menuDidClose(_ menu: NSMenu) { onMenuTracking?(false) }
}
