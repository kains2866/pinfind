import AppKit
import PinfindCore

struct IdleFileItem: Equatable {
    let sourceID: String
    let path: String
    let name: String
    let parentPath: String
    let favoriteForValidation: FileFavorite?
    let isFavorite: Bool
    let isOnline: Bool
}

struct IdleHomeData: Equatable {
    var recentSearches: [SavedSearch] = []
    var files: [IdleFileItem] = []
    var isEmpty: Bool { recentSearches.isEmpty && files.isEmpty }
}

private final class IdleRowButton: PanelButton {
    private let leadingIcon = NSImageView()
    private let titleField = Theme.label(13, .medium, .labelColor)
    private let detailField = Theme.label(11.5, .regular, Theme.Ink.glassDetail)
    private let starIcon = NSImageView()
    private var hovered = false
    private let hasStar: Bool
    private let showsLeadingIcon: Bool
    var onActivate: ((Bool) -> Void)?
    init(title: String, detail: String, icon: NSImage?, iconTint: NSColor? = nil, star: Bool = false, dimmed: Bool = false, tooltip: String) {
        self.hasStar = star
        self.showsLeadingIcon = icon != nil
        super.init(frame: .zero)
        isBordered = false; setButtonType(.momentaryChange)
        target = self; action = #selector(clicked)
        self.title = ""
        installHoverTracking()
        leadingIcon.image = icon
        leadingIcon.imageScaling = .scaleProportionallyUpOrDown
        leadingIcon.imageAlignment = .alignCenter
        if let iconTint { leadingIcon.contentTintColor = iconTint }
        titleField.stringValue = title
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.textColor = dimmed ? Theme.Ink.muted : .labelColor
        detailField.stringValue = detail
        detailField.lineBreakMode = .byTruncatingHead
        detailField.alignment = .right
        detailField.isHidden = detail.isEmpty
        starIcon.image = Theme.symbol("star.fill", size: 11, weight: .medium)
        starIcon.contentTintColor = Theme.accentText(self)
        starIcon.imageAlignment = .alignCenter
        starIcon.isHidden = !star
        [leadingIcon, titleField, detailField, starIcon].forEach(addSubview)
        toolTip = tooltip
        setAccessibilityLabel(detail.isEmpty ? title : "\(title) · \(detail)")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var isFlipped: Bool { true }
    @objc private func clicked() {
        let reveal = NSApp.currentEvent?.modifierFlags.contains(.command) == true
        onActivate?(reveal)
    }
    override func layout() {
        super.layout()
        let iconSpace: CGFloat = showsLeadingIcon ? 36 : 12
        if showsLeadingIcon {
            leadingIcon.frame = NSRect(x: 10, y: (bounds.height - 18) / 2, width: 18, height: 18)
        }
        var trailingEdge = bounds.width - 10
        if hasStar {
            starIcon.frame = NSRect(x: trailingEdge - 14, y: (bounds.height - 14) / 2, width: 14, height: 14)
            trailingEdge -= 20
        }
        var detailWidth: CGFloat = 0
        if !detailField.isHidden {
            detailWidth = min(max(0, (trailingEdge - iconSpace) * 0.40), Theme.textWidth(detailField.stringValue, font: detailField.font!) + 6)
            detailField.frame = NSRect(x: trailingEdge - detailWidth, y: (bounds.height - 16) / 2, width: detailWidth, height: 16)
            trailingEdge -= detailWidth + 8
        }
        titleField.frame = NSRect(x: iconSpace, y: (bounds.height - 18) / 2, width: max(0, trailingEdge - iconSpace), height: 18)
    }
    override func draw(_ dirtyRect: NSRect) {
        if hovered || cell?.isHighlighted == true {
            (cell?.isHighlighted == true ? Theme.Control.pressed : Theme.Control.rowHover).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 10, yRadius: 10).fill()
        }
        if window?.firstResponder === self {
            Theme.accentText(self).setStroke()
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 2), xRadius: 9, yRadius: 9)
            ring.lineWidth = 1.5; ring.stroke()
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if hasStar { starIcon.contentTintColor = Theme.accentText(self) }
        needsDisplay = true
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return super.resignFirstResponder() }
}

private final class IdleActivityColumn: FlippedView {
    private let background = TintPlate(radius: Theme.Surface.sectionRadius) { _ in Theme.Surface.section }
    private let headerLabel = Theme.label(12, .semibold, Theme.Ink.secondary)
    private let actionButton = PanelButton(frame: .zero)
    private let divider = TintPlate(radius: 0) { _ in Theme.Surface.divider }
    private var rows: [IdleRowButton] = []
    var onAction: (() -> Void)?
    var rowCount: Int { rows.count }
    var preferredHeight: CGFloat {
        guard !rows.isEmpty else { return 0 }
        return 36 + 1 + 6 + CGFloat(rows.count) * 34 + 8
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Theme.Surface.sectionRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = Theme.Surface.stroke
        actionButton.isBordered = false
        actionButton.font = .systemFont(ofSize: 11.5, weight: .regular)
        actionButton.contentTintColor = Theme.Ink.muted
        actionButton.target = self; actionButton.action = #selector(actionPressed)
        actionButton.isHidden = true
        [background, headerLabel, actionButton, divider].forEach(addSubview)
        updateBorder()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateBorder() }
    private func updateBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = Theme.Surface.border.cgColor
        }
    }
    @objc private func actionPressed() { onAction?() }
    func configure(title: String, actionTitle: String? = nil, rows: [IdleRowButton]) {
        headerLabel.stringValue = title
        headerLabel.setAccessibilityLabel(title)
        if let actionTitle {
            actionButton.title = actionTitle
            actionButton.setAccessibilityLabel(actionTitle)
            actionButton.isHidden = false
        } else {
            actionButton.isHidden = true
        }
        self.rows.forEach { $0.removeFromSuperview() }
        self.rows = rows
        rows.forEach(addSubview)
        needsLayout = true
    }
    override func layout() {
        super.layout()
        background.frame = bounds
        let actionWidth: CGFloat = actionButton.isHidden ? 0 : Theme.textWidth(actionButton.title, font: actionButton.font!) + 16
        headerLabel.frame = NSRect(x: 14, y: 10, width: max(0, bounds.width - 28 - actionWidth), height: 16)
        if !actionButton.isHidden {
            actionButton.frame = NSRect(x: bounds.width - 10 - actionWidth, y: 6, width: actionWidth, height: 24)
        }
        divider.frame = NSRect(x: 14, y: 36, width: max(0, bounds.width - 28), height: Theme.pixel(self))
        var y: CGFloat = 43
        for row in rows {
            row.frame = NSRect(x: 6, y: y, width: max(0, bounds.width - 12), height: 34)
            y += 34
        }
    }
}

final class StateView: FlippedView {
    enum State { case idle, empty, indexing }
    let state: State
    private var diagnostic: QueryDiagnostic?
    private var hasNoAccess = false
    private(set) var count = 0
    var onFolder: ((String) -> Void)?
    var onApplications: (() -> Void)?
    var onRestoreSearch: ((SavedSearch) -> Void)?
    var onClearHistory: (() -> Void)?
    var onOpenFile: ((IdleFileItem, Bool) -> Void)?
    private(set) var idleData: IdleHomeData?
    private let searchesColumn = IdleActivityColumn(frame: .zero)
    private let filesColumn = IdleActivityColumn(frame: .zero)
    var hasIdleActivityVisible: Bool { state == .idle && !(searchesColumn.isHidden && filesColumn.isHidden) }
    private var folderButtons: [NSButton] = []
    private let folderNames = ["Downloads", "Documents", "Desktop"]
    private let icon = NSImageView()
    private let spinner = NSProgressIndicator()
    private let titleLabel = Theme.label(14, .medium, .secondaryLabelColor)
    private let noAccess = Theme.label(12, .regular, .secondaryLabelColor)
    let grant = GlassButton(L10n.local("管理权限…", "Permissions…"), symbol: "lock.open", emphasis: .quiet)
    private let accessDivider = TintPlate(radius: 0) { _ in Theme.Surface.divider }
    private(set) var assistance: SupplementarySearchStatus?
    var onAssistance: (() -> Void)?
    let assistanceButton = GlassButton("", symbol: "arrow.right", emphasis: .secondary)
    private let body = Theme.label(12, .regular, .tertiaryLabelColor)
    init(_ state: State) {
        self.state = state
        super.init(frame: .zero); wantsLayer = true
        titleLabel.alignment = state == .idle ? .center : .left; body.alignment = titleLabel.alignment
        [icon, spinner, titleLabel, body, noAccess, grant, assistanceButton, accessDivider].forEach(addSubview)
        assistanceButton.onPress = { [weak self] in self?.onAssistance?() }; assistanceButton.isHidden = true
        noAccess.stringValue = L10n.local("部分文件夹未授权", "Some folders need access"); noAccess.alignment = .left
        noAccess.toolTip = L10n.text("empty.noAccess")
        grant.onPress = { Permissions.openSettings() }; accessDivider.isHidden = true
        noAccess.isHidden = true; grant.isHidden = true
        body.cell?.usesSingleLineMode = false; body.cell?.wraps = true
        body.maximumNumberOfLines = 3; body.lineBreakMode = .byWordWrapping
        spinner.style = .spinning; spinner.controlSize = .regular
        icon.isHidden = state == .indexing; spinner.isHidden = state != .indexing
        switch state {
        case .idle:
            for (index, glyph) in ["face-downloads", "face-document", "face-desktop", "face-applications"].enumerated() {
                let button = NSButton(title: "", target: self, action: #selector(openFolder(_:)))
                button.image = FunctionalIcons.image(glyph)?.copy() as? NSImage; button.image?.size = NSSize(width: 30, height: 30)
                button.imagePosition = .imageAbove; button.imageScaling = .scaleProportionallyDown
                button.isBordered = false; button.font = .systemFont(ofSize: 11); button.contentTintColor = .secondaryLabelColor
                button.tag = index; folderButtons.append(button); addSubview(button)
            }
            localizeFolders()
            icon.isHidden = true
            titleLabel.font = .systemFont(ofSize: 20, weight: .medium)
            icon.image = Theme.symbol("text.magnifyingglass", size: 34, weight: .light); icon.contentTintColor = .tertiaryLabelColor
            titleLabel.stringValue = L10n.text("idle.title"); body.stringValue = L10n.text("idle.body")
            searchesColumn.isHidden = true; filesColumn.isHidden = true
            searchesColumn.onAction = { [weak self] in self?.onClearHistory?() }
            addSubview(searchesColumn); addSubview(filesColumn)
        case .empty:
            icon.image = Theme.symbol("magnifyingglass", size: 34, weight: .light); icon.contentTintColor = .tertiaryLabelColor
            titleLabel.stringValue = L10n.text("empty.title"); body.stringValue = L10n.text("empty.body")
        case .indexing:
            titleLabel.stringValue = L10n.text("indexing.title"); updateCount(0); spinner.startAnimation(nil)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func localizeFolders() {
        let names = L10n.chinese ? ["下载", "文稿", "桌面", "应用程序"] : ["Downloads", "Documents", "Desktop", "Applications"]
        for (button, name) in zip(folderButtons, names) { button.title = name; button.setAccessibilityLabel(name) }
    }
    @objc private func openFolder(_ sender: NSButton) {
        if sender.tag == folderNames.count { onApplications?(); return }
        let name = folderNames[sender.tag]
        onFolder?(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(name).path)
    }
    @objc private func grantAccess() { Permissions.openSettings() }
    @objc private func openAssistance() { onAssistance?() }
    func configure(diagnostic: QueryDiagnostic?, hasNoAccess: Bool, assistance: SupplementarySearchStatus? = nil) {
        self.assistance = diagnostic == nil ? assistance : nil
        self.diagnostic = diagnostic; self.hasNoAccess = hasNoAccess
        titleLabel.stringValue = L10n.text(diagnostic == nil ? "empty.title" : "diag.title")
        body.stringValue = diagnostic.map(L10n.diagnostic) ?? L10n.text("empty.body")
        if let assistance = self.assistance {
            titleLabel.stringValue = assistance.title; body.stringValue = assistance.message
            assistanceButton.title = assistance.actionTitle
        }
        assistanceButton.isHidden = self.assistance == nil || self.assistance?.actionTitle.isEmpty == true
        titleLabel.toolTip = titleLabel.stringValue; body.toolTip = body.stringValue
        assistanceButton.setAccessibilityLabel(assistanceButton.title)
        noAccess.isHidden = !hasNoAccess; grant.isHidden = !hasNoAccess; accessDivider.isHidden = !hasNoAccess; needsLayout = true
    }
    func configureIdle(_ data: IdleHomeData?) {
        guard state == .idle else { return }
        idleData = data
        guard let data, !data.isEmpty else {
            searchesColumn.isHidden = true; filesColumn.isHidden = true
            searchesColumn.configure(title: "", rows: [])
            filesColumn.configure(title: "", rows: [])
            needsLayout = true
            return
        }
        let searchRows = data.recentSearches.prefix(5).map { saved -> IdleRowButton in
            let icon = Theme.symbol("clock", size: 13, weight: .regular)
            let primary = saved.query.isEmpty ? saved.title : saved.query
            let suffix = saved.query.isEmpty ? "" : saved.folder.map { URL(fileURLWithPath: $0).lastPathComponent } ?? (saved.mode == .contents ? L10n.local("内容", "Contents") : "")
            let row = IdleRowButton(title: primary, detail: suffix, icon: icon, iconTint: Theme.Ink.muted, tooltip: saved.title)
            row.onActivate = { [weak self] _ in self?.onRestoreSearch?(saved) }
            return row
        }
        searchesColumn.isHidden = searchRows.isEmpty
        searchesColumn.configure(title: L10n.local("最近搜索", "Recent Searches"),
                                 actionTitle: L10n.local("清除", "Clear"),
                                 rows: searchRows)

        let home = NSHomeDirectory()
        let fileRows = data.files.prefix(5).map { item -> IdleRowButton in
            let unavailable = L10n.text(item.favoriteForValidation != nil ? "file.unavailable" : "source.offline")
            let icon: NSImage? = item.isOnline
                ? NSWorkspace.shared.icon(forFile: item.path)
                : Theme.symbol("doc", size: 14, weight: .regular)
            let detail = item.isOnline
                ? Presentation.abbreviate(path: item.parentPath, home: home)
                : unavailable
            let hint = item.isOnline
                ? item.path + "\n" + L10n.local("点击打开 · ⌘ 点击在 Finder 中显示", "Click to open · ⌘-click to reveal in Finder")
                : item.path + " · " + unavailable
            let row = IdleRowButton(title: item.name, detail: detail, icon: icon,
                                    iconTint: item.isOnline ? nil : Theme.Ink.muted,
                                    star: item.isFavorite, dimmed: !item.isOnline, tooltip: hint)
            row.onActivate = { [weak self] reveal in self?.onOpenFile?(item, reveal) }
            return row
        }
        filesColumn.isHidden = fileRows.isEmpty
        let title: String
        if !data.files.contains(where: \.isFavorite) { title = L10n.local("最近打开", "Recently Opened") }
        else if data.files.allSatisfy(\.isFavorite) { title = L10n.local("收藏文件", "Favorite Files") }
        else { title = L10n.local("收藏与最近打开", "Favorites & Recent") }
        filesColumn.configure(title: title, rows: fileRows)
        needsLayout = true
    }
    func updateCount(_ count: Int) { self.count = count; body.stringValue = L10n.text("indexing.body", Presentation.countText(count)) }
    func localize() {
        localizeFolders()
        noAccess.stringValue = L10n.local("部分文件夹未授权", "Some folders need access"); noAccess.toolTip = L10n.text("empty.noAccess")
        grant.title = L10n.local("管理权限…", "Permissions…"); grant.setAccessibilityLabel(grant.title)
        switch state {
        case .idle:
            titleLabel.stringValue = L10n.text("idle.title"); body.stringValue = L10n.text("idle.body")
            configureIdle(idleData)
        case .empty: configure(diagnostic: diagnostic, hasNoAccess: hasNoAccess, assistance: assistance)
        case .indexing: titleLabel.stringValue = L10n.text("indexing.title"); updateCount(count)
        }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        if state == .idle {
            let showSearches = !searchesColumn.isHidden && searchesColumn.rowCount > 0
            let showFiles = !filesColumn.isHidden && filesColumn.rowCount > 0
            let total: CGFloat = 352
            if !showSearches && !showFiles {
                let rowOffset: CGFloat = 90, rowHeight: CGFloat = 68
                let top = bounds.midY - (rowOffset + rowHeight) / 2 - 9
                titleLabel.frame = NSRect(x: 24, y: top, width: bounds.width - 48, height: 30)
                body.frame = NSRect(x: 24, y: top + 40, width: bounds.width - 48, height: 36)
                for (index, button) in folderButtons.enumerated() {
                    button.frame = NSRect(x: (bounds.width - total) / 2 + CGFloat(index) * 88, y: top + rowOffset, width: 88, height: rowHeight)
                }
                return
            }
            let rowOffset: CGFloat = 72, rowHeight: CGFloat = 64
            let sectionHeight = max(showSearches ? searchesColumn.preferredHeight : 0, showFiles ? filesColumn.preferredHeight : 0)
            let gap: CGFloat = 18
            let contentHeight = rowOffset + rowHeight + gap + sectionHeight
            let top = max(20, floor((bounds.height - contentHeight) / 2) - 4)
            titleLabel.frame = NSRect(x: 24, y: top, width: bounds.width - 48, height: 28)
            body.frame = NSRect(x: 24, y: top + 34, width: bounds.width - 48, height: 26)
            for (index, button) in folderButtons.enumerated() {
                button.frame = NSRect(x: (bounds.width - total) / 2 + CGFloat(index) * 88, y: top + rowOffset, width: 88, height: rowHeight)
            }
            let sectionY = top + rowOffset + rowHeight + gap
            let maxWidth = min(760, max(320, bounds.width - 72))
            if showSearches && showFiles {
                let columnGap: CGFloat = 16
                let columnWidth = floor((maxWidth - columnGap) / 2)
                let startX = floor((bounds.width - (columnWidth * 2 + columnGap)) / 2)
                searchesColumn.frame = NSRect(x: startX, y: sectionY, width: columnWidth, height: sectionHeight)
                filesColumn.frame = NSRect(x: startX + columnWidth + columnGap, y: sectionY, width: columnWidth, height: sectionHeight)
            } else {
                let columnWidth = min(460, maxWidth)
                let startX = floor((bounds.width - columnWidth) / 2)
                let active = showSearches ? searchesColumn : filesColumn
                active.frame = NSRect(x: startX, y: sectionY, width: columnWidth, height: sectionHeight)
            }
            return
        }
        let width = min(440, max(0, bounds.width - 48)), x = (bounds.width - width) / 2
        let textX = x + 40, textWidth = max(0, width - 40)
        let bodyHeight = min(58, max(18, ceil(body.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: textWidth, height: 100)).height ?? 18)))
        let actionHeight: CGFloat = assistanceButton.isHidden ? 0 : 52
        let total = 24 + 8 + bodyHeight + actionHeight + (grant.isHidden ? 0 : 64)
        var y = max(24, (bounds.height - total) / 2)
        icon.frame = NSRect(x: x, y: y, width: 26, height: 26); spinner.frame = icon.frame
        titleLabel.frame = NSRect(x: textX, y: y, width: textWidth, height: 24); y += 32
        body.frame = NSRect(x: textX, y: y, width: textWidth, height: bodyHeight); y += bodyHeight + 16
        let buttonWidth = min(textWidth, Theme.textWidth(assistanceButton.title, font: Theme.Control.font) + 60)
        assistanceButton.frame = NSRect(x: textX, y: y, width: buttonWidth, height: 36); y += actionHeight
        accessDivider.frame = NSRect(x: textX, y: y, width: textWidth, height: 0.5); y += 12
        let grantWidth = min(140, textWidth * 0.43)
        noAccess.frame = NSRect(x: textX, y: y + 8, width: max(0, textWidth - grantWidth - 8), height: 18)
        grant.frame = NSRect(x: x + width - grantWidth, y: y, width: grantWidth, height: 34)
    }
}
