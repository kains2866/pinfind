import AppKit
import QuartzCore
import PinfindCore

struct ResultItem {
    let detail: SupplementaryHit?
    let id: UInt32
    let source: SearchSource
    let name: String, parentPath: String, path: String
    let size: UInt64, modified: Date, flags: UInt8, kind: UInt8
    var applicationTitle: String?
    var displayName: String { applicationTitle ?? name }
    var sizeDescription: String {
        if kind == 2 { return size > 0 && flags & PinfindFlag.dir != 0 ? Presentation.sizeText(size) : L10n.text("meta.app") }
        return flags & PinfindFlag.dir != 0 && flags & PinfindFlag.package == 0 ? L10n.text("meta.folder") : Presentation.sizeText(size)
    }
    func sameDisplay(as other: ResultItem) -> Bool {
        guard id == other.id, source.id == other.source.id, source.store === other.source.store,
              source.isOnline == other.source.isOnline, source.displayName == other.source.displayName,
              name == other.name, applicationTitle == other.applicationTitle, parentPath == other.parentPath, path == other.path,
              size == other.size, modified == other.modified, flags == other.flags, kind == other.kind else { return false }
        if let detail, let rhs = other.detail { return detail.samePresentation(as: rhs) }
        return detail == nil && other.detail == nil
    }
}

private final class ResultRow: NSTableRowView {
    var drawsMultiSelection = false {
        didSet { if drawsMultiSelection != oldValue { needsDisplay = true } }
    }
    override var isSelected: Bool {
        didSet { if isSelected != oldValue && drawsMultiSelection { needsDisplay = true } }
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override var isEmphasized: Bool { get { true } set {} }
    override func drawBackground(in dirtyRect: NSRect) {
        guard drawsMultiSelection, isSelected, bounds.width > 20, bounds.height > 2 else { return }
        let rect = bounds.insetBy(dx: 10, dy: 1)
        let fill = Theme.accent.withAlphaComponent(Theme.dark(self) ? 0.27 : 0.13)
        fill.setFill()
        NSBezierPath(roundedRect: rect, xRadius: Theme.Surface.rowRadius, yRadius: Theme.Surface.rowRadius).fill()
    }
    override func drawSelection(in dirtyRect: NSRect) {}
}

final class ResultCell: NSTableCellView {
    override var isFlipped: Bool { true }
    override var backgroundStyle: NSView.BackgroundStyle { get { .normal } set {} }
    private let icon = NSImageView()
    let favoriteButton = FavoriteStarButton(frame: .zero)
    let actionsButton = ToolbarButton(symbol: "ellipsis")
    private let nameLabel = Theme.label(14, .medium, .labelColor)
    private let detailLabel = Theme.label(11.5, .regular, Theme.Ink.glassDetail)
    private let pathLabel = Theme.label(11.5, .regular, Theme.Ink.glassDetail)
    private let dateLabel = Theme.label(11.5, .regular, Theme.Ink.glassDetail)
    private let sizeLabel = Theme.label(11.5, .regular, Theme.Ink.glassDetail)
    private(set) var configuration = 0
    private var displayedItem: ResultItem?
    var displayedResult: ResultItem? { displayedItem }
    func releaseItem() {
        displayedItem = nil
        favoriteButton.onPress = nil
        actionsButton.onPress = nil
        configuration += 1
    }
    func showAccessories(_ show: Bool) {
        actionsButton.isHidden = !show
        favoriteButton.isHidden = !show && !favoriteButton.isFavorite
    }
    private var displayedQuery = ""
    private var displayingThumbnail = false
    private var detailTextWidth: CGFloat = 0
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        pathLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.lineBreakMode = .byTruncatingTail
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.imageAlignment = .alignCenter
        icon.wantsLayer = true
        dateLabel.alignment = .right; sizeLabel.alignment = .right
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        actionsButton.iconOnly = true; actionsButton.title = L10n.text("hint.actions")
        actionsButton.toolTip = L10n.text("workspace.actions"); actionsButton.setAccessibilityLabel(L10n.text("hint.actions"))
        [icon, nameLabel, detailLabel, pathLabel, dateLabel, sizeLabel, favoriteButton, actionsButton].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        let compact = bounds.width < 650
        Theme.place(icon, NSRect(x: 20, y: bounds.midY - 15, width: 30, height: 30))
        Theme.place(favoriteButton, NSRect(x: bounds.width - 74, y: (bounds.height - 30) / 2, width: 30, height: 30))
        Theme.place(actionsButton, NSRect(x: bounds.width - 42, y: (bounds.height - 30) / 2, width: 30, height: 30))
        let textX: CGFloat = 58, top = bounds.midY - 17
        let width = max(0, bounds.width - (compact ? 88 : 224) - textX)
        Theme.place(nameLabel, NSRect(x: textX, y: top, width: width, height: 18))
        let detailWidth = detailLabel.isHidden ? 0 : min(width * 0.67, detailTextWidth)
        Theme.place(detailLabel, NSRect(x: textX, y: top + 18, width: detailWidth, height: 16))
        Theme.place(pathLabel, NSRect(x: textX + detailWidth, y: top + 18, width: max(0, width - detailWidth), height: 16))
        if dateLabel.isHidden != compact { dateLabel.isHidden = compact; sizeLabel.isHidden = compact }
        Theme.place(dateLabel, NSRect(x: bounds.width - 206, y: top + 1, width: 124, height: 16))
        Theme.place(sizeLabel, NSRect(x: bounds.width - 206, y: top + 18, width: 124, height: 16))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateThumbnailStyle()
    }
    private func updateThumbnailStyle() {
        icon.layer?.cornerRadius = displayingThumbnail ? 3 : 0
        icon.layer?.masksToBounds = displayingThumbnail
        icon.layer?.borderWidth = displayingThumbnail ? 0.5 : 0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            icon.layer?.borderColor = NSColor.separatorColor.cgColor
            icon.layer?.backgroundColor = (displayingThumbnail ? NSColor.quaternaryLabelColor.withAlphaComponent(0.08) : NSColor.clear).cgColor
        }
    }
    func configure(_ item: ResultItem, query: Query, icons: IconProvider, isFavorite: Bool = false, onToggleFavorite: (() -> Void)? = nil, onlyIfChanged: Bool = false) {
        if onlyIfChanged, displayedItem?.sameDisplay(as: item) == true, displayedQuery == query.raw,
           favoriteButton.isFavorite == isFavorite { return }
        displayedItem = item; displayedQuery = query.raw
        favoriteButton.isFavorite = isFavorite
        favoriteButton.onPress = onToggleFavorite; favoriteButton.isEnabled = onToggleFavorite != nil
        favoriteButton.toolTip = favoriteButton.title + " · " + item.displayName
        configuration += 1
        let token = configuration
        displayingThumbnail = false
        updateThumbnailStyle()
        let name = NSMutableAttributedString(string: item.displayName, attributes: [.font: nameLabel.font!, .foregroundColor: item.source.isOnline ? NSColor.labelColor : Theme.Ink.glassDetail])
        for range in item.source.isOnline ? Presentation.highlightRanges(name: item.displayName, query: query) : [] {
            name.addAttributes([.foregroundColor: Theme.accentText(self), .font: NSFont.systemFont(ofSize: 14, weight: .semibold)], range: range)
        }
        nameLabel.attributedStringValue = name
        pathLabel.stringValue = Presentation.abbreviate(path: item.parentPath, home: NSHomeDirectory()) + (item.source.isOnline ? "" : " · " + L10n.text("source.offline"))
        detailLabel.isHidden = item.detail == nil
        detailLabel.stringValue = ""
        detailTextWidth = 0
        if let detail = item.detail {
            let decoration = detail.presentation
            let text = NSMutableAttributedString(string: decoration.text + " · ", attributes: [.font: detailLabel.font!, .foregroundColor: Theme.Ink.glassDetail])
            for range in decoration.highlights where NSMaxRange(range) <= text.length { text.addAttribute(.foregroundColor, value: Theme.accentText(self), range: range) }
            detailLabel.attributedStringValue = text; detailLabel.toolTip = decoration.text
            detailTextWidth = ceil(text.size().width)
        }
        dateLabel.stringValue = Presentation.dateText(item.modified, now: Date(), calendar: .current, chinese: L10n.chinese)
        sizeLabel.stringValue = item.sizeDescription
        toolTip = item.path
        icon.image = icons.icon(name: item.name, path: item.path, flags: item.flags, kind: item.kind, resolveFileIcon: item.source.isOnline, isRelevant: { [weak self] in self?.configuration == token && self?.visibleRect.isEmpty == false }) { [weak self] image in
            guard let self, self.configuration == token, !self.displayingThumbnail else { return }
            self.icon.image = image
        }
        if item.detail?.thumbnail == true && item.source.isOnline {
            icons.thumbnail(path: item.path, modified: item.modified, isRelevant: { [weak self] in self?.configuration == token && self?.visibleRect.isEmpty == false }) { [weak self] image in
                guard let self, self.configuration == token else { return }
                self.icon.image = image
                self.displayingThumbnail = true
                self.updateThumbnailStyle()
            }
        }
        needsLayout = true
    }
}

private final class ResultTable: NSTableView {
    var contextMenu: ((Int) -> NSMenu?)?
    var onPointerMove: (() -> Void)?
    var onPointerExit: (() -> Void)?
    var onPointerReselection: (() -> Void)?
    var onPointerSelection: (() -> Void)?
    private(set) var selectingWithPointer = false
    private var tracking: NSTrackingArea?
    override var acceptsFirstResponder: Bool { false }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); window?.acceptsMouseMovedEvents = true
    }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!); super.updateTrackingAreas()
    }
    override func mouseMoved(with event: NSEvent) { onPointerMove?() }
    override func mouseEntered(with event: NSEvent) { onPointerMove?() }
    override func mouseExited(with event: NSEvent) { onPointerExit?() }
    override func mouseDown(with event: NSEvent) {
        selectingWithPointer = true; defer { selectingWithPointer = false }
        let clicked = row(at: convert(event.locationInWindow, from: nil))
        if clicked >= 0 { onPointerSelection?() }
        // Reselecting a row does not emit a selection-change notification.
        if clicked >= 0, selectedRowIndexes.count == 1, clicked == selectedRow { onPointerReselection?() }
        super.mouseDown(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0 else { return nil }
        selectingWithPointer = true; defer { selectingWithPointer = false }
        onPointerSelection?()
        if selectedRowIndexes.contains(row) && selectedRowIndexes.count > 1 {
            return contextMenu?(row)
        }
        if row == selectedRow && selectedRowIndexes.count == 1 { onPointerReselection?() }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        return contextMenu?(row)
    }
}

final class TransientResultScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    var onDrag: ((Bool) -> Void)?
    override var isFlipped: Bool { true }
    // The native hit target stays wide. Only the painted thumb is narrow.
    var thumbTint: NSColor? { didSet { needsDisplay = true } }
    var thumbColor: NSColor {
        thumbTint ?? (Theme.dark(enclosingScrollView ?? self) ? NSColor.white.withAlphaComponent(0.27) : NSColor.black.withAlphaComponent(0.24))
    }
    var thumbFrame: NSRect {
        let track = bounds.insetBy(dx: 0, dy: 4)
        let height = min(track.height, max(24, track.height * knobProportion))
        // AppKit clips the leading edge of an unexpanded overlay even though
        // the scroller still reports its full 17 pt hit area.
        let x = max(bounds.midX - 2, bounds.maxX - 8)
        return NSRect(x: x, y: track.minY + max(0, track.height - height) * CGFloat(doubleValue), width: 4, height: height)
    }
    override func rect(for part: NSScroller.Part) -> NSRect {
        if part == .knob { let thumb = thumbFrame; return NSRect(x: bounds.minX, y: thumb.minY, width: bounds.width, height: thumb.height) }
        if part == .knobSlot { return bounds.insetBy(dx: 0, dy: 4) }
        return super.rect(for: part)
    }
    override func draw(_ dirtyRect: NSRect) { drawKnob() }
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
    override func drawKnob() {
        guard knobProportion > 0, knobProportion < 1 else { return }
        thumbColor.setFill(); NSBezierPath(roundedRect: thumbFrame, xRadius: 2, yRadius: 2).fill()
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func mouseDown(with event: NSEvent) {
        onDrag?(true); defer { onDrag?(false) }
        super.mouseDown(with: event)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        if alphaValue >= 0.05 { return super.hitTest(point) }
        // The model opacity reaches zero before the visible fade ends.
        guard !isHiddenOrHasHiddenAncestor, let layer, layer.animation(forKey: "opacity") != nil,
              (layer.presentation()?.opacity ?? 0) >= 0.05, frame.contains(point) else { return nil }
        return self
    }
}

final class ResultScrollView: NSScrollView {
    // Overriding scrollWheel disables AppKit responsive scrolling unless the
    // subclass explicitly opts back in. Our hook only schedules idle work;
    // the stationary viewport mask is safe for compositor-driven scrolling.
    override class var isCompatibleWithResponsiveScrolling: Bool { true }
    // macOS reapplies its preferred legacy style when attaching a window. Keep this
    // viewport's explicitly requested overlay behavior local to Pinfind.
    override var scrollerStyle: NSScroller.Style {
        get { super.scrollerStyle }
        set { super.scrollerStyle = .overlay }
    }
    var onScrollWheel: ((NSEvent) -> Void)?
    private let viewportMask = CALayer()
    private let edgeMask = CAGradientLayer()
    private let scrollerMask = CALayer()
    var edgeFadeHeight: CGFloat = 24
    private var boundsObserver: NSObjectProtocol?
    private var idleTimer: Timer?
    private var lastScroll = Date.distantPast
    private var lastOrigin = NSPoint.zero
    private var draggingScroller = false
    private(set) var scrollIndicatorVisible = false
    private(set) var fadesTop = false, fadesBottom = false
    override init(frame: NSRect) {
        super.init(frame: frame)
        scrollerStyle = .overlay; autohidesScrollers = true
        let scroller = TransientResultScroller()
        scroller.scrollerStyle = .overlay; scroller.wantsLayer = true; scroller.alphaValue = 0
        scroller.onDrag = { [weak self] dragging in
            self?.draggingScroller = dragging; self?.revealScrollIndicator()
        }
        verticalScroller = scroller
        // The viewport mask stays stationary. A mask on the scrolling clip
        // layer changes on every pixel and invalidates AppKit's backing store.
        wantsLayer = true
        viewportMask.addSublayer(edgeMask); viewportMask.addSublayer(scrollerMask)
        scrollerMask.backgroundColor = NSColor.black.cgColor
        layer?.mask = viewportMask
        contentView.postsBoundsChangedNotifications = true
        edgeMask.startPoint = CGPoint(x: 0.5, y: 0); edgeMask.endPoint = CGPoint(x: 0.5, y: 1)
        boundsObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: contentView, queue: .main) { [weak self] _ in
            guard let self else { return }
            let origin = self.contentView.bounds.origin
            if origin != self.lastOrigin { self.lastOrigin = origin; self.revealScrollIndicator() }
            self.updateEdgeFade()
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { idleTimer?.invalidate(); if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) } }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { hideScrollIndicator() }
    }
    func revealScrollIndicator() {
        guard (documentView?.frame.height ?? 0) > contentView.bounds.height + 1 else { return }
        lastScroll = Date()
        if !scrollIndicatorVisible {
            scrollIndicatorVisible = true
            if let verticalScroller { Theme.Motion.opacity(verticalScroller, to: 1, using: Theme.Motion.basic(0.1)) }
        }
        // One timer per scroll gesture, rather than a new scheduled job per frame.
        if idleTimer == nil {
            let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
                guard let self else { return }
                if !self.draggingScroller && Date().timeIntervalSince(self.lastScroll) >= 0.75 { self.hideScrollIndicator() }
            }
            idleTimer = timer; RunLoop.main.add(timer, forMode: .common)
        }
    }
    private func hideScrollIndicator() {
        idleTimer?.invalidate(); idleTimer = nil; scrollIndicatorVisible = false
        if let verticalScroller { Theme.Motion.opacity(verticalScroller, to: 0, using: Theme.Motion.basic(Theme.Motion.reduced ? 0.1 : 0.2)) }
    }
    override func layout() { super.layout(); updateEdgeFade() }
    override func reflectScrolledClipView(_ cView: NSClipView) { super.reflectScrolledClipView(cView); updateEdgeFade() }
    func updateEdgeFade() {
        let rect = contentView.bounds, documentHeight = documentView?.frame.height ?? 0
        guard rect.height > 0 else { return }
        let total = documentHeight + contentInsets.top + contentInsets.bottom
        if scrollIndicatorVisible && total <= rect.height + 1 { hideScrollIndicator() }
        if let scroller = verticalScroller {
            let proportion = min(1, rect.height / max(1, total))
            let progress = min(1, max(0, (rect.minY + contentInsets.top) / max(1, total - rect.height)))
            if scroller.knobProportion != proportion || scroller.doubleValue != progress {
                scroller.knobProportion = proportion; scroller.doubleValue = progress; scroller.needsDisplay = true
            }
        }
        let up = rect.minY > -contentInsets.top + 1
        let down = rect.maxY < documentHeight + contentInsets.bottom - 1
        let maskRect = bounds
        let scrollerRect = verticalScroller?.frame ?? .zero
        let changed = up != fadesTop || down != fadesBottom || edgeMask.frame != maskRect || scrollerMask.frame != scrollerRect || edgeMask.colors == nil
        fadesTop = up; fadesBottom = down
        guard changed else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        viewportMask.frame = maskRect; edgeMask.frame = maskRect
        // Keep the narrow thumb fully visible, outside the fading content area.
        scrollerMask.frame = scrollerRect
        if changed {
            let edge = min(edgeFadeHeight / rect.height, 0.12)
            edgeMask.locations = [0, NSNumber(value: Double(edge)), NSNumber(value: Double(1 - edge)), 1]
            let top = isFlipped ? up : down, bottom = isFlipped ? down : up
            edgeMask.colors = [(top ? NSColor.clear : .black).cgColor, NSColor.black.cgColor, NSColor.black.cgColor, (bottom ? NSColor.clear : .black).cgColor]
        }
        CATransaction.commit()
    }
    override func scrollWheel(with event: NSEvent) {
        revealScrollIndicator(); onScrollWheel?(event); super.scrollWheel(with: event)
    }
}

// Refresh policy is independent of AppKit and uses the displayed result as its baseline.
enum ResultRefreshAction: Equatable { case replaceResult, reloadVisibleRows, reloadPreservingViewport, deferRefresh }

func resultRefreshAction(oldItems: [UInt32], newItems: [UInt32], sameStore: Bool,
                         sameVersion: Bool, scrolling: Bool, dragging: Bool) -> ResultRefreshAction {
    if scrolling || dragging { return .deferRefresh }
    if sameStore && oldItems == newItems { return sameVersion ? .replaceResult : .reloadVisibleRows }
    return .reloadPreservingViewport
}

final class ResultsView: FlippedView, NSTableViewDataSource, NSTableViewDelegate {
    private let scroll = ResultScrollView()
    var scrollOrigin: NSPoint { (gridMode ? grid.scroll : scroll).contentView.bounds.origin }
    func restoreScroll(_ point: NSPoint) {
        let viewport = gridMode ? grid.scroll : scroll
        // Constrain the actual viewport. contentSize already subtracts the insets.
        var rect = viewport.contentView.bounds; rect.origin = point
        viewport.contentView.scroll(to: viewport.contentView.constrainBoundsRect(rect).origin)
        viewport.reflectScrolledClipView(viewport.contentView)
    }
    private let table = ResultTable()
    let grid = AssetGridView(frame: .zero)
    var gridMode = false { didSet {
        guard oldValue != gridMode else { return }
        scrollEnd?.cancel(); liveScrolling = false; wheelScrolling = false; momentumScrolling = false
        scroll.isHidden = gridMode; grid.isHidden = !gridMode
        if gridMode {
            if gridNeedsReload { reloadGrid() }
            else { grid.refreshVisibleItems() }
        } else {
            grid.suspendPreviews()
            if tableNeedsReload { reloadTable() }
            syncTableSelection()
        }
        finishInteraction(); needsLayout = true
        revealSelectionAfterLayout = selectedRow >= 0
        if !bounds.isEmpty { layoutSubtreeIfNeeded() }
    } }
    private var revealSelectionAfterLayout = false
    private var gridNeedsReload = true
    private var tableNeedsReload = false
    private var tableNeedsLocalization = false
    private func reloadGrid() {
        gridNeedsReload = true
        if gridMode { grid.reload(count: result?.count ?? 0, selection: selectedRows, primary: selectedRow); gridNeedsReload = false }
    }
    private let hoverPlate = TintPlate(radius: Theme.Surface.rowRadius) { _ in NSColor.labelColor.withAlphaComponent(0.04) }
    private let selectionPlate = TintPlate(radius: Theme.Surface.rowRadius, finish: .selection) { view in
        Theme.accent.withAlphaComponent(Theme.dark(view) ? 0.27 : 0.13)
    }
    private var refreshing = false, repeating = false
    private var pressGeneration = 0
    private var pendingPress = false
    private var hoverRow: Int? {
        didSet {
            guard hoverRow != oldValue else { return }
            if let oldValue { updateAccessories(at: oldValue) }
            if let hoverRow { updateAccessories(at: hoverRow) }
        }
    }
    private var liveScrolling = false, wheelScrolling = false, momentumScrolling = false, dragging = false
    private var scrollEnd: DispatchWorkItem?, momentumEnd: DispatchWorkItem?
    // Keep background work idle throughout a long gesture, without publishing on
    // every wheel frame. Monotonic time also survives wall-clock adjustments.
    var interactionClock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private var lastInteractionReport: TimeInterval?
    // Legacy wheels have no end phase; also bridge the gesture-to-momentum gap.
    private static let scrollQuietPeriod = 0.12
    // Guard against lost momentum .ended/.cancelled when the pointer leaves the view.
    private static let momentumQuietPeriod = 0.50
    var menuTracking = false {
        didSet {
            if menuTracking { hideHover(immediately: true) }
            else if oldValue { finishInteraction() }
        }
    }
    private var pendingRefresh: SearchPresentation?
    private var pendingLocalization = false, pendingClear = false
    private var selectionIdentity: (sourceID: String, store: IndexStore, id: UInt32, path: String)?
    private var awaitingFirstMatch = false
    private var scrolling: Bool { liveScrolling || wheelScrolling || momentumScrolling }
    var isScrolling: Bool { scrolling }
    let icons = IconProvider()
    var result: SearchPresentation? { didSet { actionsSuspended = false } }
    private(set) var actionsSuspended = false
    func suspendFileActions() {
        // Keep the old rows painted during typing, but never act on a prior query.
        cancelPress()
        actionsSuspended = result != nil
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        actionsSuspended ? nil : super.hitTest(point)
    }
    var currentSource: ((String) -> SearchSource?)?
    var applicationTitle: ((String) -> String?)?
    var allowsDefaultSelection: ((ResultItem) -> Bool)?
    var isFavorite: ((ResultItem) -> Bool)?
    var onToggleFavorite: ((ResultItem) -> Void)?
    var onPointerSelection: (() -> Void)?
    var onOpen: (() -> Void)?
    var onSelection: (() -> Void)?
    var onContextMenu: ((Int) -> NSMenu?)?
    var onDragging: ((Bool) -> Void)?
    var onInteractionActivity: (() -> Void)?
    var onRefreshApplied: ((SearchPresentation) -> Void)?
    // Selection belongs to the result, not to the hidden list's cached row count.
    private(set) var selectedRows = IndexSet()
    private var selectionPivot: Int?
    private(set) var selectedRow = -1 {
        didSet {
            guard selectedRow != oldValue else { return }
            updateAccessories(at: oldValue); updateAccessories(at: selectedRow)
        }
    }
    private var accessibilityObservers: [NSKeyValueObservation] = []
    private var alwaysShowAccessories = false
    @objc private func refreshAccessoryVisibility() {
        let workspace = NSWorkspace.shared
        let show = NSApp.isFullKeyboardAccessEnabled || workspace.isVoiceOverEnabled || workspace.isSwitchControlEnabled
        guard show != alwaysShowAccessories else { return }
        alwaysShowAccessories = show
        table.enumerateAvailableRowViews { _, row in updateAccessories(at: row) }
    }
    private func updateAccessories(at row: Int) {
        guard row >= 0, row < table.numberOfRows,
              let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultCell else { return }
        cell.showAccessories(alwaysShowAccessories || (selectedRows.count <= 1 && row == selectedRow) || row == hoverRow)
    }
    var selectedID: UInt32? {
        guard let result, selectedRow >= 0 && selectedRow < result.count else { return nil }
        return result.row(selectedRow)?.id
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        // Leave ten 50 pt rows readable in the standard 510 pt viewport, including
        // the last path when there are more results below the fold.
        scroll.edgeFadeHeight = 12
        scroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        wantsLayer = true; table.wantsLayer = true
        table.style = .plain
        table.backgroundColor = .clear; table.headerView = nil; table.rowHeight = Theme.rowHeight
        table.intercellSpacing = .zero; table.usesAutomaticRowHeights = false
        table.selectionHighlightStyle = .regular; table.allowsMultipleSelection = true
        table.focusRingType = .none; table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result")); column.resizingMask = .autoresizingMask
        table.addTableColumn(column); table.delegate = self; table.dataSource = self
        table.target = self; table.doubleAction = #selector(doubleClicked)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.contextMenu = { [weak self] row in self?.onContextMenu?(row) }
        table.onPointerSelection = { [weak self] in self?.onPointerSelection?() }
        table.onPointerMove = { [weak self] in self?.recomputeHover() }
        table.onPointerExit = { [weak self] in self?.hideHover() }
        table.onPointerReselection = { [weak self] in self?.updateSelection(animated: false) }
        scroll.onScrollWheel = { [weak self] event in self?.wheelScrolled(event) }
        grid.scroll.onScrollWheel = { [weak self] event in self?.wheelScrolled(event) }
        scroll.documentView = table; addSubview(scroll)
        addSubview(grid); grid.isHidden = true
        grid.item = { [weak self] in self?.item(at: $0) }
        grid.isFavorite = { [weak self] in self?.isFavorite?($0) ?? false }
        grid.onSelect = { [weak self] row in self?.onPointerSelection?(); self?.select(row) }
        grid.onSelectionChange = { [weak self] rows, primary in
            guard let self else { return }
            if !rows.isEmpty { self.onPointerSelection?() }
            self.setSelection(rows, primary: self.pointerPrimary(in: rows) ?? primary, reveal: false)
        }
        grid.onFavorite = { [weak self] in self?.onToggleFavorite?($0) }
        grid.onOpen = { [weak self] in self?.onOpen?() }
        grid.onMenu = { [weak self] in self?.onContextMenu?($0) }
        grid.onDragging = { [weak self] active in self?.dragging = active; self?.onDragging?(active); if !active { self?.finishInteraction() } }
        table.addSubview(hoverPlate, positioned: .below, relativeTo: nil); hoverPlate.alphaValue = 0
        table.addSubview(selectionPlate, positioned: .below, relativeTo: nil); selectionPlate.isHidden = true
        let notifications = NotificationCenter.default
        for viewport in [scroll, grid.scroll] {
            notifications.addObserver(self, selector: #selector(scrollStarted), name: NSScrollView.willStartLiveScrollNotification, object: viewport)
            notifications.addObserver(self, selector: #selector(scrollContinued), name: NSScrollView.didLiveScrollNotification, object: viewport)
            notifications.addObserver(self, selector: #selector(scrollEnded), name: NSScrollView.didEndLiveScrollNotification, object: viewport)
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        notifications.addObserver(self, selector: #selector(clipBoundsChanged), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        notifications.addObserver(self, selector: #selector(refreshAccessoryVisibility), name: NSApplication.didBecomeActiveNotification, object: nil)
        accessibilityObservers = [\NSWorkspace.isVoiceOverEnabled, \NSWorkspace.isSwitchControlEnabled].map { key in
            NSWorkspace.shared.observe(key) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refreshAccessoryVisibility() }
            }
        }
        refreshAccessoryVisibility()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        if scroll.frame != bounds { scroll.frame = bounds }
        // Reflow may move the selected tile by many rows. Follow it only if it
        // was in view before resizing, respecting a user who scrolled away.
        if gridMode, grid.frame.size != bounds.size, !scrolling, selectedRow >= 0,
           grid.collection.indexPathsForVisibleItems().contains(IndexPath(item: selectedRow, section: 0)) {
            revealSelectionAfterLayout = true
        }
        if grid.frame != bounds { grid.frame = bounds }
        let width = scroll.contentSize.width
        if table.tableColumns[0].width != width { table.tableColumns[0].width = width }
        // A mode change can precede the first viewport. Reveal once, after the
        // collection has computed its columns and document height.
        if revealSelectionAfterLayout && !bounds.isEmpty {
            revealSelectionAfterLayout = false
            if gridMode { grid.layoutSubtreeIfNeeded() }
            if !selectedRows.isEmpty { setSelection(selectedRows, primary: selectedRow, reveal: true) }
        }
        updateSelection(animated: false, preserveInFlight: true); recomputeHover()
    }
    func show(_ result: SearchResult, selection: Int = 0, resetScroll: Bool = true) { show(SearchPresentation(result), selection: selection, resetScroll: resetScroll) }
    func refresh(_ result: SearchResult) { refresh(SearchPresentation(result)) }
    func show(_ result: SearchPresentation, selection: Int = 0, resetScroll: Bool = true) {
        if !resetScroll { refresh(result); return }
        cancelPendingRefresh(); hideHover(immediately: true)
        refreshing = true
        self.result = result; reloadTable()
        awaitingFirstMatch = result.count == 0 && selection >= 0
        if selection < 0 || (selection == 0 && !canSelectFirstMatch) { deselect() } else { select(selection) }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        updateSelection(animated: false); refreshing = false
        rememberSelection(); recomputeHover(); reloadGrid(); grid.resetScroll(); onSelection?()
    }
    func clear(preservingViewport: Bool = false) {
        cancelPendingRefresh()
        if preservingViewport && (scrolling || dragging || menuTracking) { pendingClear = true; return }
        let hadSelection = selectedRow >= 0 || !selectedRows.isEmpty
        cancelPress(); result = nil; selectionIdentity = nil; awaitingFirstMatch = false
        grid.reload(count: 0, selection: IndexSet(), primary: -1); gridNeedsReload = false
        selectedRows = IndexSet(); selectionPivot = nil; selectedRow = -1; reloadTable(); syncTableSelection()
        updateSelection(animated: false); hideHover(immediately: true)
        if hadSelection && !refreshing { onSelection?() }
    }
    func cancelPendingRefresh() { pendingRefresh = nil; pendingClear = false }
    func localize() {
        guard !scrolling, !dragging, !menuTracking else { pendingLocalization = true; return }
        pendingLocalization = false
        reloadGrid()
        if gridMode { tableNeedsReload = true; tableNeedsLocalization = true; return }
        let origin = scroll.contentView.bounds.origin
        defer { scroll.contentView.scroll(to: origin); scroll.reflectScrolledClipView(scroll.contentView) }
        let range = table.rows(in: table.visibleRect)
        guard range.location != NSNotFound, range.length > 0 else { return }
        table.reloadData(forRowIndexes: IndexSet(integersIn: range.location..<NSMaxRange(range)), columnIndexes: IndexSet(integer: 0))
    }
    private var canSelectFirstMatch: Bool {
        guard let allowsDefaultSelection, let first = item(at: 0) else { return true }
        return allowsDefaultSelection(first)
    }
    func refresh(_ result: SearchPresentation) {
        // Coalesce before comparing potentially millions of rows during a gesture.
        guard !scrolling, !dragging, !menuTracking else { pendingRefresh = result; return }
        let previous = self.result
        let sameRows = previous?.sameRows(as: result) == true
        let action: ResultRefreshAction = scrolling || dragging ? .deferRefresh : sameRows
            ? (previous?.sameMetadata(as: result) == true ? .replaceResult : .reloadVisibleRows) : .reloadPreservingViewport
        if action == .deferRefresh { pendingRefresh = result; return }
        pendingRefresh = nil; pendingClear = false
        let origin = scroll.contentView.bounds.origin
        refreshing = true; self.result = result
        func restoreSelection() {
            if let previous, selectedRows.count > 1, previous.query.raw == result.query.raw {
                let mapped = result.remappedRows(selectedRows, from: previous)
                let rows = IndexSet(mapped.values)
                selectionPivot = selectionPivot.flatMap { mapped[$0] } ?? rows.first
                setSelection(rows, primary: mapped[selectedRow], reveal: false)
                awaitingFirstMatch = false
                return
            }
            // Only the first match of a new search gets a default selection. A
            // removed target stays unselected, even across an interim empty list.
            var row = selectedRow
            if let identity = selectionIdentity {
                row = result.index(sourceID: identity.sourceID, store: identity.store, id: identity.id, path: identity.path) ?? -1
            } else if previous?.query.raw != result.query.raw || awaitingFirstMatch {
                row = canSelectFirstMatch ? 0 : -1
            }
            awaitingFirstMatch = row >= 0 && result.count == 0
            setSelection(row, reveal: false)
        }
        if gridMode {
            if action != .replaceResult { tableNeedsReload = true }
            if action == .reloadPreservingViewport { restoreSelection() }
        } else { switch action {
        case .replaceResult: break
        case .reloadVisibleRows:
            hideHover(immediately: true)
            let visible = table.rows(in: table.visibleRect)
            if visible.location != NSNotFound {
                let range = NSIntersectionRange(visible, NSRange(location: 0, length: result.count))
                if range.length > 0 {
                    for row in range.location..<NSMaxRange(range) {
                        guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultCell,
                              let item = item(at: row) else { continue }
                        cell.configure(item, query: result.query, icons: icons, isFavorite: isFavorite?(item) ?? false,
                                       onToggleFavorite: { [weak self] in self?.onToggleFavorite?(item) }, onlyIfChanged: true)
                    }
                }
            }
        case .reloadPreservingViewport:
            hideHover(immediately: true); table.reloadData()
            restoreSelection()
            restoreScroll(origin)
            updateSelection(animated: false)
        case .deferRefresh: break
        } }
        refreshing = false
        if action != .replaceResult { rememberSelection(); recomputeHover(); onSelection?() }
        if action == .reloadVisibleRows {
            if gridMode { grid.refreshVisibleItems() } else { gridNeedsReload = true }
        }
        else if action == .reloadPreservingViewport { reloadGrid() }
        onRefreshApplied?(result)
    }
    private func hideHover(immediately: Bool = false) {
        guard hoverRow != nil || hoverPlate.alphaValue != 0 else { return }
        hoverRow = nil
        Theme.Motion.opacity(hoverPlate, to: 0, using: immediately ? nil : Theme.Motion.basic(Theme.Motion.hover))
    }
    private func recomputeHover() {
        guard !menuTracking, !refreshing, !scrolling, !dragging, let window, window.isVisible else { hideHover(immediately: true); return }
        let point = window.mouseLocationOutsideOfEventStream
        guard scroll.contentView.bounds.contains(scroll.contentView.convert(point, from: nil)) else { hideHover(); return }
        let row = table.row(at: table.convert(point, from: nil))
        guard row >= 0, !selectedRows.contains(row) else { hideHover(); return }
        Theme.Motion.frame(hoverPlate, to: table.rect(ofRow: row).insetBy(dx: 10, dy: 1), using: nil)
        if hoverRow == nil { Theme.Motion.opacity(hoverPlate, to: 1, using: Theme.Motion.basic(Theme.Motion.hover)) }
        hoverRow = row
    }
    @objc private func scrollStarted() {
        reportInteraction(force: !scrolling)
        if !scrolling { grid.setScrolling(true); icons.setPaused(true) }
        liveScrolling = true; hideHover(immediately: true)
    }
    @objc private func scrollContinued() {
        guard scrolling else { return }
        reportInteraction()
    }
    private func reportInteraction(force: Bool = false) {
        let now = interactionClock()
        let due = lastInteractionReport.map({ now - $0 >= 1 }) ?? true
        guard force || due else { return }
        lastInteractionReport = now
        onInteractionActivity?()
    }
    @objc private func scrollEnded() {
        if scrolling { reportInteraction(force: true) }
        liveScrolling = false; finishInteraction()
    }
    @objc private func clipBoundsChanged() {
        hideHover(immediately: true)
        if !scrolling && !dragging {
            DispatchQueue.main.async { [weak self] in self?.recomputeHover() }
        }
    }
    private func wheelScrolled(_ event: NSEvent) {
        reportInteraction(force: !scrolling)
        if !scrolling { grid.setScrolling(true); icons.setPaused(true) }
        wheelScrolling = true; hideHover(immediately: true)
        if !event.momentumPhase.intersection([.began, .changed, .stationary]).isEmpty {
            momentumScrolling = true
            momentumEnd?.cancel()
            let stopMomentum = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.momentumEnd = nil
                self.momentumScrolling = false; self.liveScrolling = false; self.finishInteraction()
            }
            momentumEnd = stopMomentum
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.momentumQuietPeriod, execute: stopMomentum)
        }
        if !event.momentumPhase.intersection([.ended, .cancelled]).isEmpty {
            momentumEnd?.cancel(); momentumEnd = nil
            momentumScrolling = false
        }
        scrollEnd?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.reportInteraction(force: true)
            self.wheelScrolling = false; self.finishInteraction()
        }
        scrollEnd = work; DispatchQueue.main.asyncAfter(deadline: .now() + Self.scrollQuietPeriod, execute: work)
    }
    func endInteraction() {
        scrollEnd?.cancel(); scrollEnd = nil
        momentumEnd?.cancel(); momentumEnd = nil
        liveScrolling = false; wheelScrolling = false; momentumScrolling = false
        finishInteraction()
    }
    private func finishInteraction() {
        guard !scrolling, !dragging, !menuTracking else { return }
        grid.setScrolling(false)
        if icons.paused {
            icons.setPaused(false)
            // Resolve only the rows still visible after the gesture ends.
            if !gridMode, let result {
                let range = table.rows(in: table.visibleRect)
                if range.location != NSNotFound {
                    for row in range.location..<NSMaxRange(range) {
                        if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultCell,
                           let item = item(at: row) {
                            cell.configure(item, query: result.query, icons: icons, isFavorite: isFavorite?(item) ?? false,
                                           onToggleFavorite: cell.favoriteButton.onPress)
                        }
                    }
                }
            }
        }
        if pendingClear { clear(preservingViewport: true) }
        else if let pendingRefresh { refresh(pendingRefresh) }
        if pendingLocalization { localize() }
        recomputeHover()
    }
    deinit { scrollEnd?.cancel(); momentumEnd?.cancel(); NotificationCenter.default.removeObserver(self) }
    func item(at row: Int) -> ResultItem? {
        guard let result, let hit = result.row(row) else { return nil }
        let source: SearchSource
        if let currentSource { guard let current = currentSource(hit.source.id) else { return nil }; source = SearchSource(id: current.id, displayName: current.displayName, isOnline: current.isOnline && current.store === hit.source.store, store: hit.source.store) }
        else { source = hit.source }
        let store = hit.source.store, id = hit.id
        return store.read {
            guard Int(id) < store.count, store.isLive(id) else { return nil }
            let name = store.name(id), parent = store.parentPath(id), kind = store.kind[Int(id)]
            let path = parent == "/" ? "/" + name : parent + "/" + name
            return ResultItem(detail: result.detail(at: row), id: id, source: source, name: name, parentPath: parent, path: path,
                              size: store.size(id), modified: store.modified(id), flags: store.flags[Int(id)], kind: kind,
                              applicationTitle: kind == 2 ? applicationTitle?(path) : nil)
        }
    }
    var selectedItem: ResultItem? { actionsSuspended ? nil : item(at: selectedRow) }
    var selectedItems: [ResultItem] {
        guard !actionsSuspended else { return [] }
        return selectedRows.compactMap { item(at: $0) }
    }
    func deselect() {
        let changed = selectedRow != -1 || !selectedRows.isEmpty
        let previous = selectedRows
        selectedRows = IndexSet(); selectionPivot = nil; selectedRow = -1
        for row in previous { updateAccessories(at: row) }
        syncTableSelection(); grid.select(rows: IndexSet(), primary: -1, reveal: false); updateSelection(animated: false)
        if changed && !refreshing { rememberSelection(); recomputeHover(); onSelection?() }
    }
    func select(_ row: Int, repeatKey: Bool = false) {
        repeating = repeatKey; defer { repeating = false }
        setSelection(row, reveal: true)
    }
    func select(rows: IndexSet, primary: Int? = nil, reveal: Bool = false) {
        setSelection(rows, primary: primary, reveal: reveal)
    }
    func extendSelection(by delta: Int, linear: Bool = false, repeatKey: Bool = false) {
        guard let result, result.count > 0 else { return }
        repeating = repeatKey; defer { repeating = false }
        let step = delta * (gridMode && !linear ? grid.columns : 1)
        let pivot = selectionPivot ?? (selectedRow >= 0 ? selectedRow : 0)
        let current = selectedRow >= 0 ? selectedRow : pivot
        let rawTarget = current + step
        if !repeatKey && (rawTarget < 0 || rawTarget >= result.count) { nudge(delta) }
        let target = min(max(0, rawTarget), result.count - 1)
        selectionPivot = pivot
        setSelection(IndexSet(integersIn: min(pivot, target)...max(pivot, target)), primary: target, reveal: true)
    }
    @discardableResult
    func selectAll(limit: Int = 500) -> (count: Int, truncated: Bool) {
        guard let result, result.count > 0 else { return (0, false) }
        let count = min(result.count, limit)
        let rows = IndexSet(integersIn: 0..<count)
        selectionPivot = 0
        let primary = selectedRow >= 0 && rows.contains(selectedRow) ? selectedRow : 0
        setSelection(rows, primary: primary, reveal: false)
        return (count, result.count > limit)
    }
    private func setSelection(_ row: Int, reveal: Bool) {
        guard let result, result.count > 0, reveal || row >= 0 else { deselect(); return }
        let row = min(max(0, row), result.count - 1)
        selectionPivot = row
        setSelection(IndexSet(integer: row), primary: row, reveal: reveal)
    }
    private func setSelection(_ rows: IndexSet, primary: Int?, reveal: Bool) {
        guard let result, result.count > 0 else { deselect(); return }
        let valid = rows.filteredIndexSet { $0 >= 0 && $0 < result.count }
        guard !valid.isEmpty else { deselect(); return }
        let resolvedPrimary = primary.flatMap { valid.contains($0) ? $0 : nil } ?? valid.last!
        let changed = selectedRows != valid || selectedRow != resolvedPrimary
        let previous = selectedRows
        selectedRows = valid
        if valid.count == 1 { selectionPivot = resolvedPrimary }
        else if selectionPivot.map(valid.contains) != true { selectionPivot = valid.first }
        selectedRow = resolvedPrimary
        if (previous.count > 1) != (valid.count > 1) {
            table.enumerateAvailableRowViews { _, row in updateAccessories(at: row) }
        }
        syncTableSelection()
        if reveal && !gridMode { table.scrollRowToVisible(resolvedPrimary) }
        if gridMode { grid.select(rows: valid, primary: resolvedPrimary, reveal: reveal) }
        if changed && !refreshing {
            rememberSelection(); updateSelection(animated: !table.selectingWithPointer && valid.count == 1); recomputeHover(); onSelection?()
        }
    }
    private func syncTableSelection() {
        guard !gridMode else { return }
        let wasRefreshing = refreshing; refreshing = true
        defer { refreshing = wasRefreshing }
        let valid = selectedRows.filteredIndexSet { $0 >= 0 && $0 < table.numberOfRows }
        if !valid.isEmpty {
            table.selectRowIndexes(valid, byExtendingSelection: false)
        } else { table.deselectAll(nil) }
    }
    // Inactive views defer reloads until the next switch. Release prepared
    // cells on catalog replacement without rebuilding either presentation.
    func releaseInactiveItems() {
        if gridMode {
            table.enumerateAvailableRowViews { view, _ in
                (view.view(atColumn: 0) as? ResultCell)?.releaseItem()
            }
            tableNeedsReload = true
        } else {
            grid.releaseItems()
            gridNeedsReload = true
        }
    }
    private func reloadTable() {
        guard !gridMode else { tableNeedsReload = true; return }
        let wasRefreshing = refreshing; refreshing = true
        defer { refreshing = wasRefreshing; tableNeedsLocalization = false }
        tableNeedsReload = false
        if table.numberOfRows != (result?.count ?? 0) {
            table.reloadData()
        } else {
            // A hidden list can keep its prepared rows while the grid searches.
            // Rebind visible cells without rebuilding their AppKit view trees.
            table.enumerateAvailableRowViews { _, row in
                if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultCell {
                    configureCell(cell, row: row, onlyIfChanged: !tableNeedsLocalization)
                }
            }
        }
    }
    func move(_ delta: Int, repeatKey: Bool = false) {
        guard let result, result.count > 0 else { return }
        let target = selectedRow < 0 ? 0 : selectedRow + delta * (gridMode ? grid.columns : 1)
        if !repeatKey && (target < 0 || target >= result.count) { nudge(delta) }
        select(target, repeatKey: repeatKey)
    }
    func page(_ delta: Int, repeatKey: Bool = false) {
        let step = gridMode ? grid.pageSize : max(1, Int(scroll.contentSize.height / Theme.rowHeight))
        select(max(0, selectedRow) + delta * step, repeatKey: repeatKey)
    }
    private func updateSelection(animated: Bool, preserveInFlight: Bool = false) {
        if gridMode { grid.select(rows: selectedRows, primary: selectedRow, reveal: false); return }
        let multi = selectedRows.count > 1
        table.enumerateAvailableRowViews { rowView, _ in
            (rowView as? ResultRow)?.drawsMultiSelection = multi
        }
        if multi {
            selectionPlate.isHidden = true
            return
        }
        guard selectedRow >= 0, selectedRow < table.numberOfRows else { selectionPlate.isHidden = true; return }
        var rowRect = table.rect(ofRow: selectedRow)
        rowRect.size.width = scroll.contentView.bounds.width
        // Before the first layout an inset of a zero-width row produces CGRect.null.
        guard rowRect.width > 20, rowRect.height > 2 else { selectionPlate.isHidden = true; return }
        let rect = rowRect.insetBy(dx: 10, dy: 1)
        let first = selectionPlate.isHidden
        selectionPlate.isHidden = false
        if preserveInFlight, !animated, !first, selectionPlate.frame == rect { return }
        let animation: CABasicAnimation? = animated && !first && !Theme.Motion.reduced
            ? (repeating ? Theme.Motion.basic(Theme.Motion.selectionRepeat, .linear) : Theme.Motion.selection) : nil
        Theme.Motion.frame(selectionPlate, to: rect, using: animation)
    }
    private func nudge(_ direction: Int) {
        guard !Theme.Motion.reduced, let layer = table.layer else { return }
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.y")
        let current = layer.presentation()?.value(forKeyPath: "transform.translation.y") as? CGFloat ?? 0
        animation.values = [current, direction < 0 ? -Theme.Motion.nudgeOffset : Theme.Motion.nudgeOffset, 0]
        animation.keyTimes = [0, 0.5, 1]; animation.duration = Theme.Motion.nudge
        animation.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeOut)]
        layer.add(animation, forKey: "transform.translation.y")
    }
    func pressOpen(_ action: @escaping () -> Void) {
        guard !gridMode, !Theme.Motion.reduced, let layer = selectionPlate.layer else { action(); return }
        pressGeneration += 1; let token = pressGeneration
        pendingPress = true
        let pressed = Theme.Motion.centeredTransform(for: layer, scale: Theme.Motion.pressScale)
        Theme.Motion.animate(layer, "transform", to: NSValue(caTransform3D: pressed), using: Theme.Motion.basic(Theme.Motion.press))
        DispatchQueue.main.asyncAfter(deadline: .now() + Theme.Motion.press) { [weak self] in
            guard let self, self.pressGeneration == token, self.pendingPress else { return }
            self.pendingPress = false
            Theme.Motion.animate(layer, "transform", to: NSValue(caTransform3D: CATransform3DIdentity), using: Theme.Motion.basic(Theme.Motion.press))
            action()
        }
    }
    func cancelPress() {
        guard pendingPress else { return }
        pendingPress = false; pressGeneration += 1
        if let layer = selectionPlate.layer {
            Theme.Motion.animate(layer, "transform", to: NSValue(caTransform3D: CATransform3DIdentity), using: Theme.Motion.basic(Theme.Motion.press))
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { result?.count ?? 0 }
    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        // AppKit pools offscreen rows. A single ResultItem owns its full catalog.
        (rowView.view(atColumn: 0) as? ResultCell)?.releaseItem()
    }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let identifier = NSUserInterfaceItemIdentifier("row")
        let view = tableView.makeView(withIdentifier: identifier, owner: self) as? ResultRow ?? ResultRow(frame: .zero)
        view.identifier = identifier
        view.drawsMultiSelection = selectedRows.count > 1
        return view
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? ResultCell ?? ResultCell(frame: .zero)
        cell.identifier = identifier
        configureCell(cell, row: row)
        return cell
    }
    private func configureCell(_ cell: ResultCell, row: Int, onlyIfChanged: Bool = false) {
        if !onlyIfChanged {
            cell.actionsButton.title = L10n.text("hint.actions")
            cell.actionsButton.toolTip = L10n.text("workspace.actions")
            cell.actionsButton.setAccessibilityLabel(L10n.text("hint.actions"))
        }
        cell.actionsButton.onPress = { [weak self, weak cell] in
            guard let self, let cell, let displayed = cell.displayedResult,
                  let current = self.item(at: row), current.path == displayed.path,
                  current.source.store === displayed.source.store else { return }
            self.onPointerSelection?(); self.select(row)
            cell.actionsButton.releasePress()
            self.onContextMenu?(row)?.popUp(positioning: nil, at: NSPoint(x: 0, y: 30), in: cell.actionsButton)
        }
        if let item = item(at: row), let result {
            cell.configure(item, query: result.query, icons: icons, isFavorite: isFavorite?(item) ?? false, onToggleFavorite: { [weak self] in
                guard let self else { return }
                // A reused row must never apply a star click to a different file.
                guard let current = self.item(at: row), current.path == item.path, current.source.id == item.source.id else { return }
                self.select(row); self.onToggleFavorite?(current)
            }, onlyIfChanged: onlyIfChanged)
            cell.showAccessories(alwaysShowAccessories || (selectedRows.count <= 1 && row == selectedRow) || row == hoverRow)
        }
    }
    private func rememberSelection() {
        if let item = selectedItem { selectionIdentity = (item.source.id, item.source.store, item.id, item.path) }
        else if selectedRow < 0 || result?.count == 0 { selectionIdentity = nil }
    }
    private func pointerPrimary(in rows: IndexSet) -> Int? {
        // AppKit reports the whole added range. The active end is the one
        // away from the anchor, including when the user extends upwards.
        let added = rows.subtracting(selectedRows)
        if let pivot = selectionPivot, let last = added.last, last < pivot { return added.first }
        if let last = added.last { return last }
        if rows.contains(selectedRow) { return selectedRow }
        if let pivot = selectionPivot, selectedRow < pivot { return rows.first }
        return rows.last
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !refreshing, !gridMode else { return }
        let rows = table.selectedRowIndexes
        let primary = pointerPrimary(in: rows)
        let wasMulti = selectedRows.count > 1
        selectedRows = rows
        if rows.isEmpty {
            selectedRow = -1; selectionPivot = nil
        } else if rows.count == 1, let only = rows.first {
            selectedRow = only; selectionPivot = only
        } else if let primary {
            selectedRow = primary
            if selectionPivot.map(rows.contains) != true { selectionPivot = rows.first }
        }
        if wasMulti != (rows.count > 1) {
            table.enumerateAvailableRowViews { _, row in updateAccessories(at: row) }
        }
        rememberSelection(); updateSelection(animated: !table.selectingWithPointer && rows.count == 1); recomputeHover(); onSelection?()
    }
    @objc private func doubleClicked() { if table.clickedRow >= 0 { onOpen?() } }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard !actionsSuspended, let item = item(at: row), item.source.isOnline else { return nil }
        return NSURL(fileURLWithPath: item.path)
    }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        dragging = true; hideHover(immediately: true); onDragging?(true)
    }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false; finishInteraction(); onDragging?(false)
    }
}
