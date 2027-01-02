import AppKit

/// Window-scoped interception runs before Quick Look's remote content view.
/// Space remains text input in an editable find field; it closes read-only previews.
final class PreviewKeys {
    private weak var window: NSWindow?
    private let close: () -> Void
    private var monitor: Any?
    private var closeObserver: NSObjectProtocol?
    var isActive: Bool { monitor != nil }
    init(window: NSWindow, close: @escaping () -> Void) {
        self.window = window; self.close = close
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event) == true ? nil : event
        }
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            self?.invalidate()
        }
    }
    func invalidate() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver); self.closeObserver = nil }
    }
    deinit { invalidate() }
    @discardableResult func handle(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, let window, window.isVisible,
              event.window === window else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 53 && flags.isEmpty {
            if let editor = window.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
            close(); return true
        }
        if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "y" {
            close(); return true
        }
        guard event.keyCode == 49, flags.isEmpty else { return false }
        if let editor = window.firstResponder as? NSTextView, editor.isEditable || editor.hasMarkedText() { return false }
        close(); return true
    }
}
