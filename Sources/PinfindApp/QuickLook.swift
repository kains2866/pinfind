import AppKit
import Quartz
import PinfindCore

final class QuickLook: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    struct Revision: Equatable { let size: UInt64; let modified: Date }
    var selectedURL: (() -> URL?)?
    var selectedRevision: (() -> Revision?)?
    var onKey: ((NSEvent) -> Bool)?
    var onDismiss: (() -> Void)?
    var onResignActive: (() -> Void)?
    private(set) var displayedURL: URL?
    private(set) var reloadCount = 0
    private var keys: PreviewKeys?
    private var resignObserver: NSObjectProtocol?
    private var pending: DispatchWorkItem?
    private var displayedRevision: Revision?
    var isVisible: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }
    private func observeResignActive() {
        guard resignObserver == nil else { return }
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.displayedURL != nil || self.isVisible else { return }
            self.close(returnToOwner: false)
            self.onResignActive?()
        }
    }
    private func stopObservingResignActive() {
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver); self.resignObserver = nil }
    }
    func toggle() {
        if isVisible { close(returnToOwner: true) }
        else if let url = selectedURL?(), LocalFileAccess.metadata(url.path, allowDirectory: true) != nil {
            pending?.cancel(); displayedURL = url; displayedRevision = selectedRevision?()
            let panel = QLPreviewPanel.shared()!
            panel.makeKeyAndOrderFront(nil)
            // Quick Look can still think the inactive panel is open after an explicit order-out.
            if !panel.isVisible { panel.order(.above, relativeTo: 0) }
            keys = PreviewKeys(window: panel) { [weak self] in self?.close(returnToOwner: true) }
            observeResignActive()
            panel.reloadData(); reloadCount += 1
        }
    }
    deinit { pending?.cancel(); stopObservingResignActive() }
    func close(returnToOwner: Bool = false) {
        let wasVisible = isVisible
        pending?.cancel(); pending = nil
        stopObservingResignActive()
        keys = nil; displayedURL = nil; displayedRevision = nil
        if wasVisible, let panel = QLPreviewPanel.shared() {
            let wasKey = panel.isKeyWindow
            panel.orderOut(nil)
            // An inactive preview can remain ordered in when the display sleeps.
            // Dismiss it explicitly so it cannot reappear with a stale selection.
            if !wasKey && panel.isVisible { panel.order(.out, relativeTo: 0) }
        }
        if wasVisible && returnToOwner { onDismiss?() }
    }
    func windowWillClose(_ notification: Notification) {
        let hadPreview = displayedURL != nil
        stopObservingResignActive()
        keys = nil; pending?.cancel(); pending = nil; displayedURL = nil; displayedRevision = nil
        if hadPreview { DispatchQueue.main.async { [weak self] in self?.onDismiss?() } }
    }
    func begin(_ panel: QLPreviewPanel) {
        displayedURL = selectedURL?().flatMap { LocalFileAccess.metadata($0.path, allowDirectory: true) != nil ? $0 : nil }
        displayedRevision = selectedRevision?()
        panel.dataSource = self; panel.delegate = self
        keys = PreviewKeys(window: panel) { [weak self] in self?.close(returnToOwner: true) }
        observeResignActive()
    }
    func end(_ panel: QLPreviewPanel) {
        stopObservingResignActive()
        keys = nil; pending?.cancel(); pending = nil; panel.dataSource = nil; panel.delegate = nil
    }
    func refresh() {
        guard isVisible else { return }
        pending?.cancel(); pending = nil
        guard let url = selectedURL?() else { close(returnToOwner: true); return }
        let revision = selectedRevision?()
        guard url != displayedURL || revision != displayedRevision else { return }
        // Index refreshes often reselect the same row. Do not restart the preview
        // provider for that file, and coalesce rapid arrow-key navigation.
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isVisible, self.selectedURL?() == url, self.selectedRevision?() == revision else { return }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let local = LocalFileAccess.metadata(url.path, allowDirectory: true) != nil
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isVisible, self.selectedURL?() == url, self.selectedRevision?() == revision else { return }
                    guard local else { self.close(returnToOwner: true); return }
                    self.pending = nil; self.displayedURL = url; self.displayedRevision = revision
                    QLPreviewPanel.shared().reloadData(); self.reloadCount += 1
                }
            }
        }
        pending = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { displayedURL == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { displayedURL as NSURL? }
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown else { return false }
        if event.keyCode == 49, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty { close(returnToOwner: true); return true }
        if event.keyCode == 53 || (event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "y") {
            close(returnToOwner: true); return true
        }
        if [125, 126, 116, 121, 115, 119].contains(event.keyCode) {
            return onKey?(event) ?? false
        }
        return false
    }
}
