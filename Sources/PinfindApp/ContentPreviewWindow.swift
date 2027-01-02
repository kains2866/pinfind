import AppKit
import PDFKit
import PinfindCore

struct ContentMatchIndex {
    let preview: ExtractedTextPreview
    func matches(_ needle: String) -> [NSRange] {
        ContentNeedle(needle).ranges(in: preview.text, limit: 1000)
    }
    func page(at offset: Int) -> Int? {
        preview.segments.first { offset >= $0.offset && offset < $0.offset + $0.length }?.page
    }
    func line(at offset: Int) -> Int {
        lines(for: [NSRange(location: max(0, offset), length: 0)])[0]
    }
    /// Match offsets are ordered. Scan the original text once, including CRLF as one line ending.
    func lines(for ranges: [NSRange]) -> [Int] {
        var units = preview.text.utf16.makeIterator(), consumed = 0, line = 1, afterCR = false
        return ranges.map { match in
            while consumed < match.location, let unit = units.next() {
                switch unit {
                case 10: if !afterCR { line += 1 }
                case 11...13, 0x85, 0x2028, 0x2029: line += 1
                default: break
                }
                afterCR = unit == 13; consumed += 1
            }
            return line
        }
    }
    func context(around range: NSRange) -> NSRange {
        let text = preview.text as NSString, start = max(0, range.location - 250)
        return text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: min(text.length - start, range.length + 500)))
    }
    static func currentStamp(_ url: URL) -> String? {
        guard let s = LocalFileAccess.metadata(url.path), s.st_size <= Int64(ContentFileFormats.maximumBytes) else { return nil }
        return "\(s.st_dev):\(s.st_ino):\(s.st_size):\(s.st_mtimespec.tv_sec):\(s.st_mtimespec.tv_nsec)"
    }
    static func reveal(_ page: PDFPage, in view: PDFView, needle: String?) {
        view.clearSelection(); view.go(to: page)
        guard let needle, let text = page.string, let match = ContentNeedle(needle).ranges(in: ContentNeedle.pdfText(text)).first,
              let selection = page.selection(for: match) else { return }
        view.setCurrentSelection(selection, animate: false)
        view.scrollSelectionToVisible(nil)
    }
}

final class ContentPreviewWindow: NSWindowController, NSSearchFieldDelegate, NSWindowDelegate {
    private let preview: ExtractedTextPreview
    private let index: ContentMatchIndex
    private let textView = NSTextView()
    private let find = NSSearchField()
    private let status = NSTextField(labelWithString: "")
    private let fold = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let openPage = ChromeButton("", style: .plain, size: 12, weight: .medium)
    private(set) var matches = [NSRange](), position = -1
    private var pdfWindow: NSWindowController?
    private var request = 0
    private var lines = [Int]()
    private let matchQueue = DispatchQueue(label: FileSearchProfile.identifier + ".preview-find", qos: .userInitiated)
    private var pending: DispatchWorkItem?
    private var rendered: NSRange?
    private var previewKeys: PreviewKeys?, pdfKeys: PreviewKeys?
    var onClose: (() -> Void)?
    private final class PreviewWindow: NSWindow {
        var onOrderOut: (() -> Void)?
        override func orderOut(_ sender: Any?) {
            super.orderOut(sender)
            onOrderOut?()
        }
    }
    init(preview: ExtractedTextPreview, query: String, snapshot: Bool = false) {
        self.preview = preview; index = ContentMatchIndex(preview: preview)
        let window = PreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 620), styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: window)
        window.delegate = self
        window.onOrderOut = { [weak self] in
            guard let self else { return }
            self.request += 1; self.pending?.cancel(); self.pending = nil
            self.pdfKeys = nil; self.pdfWindow?.close(); self.pdfWindow = nil
        }
        previewKeys = PreviewKeys(window: window) { [weak self] in self?.close() }
        window.title = URL(fileURLWithPath: preview.path).lastPathComponent + " · " + L10n.text("workspace.textPreview")
        window.isReleasedWhenClosed = false; window.minSize = NSSize(width: 600, height: 350)
        window.isOpaque = false; window.backgroundColor = .clear; window.titlebarAppearsTransparent = true
        let container = PanelSurface(snapshot: snapshot); window.contentView = container
        let path = NSTextField(wrappingLabelWithString: preview.path)
        path.font = .systemFont(ofSize: 11); path.textColor = Theme.Ink.glassDetail; path.isSelectable = true; path.maximumNumberOfLines = 2
        find.placeholderString = L10n.text("workspace.findText"); find.delegate = self; find.stringValue = query
        let previous = ChromeButton("↑", style: .plain, size: 15, weight: .medium)
        let next = ChromeButton("↓", style: .plain, size: 15, weight: .medium)
        previous.onPress = { [weak self] in self?.move(-1) }; next.onPress = { [weak self] in self?.move(1) }
        previous.setAccessibilityLabel(L10n.local("上一个匹配", "Previous Match")); next.setAccessibilityLabel(L10n.local("下一个匹配", "Next Match"))
        let toolbar = NSStackView(views: [find, previous, next, status]); toolbar.spacing = 8; toolbar.alignment = .centerY
        find.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        for button in [previous, next] { button.widthAnchor.constraint(equalToConstant: 32).isActive = true; button.heightAnchor.constraint(equalToConstant: 30).isActive = true }
        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular); status.setContentHuggingPriority(.required, for: .horizontal)
        fold.title = L10n.text("workspace.foldMatches"); fold.target = self; fold.action = #selector(toggleFold)
        let copy = ChromeButton(L10n.text("workspace.copyAll"), style: .plain, size: 12, weight: .medium)
        copy.onPress = { [weak self] in self?.copyText() }; copy.widthAnchor.constraint(equalToConstant: 100).isActive = true
        openPage.title = L10n.text("workspace.openPage"); openPage.widthAnchor.constraint(equalToConstant: 150).isActive = true
        openPage.onPress = { [weak self] in self?.showPDFPage() }
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let actions = NSStackView(views: [fold, spacer, openPage, copy]); actions.alignment = .centerY; actions.spacing = 8
        let origin = !preview.isCached ? L10n.text("workspace.previewExtracted") : (preview.isOnline ? L10n.local("本机内容缓存", "Local content cache") : L10n.local("离线内容缓存 · 重新连接磁盘后可打开原文件", "Offline cache · Reconnect to open the original"))
        let note = NSTextField(wrappingLabelWithString: origin + (preview.note.isEmpty ? "" : " · " + preview.note))
        note.font = .systemFont(ofSize: 11); note.textColor = Theme.Ink.glassDetail
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.borderType = .noBorder
        scroll.wantsLayer = true; scroll.layer?.cornerRadius = Theme.Surface.sectionRadius
        scroll.layer?.cornerCurve = .continuous; scroll.layer?.masksToBounds = true
        textView.textColor = .textColor; textView.backgroundColor = .textBackgroundColor
        textView.applyGlassSelection()
        textView.isEditable = false; textView.isSelectable = true; textView.isRichText = false
        textView.font = .systemFont(ofSize: 14); textView.textContainerInset = NSSize(width: 14, height: 14)
        textView.isVerticallyResizable = true; textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]; textView.textContainer?.widthTracksTextView = true
        if longDocument && !query.isEmpty { fold.state = .on }
        textView.layoutManager?.allowsNonContiguousLayout = true
        scroll.documentView = textView
        for item in [path, toolbar, actions, note, scroll] { item.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(item) }
        NSLayoutConstraint.activate([
            path.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18), path.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18), path.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 14),
            toolbar.leadingAnchor.constraint(equalTo: path.leadingAnchor), toolbar.trailingAnchor.constraint(equalTo: path.trailingAnchor), toolbar.topAnchor.constraint(equalTo: path.bottomAnchor, constant: 12),
            actions.leadingAnchor.constraint(equalTo: path.leadingAnchor), actions.trailingAnchor.constraint(equalTo: path.trailingAnchor), actions.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 6), actions.heightAnchor.constraint(equalToConstant: 30),
            note.leadingAnchor.constraint(equalTo: path.leadingAnchor), note.trailingAnchor.constraint(equalTo: path.trailingAnchor), note.topAnchor.constraint(equalTo: actions.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16), scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16), scroll.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 10), scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16)
        ])
        window.initialFirstResponder = textView
        window.center(); updateMatches()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func close() {
        request += 1; pending?.cancel(); pending = nil
        previewKeys = nil; pdfKeys = nil; pdfWindow?.close(); pdfWindow = nil
        super.close()
    }
    func windowWillClose(_ notification: Notification) {
        request += 1; pending?.cancel(); pending = nil
        previewKeys = nil; pdfKeys = nil; pdfWindow?.close(); pdfWindow = nil
        onClose?()
    }
    func controlTextDidChange(_ obj: Notification) { updateMatches() }
    private var longDocument: Bool { preview.text.utf8.count > 200_000 }
    private func updateMatches() {
        request += 1; pending?.cancel(); pending = nil
        let query = find.stringValue, index = self.index, token = request
        guard longDocument && !query.isEmpty else {
            let found = index.matches(query)
            apply(found, lines: index.lines(for: found)); return
        }
        matches = []; lines = []; position = -1
        openPage.isEnabled = false; openPage.isHidden = preview.segments.isEmpty
        status.stringValue = L10n.local("正在查找…", "Finding matches…")
        let work = DispatchWorkItem { [weak self] in
            let found = index.matches(query), lines = index.lines(for: found)
            DispatchQueue.main.async {
                guard let self, self.request == token else { return }
                self.pending = nil; self.apply(found, lines: lines)
            }
        }
        pending = work; matchQueue.asyncAfter(deadline: .now() + 0.06, execute: work)
    }
    private func apply(_ ranges: [NSRange], lines: [Int]) {
        self.lines = lines; matches = ranges; position = matches.isEmpty ? -1 : 0
        renderMatch(refresh: true)
    }
    private func move(_ delta: Int) {
        if !matches.isEmpty { position = (position + delta + matches.count) % matches.count }
        renderMatch()
    }
    @objc private func toggleFold() { renderMatch() }
    private func renderMatch(refresh: Bool = false) {
        guard pending == nil else { return }
        let match = matches.indices.contains(position) ? matches[position] : nil
        let full = NSRange(location: 0, length: preview.text.utf16.count)
        let slice = fold.state == .on && !find.stringValue.isEmpty ? match.map { index.context(around: $0) } ?? NSRange(location: 0, length: 0) : full
        let offset = slice.location
        if refresh || rendered != slice {
            if rendered != slice {
                textView.string = slice == full ? preview.text : (preview.text as NSString).substring(with: slice)
                rendered = slice
            }
            let storage = textView.textStorage
            storage?.beginEditing()
            storage?.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: slice.length))
            for range in matches where range.location >= offset && NSMaxRange(range) <= NSMaxRange(slice) {
                let translated = NSRange(location: range.location - offset, length: range.length)
                storage?.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.3), range: translated)
            }
            storage?.endEditing()
        }
        if let match {
            let range = NSRange(location: match.location - offset, length: match.length)
            textView.setSelectedRange(range); textView.scrollRangeToVisible(range)
            let location = index.page(at: match.location).map { L10n.text("workspace.page", String($0)) } ?? L10n.text("workspace.line", String(lines[position]))
            status.stringValue = "\(position + 1)/\(matches.count)" + (matches.count == 1000 ? "+" : "") + " · " + location
        } else {
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            status.stringValue = find.stringValue.isEmpty ? L10n.text("workspace.enterMatch") : L10n.local("无匹配", "No matches")
        }
        openPage.isHidden = preview.segments.isEmpty
        openPage.isEnabled = preview.isOnline && match.flatMap { index.page(at: $0.location) } != nil
    }
    private func copyText() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(preview.text, forType: .string) }
    private func showPDFPage() {
        guard preview.isOnline, matches.indices.contains(position), let page = index.page(at: matches[position].location) else { return }
        request += 1; let token = request, preview = self.preview, url = URL(fileURLWithPath: preview.path)
        status.stringValue = L10n.text("workspace.pdfLoading")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let stamp = ContentMatchIndex.currentStamp(url)
            let document = stamp != nil && stamp == preview.sourceStamp ? PDFDocument(url: url) : nil
            let current = stamp == ContentMatchIndex.currentStamp(url)
            DispatchQueue.main.async {
                guard let self, self.request == token, self.window?.isVisible == true else { return }
                guard current, let document, let target = document.page(at: page - 1) else { self.status.stringValue = L10n.text("workspace.stalePreview"); return }
                let view = PDFView(); view.document = document; view.autoScales = true
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 700), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
                window.title = url.lastPathComponent + " · " + L10n.text("workspace.page", String(page)); window.contentView = view; window.isReleasedWhenClosed = false; window.center()
                self.pdfWindow?.close(); self.pdfWindow = NSWindowController(window: window)
                self.pdfKeys = PreviewKeys(window: window) { [weak window] in window?.close() }
                self.pdfWindow?.showWindow(nil)
                ContentMatchIndex.reveal(target, in: view, needle: self.find.stringValue)
                self.renderMatch()
            }
        }
    }
}
