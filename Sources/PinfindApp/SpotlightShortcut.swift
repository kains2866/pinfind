import AppKit
import Carbon

/// Main-thread owner. The saved opt-in is distinct from the lifetime of the session tap.
final class SpotlightShortcut: NSObject, ObservableObject {
    enum State { case off, suspended, needsAccess, active, unavailable }
    @Published private(set) var state = State.off
    var enabled: Bool { state != .off }

    private static let key = "useSpotlightShortcut"
    private let defaults: UserDefaults
    private let trusted: () -> Bool
    private let requestAccess: () -> Void
    private let connect: (@escaping (SpotlightTapEvent) -> Void) -> SpotlightTap?
    private let activate: () -> Void
    private let now: () -> TimeInterval
    private let timeoutWindow: TimeInterval
    private let wakeRetryDelay: TimeInterval
    private var tap: SpotlightTap?
    private var wakeRetryWork: DispatchWorkItem?
    private var generation = 0
    private var running = false, sleeping = false, away = false, screenLocked = false
    private var lastTimeout: TimeInterval?
    private var unavailableSince: TimeInterval?
    static let screenLockedNotification = Notification.Name("com.apple.screenIsLocked")
    static let screenUnlockedNotification = Notification.Name("com.apple.screenIsUnlocked")

    init(defaults: UserDefaults = .standard, trusted: @escaping () -> Bool = AXIsProcessTrusted,
         requestAccess: @escaping () -> Void = Permissions.requestShortcutAccess,
         connect: @escaping (@escaping (SpotlightTapEvent) -> Void) -> SpotlightTap? = CommandSpaceTap.init,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         timeoutWindow: TimeInterval = 60, wakeRetryDelay: TimeInterval = 1.5,
         activate: @escaping () -> Void) {
        self.defaults = defaults
        self.trusted = trusted
        self.requestAccess = requestAccess
        self.connect = connect
        self.now = now
        self.timeoutWindow = timeoutWindow
        self.wakeRetryDelay = wakeRetryDelay
        self.activate = activate
    }

    static func matches(_ code: UInt32, _ modifiers: UInt32) -> Bool {
        code == kVK_Space && modifiers == cmdKey
    }

    func start() {
        guard !running else { return }
        running = true
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(sessionChanged), name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        for name in [Self.screenLockedNotification, Self.screenUnlockedNotification] {
            distributed.addObserver(self, selector: #selector(sessionChanged), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive), name: NSApplication.didBecomeActiveNotification, object: nil)
        if defaults.bool(forKey: Self.key) { apply(true) }
    }

    func stop() {
        running = false
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        disconnect()
        state = .off
        sleeping = false; away = false; screenLocked = false; unavailableSince = nil
    }

    func setEnabled(_ value: Bool) {
        guard running, value != enabled else { return }
        apply(value)
        // Only a deliberate user action may bring up the macOS permission prompt.
        if state == .needsAccess { requestAccess() }
    }

    private func apply(_ value: Bool) {
        let duplicate = defaults.integer(forKey: "hotKeyCode") == kVK_Space && defaults.integer(forKey: "hotKeyModifiers") == cmdKey
        let requested = value && !duplicate
        if defaults.bool(forKey: Self.key) != requested { defaults.set(requested, forKey: Self.key) }
        if requested { retry() }
        else { disconnect(); state = .off }
    }

    func retry() {
        guard running, defaults.bool(forKey: Self.key) else { return }
        lastTimeout = nil; unavailableSince = nil
        install()
    }

    @objc private func becameActive(_ note: Notification) { refresh() }

    func refresh() {
        guard running, enabled, !sleeping, !away, !screenLocked else { return }
        if !trusted() {
            if state != .needsAccess { disconnect(); unavailableSince = nil; state = .needsAccess }
        } else if state == .needsAccess || (state == .active && tap?.active != true) {
            install()
        } else if state == .unavailable, let since = unavailableSince, now() - since >= timeoutWindow {
            retry()
        }
    }

    @objc private func sessionChanged(_ note: Notification) {
        switch note.name {
        case NSWorkspace.willSleepNotification: sleeping = true
        case NSWorkspace.didWakeNotification: sleeping = false
        case NSWorkspace.sessionDidResignActiveNotification: away = true
        case NSWorkspace.sessionDidBecomeActiveNotification: away = false
        case Self.screenLockedNotification: screenLocked = true
        case Self.screenUnlockedNotification: screenLocked = false
        default: return
        }
        guard enabled else { return }
        if sleeping || away || screenLocked {
            disconnect()
            unavailableSince = nil
            state = .suspended
        } else if state == .suspended || state == .unavailable {
            retry()
            if state == .unavailable, wakeRetryDelay > 0 {
                let token = generation
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.running, self.generation == token,
                          !self.sleeping, !self.away, !self.screenLocked, self.state == .unavailable else { return }
                    self.wakeRetryWork = nil
                    self.install()
                }
                wakeRetryWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + wakeRetryDelay, execute: work)
            }
        } else { refresh() }
    }

    private func disconnect() {
        generation &+= 1
        wakeRetryWork?.cancel(); wakeRetryWork = nil
        tap?.invalidate(); tap = nil
    }

    private func install() {
        disconnect()
        guard !sleeping, !away, !screenLocked else { state = .suspended; return }
        guard trusted() else { unavailableSince = nil; state = .needsAccess; return }
        tap = connect { [weak self, generation] event in
            guard let self, self.generation == generation, self.running else { return }
            self.receive(event)
        }
        if tap?.active == true { unavailableSince = nil; state = .active }
        else { disconnect(); unavailableSince = now(); state = .unavailable }
    }

    private func receive(_ event: SpotlightTapEvent) {
        switch event {
        case .pressed:
            guard state == .active, tap?.active == true else { return }
            lastTimeout = nil
            activate()
        case .timeout:
            let timestamp = now()
            if let previous = lastTimeout, timestamp - previous < timeoutWindow {
                disconnect()
                if trusted() { unavailableSince = timestamp; state = .unavailable }
                else { unavailableSince = nil; state = .needsAccess }
            } else {
                lastTimeout = timestamp
                install()
            }
        case .disabled, .permissionLost:
            disconnect()
            if trusted() { unavailableSince = now(); state = .unavailable }
            else { unavailableSince = nil; state = .needsAccess }
        }
    }
}
