import AppKit
import PinfindCore

enum UpdateState: Equatable {
    case idle, checking, available, latest, unpublished, failed, transfer(TransferPhase)
}

/// The menu, About tab and update panel share one request and one installer.
@MainActor
final class UpdateManager: ObservableObject {
    static let shared = UpdateManager()
    nonisolated static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.3"
    }
    @Published private(set) var state: UpdateState = .idle
    @Published private(set) var release: PinfindRelease?
    @Published var automatic: Bool {
        didSet {
            guard !snapshot else { return }
            preferences.automatic = automatic
            if !automatic && !manual && state == .checking { cancel() }
        }
    }
    let runningVersion: String
    let snapshot: Bool
    var blocker: @MainActor () -> UpdateBlocker? = { nil }
    private let preferences: UpdatePreferences
    private let fetch: (String) async throws -> PinfindRelease?
    private var controller: UpdateWindowController?
    private var request: Task<Void, Never>?
    private var manual = false
    private var started = false
    #if PINFIND_SPARKLE
    private var transfer: UpdateTransfer?
    #endif

    init(snapshot: Bool = false, preferences: UpdatePreferences = UpdatePreferences(), current: String = UpdateManager.current,
         fetch: @escaping (String) async throws -> PinfindRelease? = { try await PinfindRelease.check(current: $0) }) {
        self.snapshot = snapshot; self.preferences = preferences; self.fetch = fetch
        runningVersion = current; automatic = snapshot || preferences.automatic
    }

    var canInstall: Bool {
        #if PINFIND_SPARKLE
        return release?.installation != nil
        #else
        return false
        #endif
    }

    func start(now: Date = Date()) {
        guard !started, !snapshot else { return }
        started = true
        guard automatic, now.timeIntervalSince(preferences.lastCheck ?? .distantPast) >= 86_400 else { return }
        preferences.lastCheck = now
        check(manual: false)
    }

    func check(manual: Bool = true) {
        guard !snapshot else { return }
        switch state {
        case .checking, .available, .transfer:
            if manual { self.manual = true; present() }
            return
        default: break
        }
        self.manual = manual
        release = nil; state = .checking
        if manual { present() }
        request = Task { [weak self, fetch, runningVersion] in
            do {
                let result = try await fetch(runningVersion)
                guard !Task.isCancelled, let self else { return }
                self.request = nil
                if let result, self.manual || (self.automatic && self.preferences.skippedVersion != result.version) {
                    self.release = result; self.state = .available
                    if !self.manual { self.present(activate: false) }
                } else { self.state = self.manual ? .latest : .idle }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.request = nil
                if !self.manual { self.state = .idle }
                else if case PinfindRelease.Failure.unavailable = error { self.state = .unpublished }
                else { self.state = .failed }
            }
        }
    }
    func stop() { request?.cancel(); request = nil }
    func present(activate: Bool = true) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        if controller == nil { controller = UpdateWindowController(model: self) }
        if activate { NSApp.activate(ignoringOtherApps: true) }
        controller?.present(activate: activate)
    }
    func dismiss() {
        if case .transfer = state { return }
        if state == .checking { cancel(); return }
        if state == .available && !manual { skip(); return }
        state = .idle; release = nil; controller?.close(); controller = nil
    }
    func skip() {
        guard state == .available, let release else { return }
        if !snapshot { preferences.skippedVersion = release.version }
        state = .idle; self.release = nil; controller?.close(); controller = nil
    }
    func cancel() {
        if state == .checking { stop(); state = .idle; controller?.close(); controller = nil; return }
        #if PINFIND_SPARKLE
        transfer?.cancel()
        #endif
    }
    func install() {
        guard !snapshot, state == .available, let release else { return }
        #if PINFIND_SPARKLE
        if let offer = release.installation {
            guard transfer == nil else { present(); return }
            state = .transfer(.checking)
            transfer = UpdateTransfer(offer: offer, blocker: blocker, focus: { [weak self] in self?.present() },
                changed: { [weak self] in self?.state = .transfer($0) }, completion: { [weak self] failed in
                    self?.transfer = nil
                    self?.state = failed ? .failed : .available
                })
            transfer?.start()
            return
        }
        #endif
        NSWorkspace.shared.open(release.download)
    }
    func confirm() {
        #if PINFIND_SPARKLE
        transfer?.confirm()
        #endif
    }
    func permitTermination() -> Bool {
        #if PINFIND_SPARKLE
        if let transfer {
            guard transfer.permitTermination() else { return false }
            Permissions.cancelRelaunch()
        }
        #endif
        return true
    }
    #if DEBUG
    func prepareSnapshot(_ state: UpdateState, manifest: PinfindRelease?) {
        precondition(snapshot); self.release = manifest; self.state = state
    }
    #endif
}
