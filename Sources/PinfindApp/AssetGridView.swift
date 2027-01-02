import AppKit
import PinfindCore
import QuickLookThumbnailing
import ImageIO

private final class AssetTile: FlippedView {
    let image = NSImageView(), name = Theme.label(12.5, .medium, .labelColor), detail = Theme.label(10.5, .regular, .secondaryLabelColor)
    let location = Theme.label(11, .regular, Theme.Ink.glassDetail)
    let star = FavoriteStarButton(frame: .zero)
    let actions = ToolbarButton(symbol: "ellipsis")
    var selected = false { didSet { if selected != oldValue { needsDisplay = true } } }
    var onOpen: (() -> Void)?, menuProvider: (() -> NSMenu?)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.cornerRadius = Theme.Surface.sectionRadius; layer?.cornerCurve = .continuous
        image.imageScaling = .scaleProportionallyUpOrDown
        name.lineBreakMode = .byTruncatingMiddle; location.lineBreakMode = .byTruncatingHead
        actions.iconOnly = true; actions.title = L10n.text("hint.actions")
        actions.toolTip = L10n.text("workspace.actions"); actions.setAccessibilityLabel(L10n.text("hint.actions"))
        actions.onPress = { [weak self] in
            guard let self else { return }
            self.actions.releasePress()
            self.menuProvider?()?.popUp(positioning: nil, at: NSPoint(x: 0, y: 30), in: self.actions)
        }
        [image, name, detail, location, star, actions].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        let width = bounds.width - 24
        Theme.place(image, NSRect(x: 12, y: 10, width: width, height: 94))
        Theme.place(name, NSRect(x: 12, y: 110, width: width, height: 18))
        Theme.place(location, NSRect(x: 12, y: 130, width: width - 64, height: 16))
        Theme.place(detail, NSRect(x: 12, y: 147, width: width - 64, height: 16))
        Theme.place(star, NSRect(x: bounds.width - 72, y: 130, width: 32, height: 32))
        Theme.place(actions, NSRect(x: bounds.width - 40, y: 130, width: 32, height: 32))
    }
    override var wantsUpdateLayer: Bool { true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (selected ? Theme.accent.withAlphaComponent(0.16) : NSColor.labelColor.withAlphaComponent(0.045)).cgColor
            layer?.borderColor = Theme.accent.withAlphaComponent(0.55).cgColor
            layer?.borderWidth = selected ? 1 : 0
        }
    }
    override func mouseDown(with event: NSEvent) { super.mouseDown(with: event); if event.clickCount == 2 { onOpen?() } }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
}

private final class AssetGridItem: NSCollectionViewItem {
    var token = UUID()
    var preview: Operation?
    var metadataWork: Operation?
    var displayedItem: ResultItem?
    var imageItem: ResultItem?
    var hasThumbnail = false
    var displayedFavorite = false
    func cancelPreview() { token = UUID(); preview?.cancel(); preview = nil; metadataWork?.cancel(); metadataWork = nil; displayedItem = nil }
    var tile: AssetTile { view as! AssetTile }
    override func loadView() { view = AssetTile(frame: NSRect(x: 0, y: 0, width: 200, height: 174)) }
    override var isSelected: Bool { didSet { tile.selected = isSelected } }
    func clear() {
        cancelPreview(); imageItem = nil; hasThumbnail = false; displayedFavorite = false
        tile.image.image = nil; tile.toolTip = nil; tile.setAccessibilityLabel(nil)
        tile.name.stringValue = ""; tile.location.stringValue = ""; tile.detail.stringValue = ""
        tile.location.toolTip = nil; tile.detail.toolTip = nil
        tile.star.onPress = nil; tile.onOpen = nil; tile.menuProvider = nil
        tile.star.isFavorite = false; tile.star.isEnabled = false; tile.actions.isEnabled = false
    }
    override func prepareForReuse() { super.prepareForReuse(); clear() }
}

private final class AssetCollection: NSCollectionView {
    override var acceptsFirstResponder: Bool { false }
}

final class AssetGridView: FlippedView, NSCollectionViewDataSource, NSCollectionViewDelegate {
    let collection: NSCollectionView = AssetCollection()
    let scroll = ResultScrollView()
    private let flow = AssetGridLayout()
    var pageSize: Int { flow.pageSize(height: scroll.contentView.bounds.height) }
    private let metadata = AssetMetadataReader(), work = OperationQueue(), imageWork = OperationQueue(), metadataWork = OperationQueue()
    private let icons = IconProvider(pixelSize: 256)
    private let thumbnails = NSCache<NSString, NSImage>()
    private(set) var reloadCount = 0
    private var generation = 0
    private var scrolling = false
    func setScrolling(_ value: Bool) {
        guard scrolling != value else { return }
        scrolling = value
        icons.setPaused(value)
        if value { suspendPreviews() }
        else if !isHidden { refreshVisibleItems() }
    }
    var count = 0
    var item: ((Int) -> ResultItem?)?, isFavorite: ((ResultItem) -> Bool)?
    var onSelect: ((Int) -> Void)?, onSelectionChange: ((IndexSet, Int) -> Void)?, onFavorite: ((ResultItem) -> Void)?
    var onOpen: (() -> Void)?, onMenu: ((Int) -> NSMenu?)?, onDragging: ((Bool) -> Void)?
    private var syncingSelection = false
    var columns: Int { max(1, Int((scroll.contentView.bounds.width - 22) / 206)) }
    override init(frame: NSRect) {
        super.init(frame: frame)
        work.maxConcurrentOperationCount = 2; work.qualityOfService = .utility; thumbnails.countLimit = 250; thumbnails.totalCostLimit = 48 * 1024 * 1024
        imageWork.maxConcurrentOperationCount = 2; imageWork.qualityOfService = .userInitiated
        metadataWork.maxConcurrentOperationCount = 1; metadataWork.qualityOfService = .utility
        collection.autoresizingMask = [.width]
        collection.collectionViewLayout = flow; collection.backgroundColors = [.clear]; collection.isSelectable = true
        collection.allowsMultipleSelection = true
        collection.register(AssetGridItem.self, forItemWithIdentifier: .init("asset")); collection.dataSource = self; collection.delegate = self
        collection.setDraggingSourceOperationMask(.copy, forLocal: false)
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.documentView = collection; addSubview(scroll)
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fitColumns), name: NSView.frameDidChangeNotification, object: scroll.contentView)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { NotificationCenter.default.removeObserver(self) }
    override func layout() {
        super.layout()
        if scroll.frame != bounds { scroll.frame = bounds }
        fitColumns()
    }
    @objc private func fitColumns() {
        // A legacy scroller reduces the viewport after content is laid out.
        // Recompute against that viewport so four tiles do not wrap to three.
        let width = scroll.contentView.bounds.width
        guard width > 33 else { return }
        let size = NSSize(width: max(1, floor((width - 33 - CGFloat(columns - 1) * 10) / CGFloat(columns))), height: 174)
        if flow.itemSize != size || flow.columns != columns { flow.itemSize = size; flow.columns = columns; flow.invalidateLayout() }
        if collection.frame.width != width { collection.setFrameSize(NSSize(width: width, height: collection.frame.height)) }
    }
    func reload(count: Int, selection: Int) {
        reload(count: count, selection: selection >= 0 ? IndexSet(integer: selection) : IndexSet(), primary: selection)
    }
    func reload(count: Int, selection: IndexSet, primary: Int = -1) {
        reloadCount += 1; generation += 1; suspendPreviews(); self.count = count; collection.reloadData()
        select(rows: selection, primary: primary, reveal: false)
    }
    func refreshVisibleItems() {
        for indexPath in collection.indexPathsForVisibleItems() {
            guard let cell = collection.item(at: indexPath) as? AssetGridItem else { continue }
            configure(cell, at: indexPath)
        }
    }
    func suspendPreviews() {
        work.cancelAllOperations(); imageWork.cancelAllOperations(); metadataWork.cancelAllOperations()
        for case let cell as AssetGridItem in collection.visibleItems() { cell.cancelPreview() }
    }
    func releaseItems() {
        for case let cell as AssetGridItem in collection.visibleItems() { cell.clear() }
    }
    func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
        // The cached image identity and actions also hold the old catalog.
        (item as? AssetGridItem)?.clear()
    }
    func resetScroll() { scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView) }
    func select(_ row: Int, reveal: Bool) {
        select(rows: row >= 0 ? IndexSet(integer: row) : IndexSet(), primary: row, reveal: reveal)
    }
    func select(rows: IndexSet, primary: Int, reveal: Bool) {
        let valid = rows.filteredIndexSet { $0 >= 0 && $0 < count }
        syncingSelection = true
        defer { syncingSelection = false }
        let paths = Set(valid.map { IndexPath(item: $0, section: 0) })
        if collection.selectionIndexPaths != paths { collection.selectionIndexPaths = paths }
        let focus = primary >= 0 && primary < count ? primary : valid.first
        if reveal, let focus, let attributes = flow.layoutAttributesForItem(at: IndexPath(item: focus, section: 0)) {
            // Reveal the exact fixed-grid rect, including items far outside
            // the collection's currently prepared region.
            collection.scrollToVisible(attributes.frame)
        }
    }
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { count }
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = collectionView.makeItem(withIdentifier: .init("asset"), for: indexPath) as! AssetGridItem
        configure(cell, at: indexPath)
        return cell
    }
    private func configure(_ cell: AssetGridItem, at indexPath: IndexPath) {
        guard let file = item?(indexPath.item) else { cell.clear(); return }
        let favorite = isFavorite?(file) ?? false
        if cell.displayedItem?.sameDisplay(as: file) == true, cell.displayedFavorite == favorite { return }
        // Cancelling work during a gesture must not discard an already loaded image.
        let keepImage = cell.imageItem.map { $0.path == file.path && $0.modified == file.modified && $0.size == file.size && $0.source.isOnline == file.source.isOnline && $0.flags == file.flags && $0.kind == file.kind } ?? false
        cell.imageItem = file
        if !keepImage { cell.hasThumbnail = false }
        cell.displayedItem = file; cell.displayedFavorite = favorite
        let token = UUID(); cell.token = token; let currentGeneration = generation
        let directory = file.flags & PinfindFlag.dir != 0 && file.flags & PinfindFlag.package == 0
        let caption = file.sizeDescription
        let page = file.detail?.matchedPage.map { L10n.text("workspace.page", String($0)) }
        let semantic = file.detail?.semanticScore == nil ? nil : L10n.text("semantic.match")
        let primary = file.source.isOnline ? (semantic ?? caption) : L10n.text("source.offline")
        let displayCaption = primary + (page.map { " · " + $0 } ?? "")
        cell.tile.name.stringValue = file.displayName; cell.tile.detail.stringValue = displayCaption
        cell.tile.location.stringValue = Presentation.abbreviate(path: file.parentPath, home: NSHomeDirectory())
        cell.tile.location.toolTip = file.parentPath
        cell.tile.detail.lineBreakMode = page == nil ? .byTruncatingTail : .byTruncatingHead
        cell.tile.detail.toolTip = displayCaption
        cell.tile.toolTip = (file.detail?.detail).map { $0 + "\n" + file.path } ?? file.path; cell.tile.setAccessibilityLabel(file.displayName)
        cell.tile.star.isEnabled = true; cell.tile.actions.isEnabled = true
        cell.tile.star.isFavorite = favorite
        // A live result may disappear or change sources between drawing and clicking.
        let selectCurrent = { [weak self] () -> ResultItem? in
            guard let self, (self.superview as? ResultsView)?.actionsSuspended != true,
                  indexPath.item < self.count, let current = self.item?(indexPath.item),
                  current.id == file.id, current.path == file.path, current.source.id == file.source.id,
                  current.source.store === file.source.store else { return nil }
            self.onSelect?(indexPath.item)
            return current
        }
        cell.tile.star.onPress = { [weak self] in
            if let current = selectCurrent() { self?.onFavorite?(current) }
        }
        cell.tile.onOpen = { [weak self] in if selectCurrent() != nil { self?.onOpen?() } }
        cell.tile.menuProvider = { [weak self] in
            guard let self, (self.superview as? ResultsView)?.actionsSuspended != true,
                  indexPath.item < self.count, let current = self.item?(indexPath.item),
                  current.id == file.id, current.path == file.path, current.source.id == file.source.id,
                  current.source.store === file.source.store else { return nil }
            if !(self.collection.selectionIndexPaths.contains(indexPath) && self.collection.selectionIndexPaths.count > 1) {
                self.onSelect?(indexPath.item)
            }
            return self.onMenu?(indexPath.item)
        }
        cell.preview?.cancel(); cell.preview = nil
        cell.metadataWork?.cancel(); cell.metadataWork = nil
        let cacheKey = file.path + ":" + String(file.modified.timeIntervalSince1970) + ":" + String(file.size)
        let cached = file.source.isOnline ? thumbnails.object(forKey: cacheKey as NSString) : nil
        if let cached { cell.hasThumbnail = true; cell.tile.image.image = cached }
        if !cell.hasThumbnail {
            // Use the same full-color file/type icons as list results. Quick Look
            // is an enhancement; unsupported or unavailable previews retain this icon.
            cell.tile.image.image = icons.icon(name: file.name, path: file.path, flags: file.flags, kind: file.kind,
                resolveFileIcon: file.source.isOnline, isRelevant: { [weak cell] in cell?.token == token && cell?.hasThumbnail == false }) { [weak cell] image in
                guard let cell, cell.token == token, !cell.hasThumbnail else { return }; cell.tile.image.image = image
            }
        }
        // Keep cached images while moving; resume expensive previews once settled.
        if scrolling { cell.displayedItem = nil; return }
        guard file.source.isOnline, file.kind != 2, !directory else { return }
        // Metadata (especially video duration and Finder tags) must not delay an image.
        let details = BlockOperation(), reader = metadata
        details.addExecutionBlock { [weak self, weak cell, weak details] in
            guard details?.isCancelled == false else { return }
            let info = reader.read(path: file.path, modified: file.modified)
            DispatchQueue.main.async {
                guard let self, self.generation == currentGeneration, let cell, cell.token == token else { return }
                if page == nil && semantic == nil && !info.caption.isEmpty { cell.tile.detail.stringValue = info.caption }
                cell.tile.detail.toolTip = page == nil && !info.caption.isEmpty ? info.caption : displayCaption
            }
        }
        cell.metadataWork = details; metadataWork.addOperation(details)
        guard !cell.hasThumbnail, Self.shouldGenerateThumbnail(for: file.name) else { return }
        let receive: (NSImage?) -> Void = { [weak self, weak cell] image in
            guard let self, let image else { return }
            let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            self.thumbnails.setObject(image, forKey: cacheKey as NSString, cost: (cg?.bytesPerRow ?? 1360) * (cg?.height ?? 208))
            guard self.generation == currentGeneration, let cell, cell.token == token else { return }
            cell.hasThumbnail = true; cell.tile.image.image = image
        }
        let quickLook: () -> Void = { [weak self, weak cell] in
            guard let self, let cell, cell.token == token, !self.scrolling else { return }
            let operation = AssetPreviewOperation(file: file, completion: receive)
            cell.preview = operation; self.work.addOperation(operation)
        }
        if file.kind == 4 {
            // ImageIO downsamples off-main; a slow document preview cannot block
            // the visible photos. Unsupported image formats still get Quick Look.
            let operation = AssetPreviewOperation(file: file, directImage: true) { image in
                if let image { receive(image) } else { quickLook() }
            }
            cell.preview = operation; imageWork.addOperation(operation)
        } else { quickLook() }
    }
    static func shouldGenerateThumbnail(for name: String) -> Bool {
        // Quick Look often renders an empty viewport for script-driven pages.
        switch (name as NSString).pathExtension.lowercased() {
        case "html", "htm", "xhtml": return false
        default: return true
        }
    }
    private func reportCollectionSelection(preferred: Int?) {
        guard !syncingSelection else { return }
        let rows = IndexSet(collection.selectionIndexPaths.map(\.item).filter { $0 >= 0 && $0 < count })
        let primary = preferred.flatMap { rows.contains($0) ? $0 : nil } ?? rows.last ?? -1
        if let onSelectionChange { onSelectionChange(rows, primary) }
        else if primary >= 0 { onSelect?(primary) }
    }
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        reportCollectionSelection(preferred: indexPaths.map(\.item).max())
    }
    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        reportCollectionSelection(preferred: nil)
    }
    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        guard (superview as? ResultsView)?.actionsSuspended != true,
              let file = item?(indexPath.item), file.source.isOnline else { return nil }
        return NSURL(fileURLWithPath: file.path)
    }
    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) { onDragging?(true) }
    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) { onDragging?(false) }
}

// Independently bounded image and Quick Look queues; both honor cell cancellation.
private final class AssetPreviewOperation: Operation, @unchecked Sendable {
    private static let cancellationQueue = DispatchQueue(label: "io.github.kains2866.pinfind.preview-cancel", qos: .utility)
    private let file: ResultItem, directImage: Bool
    private let completion: (NSImage?) -> Void
    private let requestLock = NSLock()
    private let completionSignal = DispatchSemaphore(value: 0)
    private var request: QLThumbnailGenerator.Request?
    init(file: ResultItem, directImage: Bool = false, completion: @escaping (NSImage?) -> Void) {
        self.file = file; self.directImage = directImage; self.completion = completion
    }
    override func cancel() {
        guard !isCancelled else { return }
        super.cancel()
        requestLock.lock(); let request = self.request; requestLock.unlock()
        // Cancellation may contact the preview service; keep that IPC off the scrolling thread too.
        if let request { Self.cancellationQueue.async { QLThumbnailGenerator.shared.cancel(request) } }
        completionSignal.signal()
    }
    override func main() {
        autoreleasepool {
            guard !isCancelled else { return }
            // No FileProvider/URL resource-value IPC or cloud download for previews.
            guard LocalFileAccess.metadata(file.path) != nil else { return }
            let url = URL(fileURLWithPath: file.path)
            if directImage {
                let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
                let cg = source.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 416,
                    kCGImageSourceShouldCacheImmediately: true
                ] as CFDictionary) }
                let image = cg.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
                DispatchQueue.main.async { if !self.isCancelled { self.completion(image) } }
                return
            }
            guard !isCancelled else { return }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: NSSize(width: 340, height: 208), scale: 1, representationTypes: .thumbnail)
            requestLock.lock(); self.request = request; requestLock.unlock()
            guard !isCancelled else { return }
            let ready = completionSignal
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] representation, _ in
                defer { ready.signal() }
                DispatchQueue.main.async {
                    guard let self, !self.isCancelled, let representation else { return }
                    self.completion(representation.nsImage)
                }
            }
            if isCancelled { QLThumbnailGenerator.shared.cancel(request) }
            // A provider that fails to finish must not occupy a worker indefinitely.
            if ready.wait(timeout: .now() + 3) == .timedOut { cancel() }
            requestLock.lock(); self.request = nil; requestLock.unlock()
        }
    }
}
