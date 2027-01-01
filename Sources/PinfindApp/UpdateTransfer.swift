import AppKit
#if PINFIND_SPARKLE
import Sparkle
#endif

enum UpdateBlocker: Equatable { case writing, draft, indexing }
enum TransferPhase: Equatable {
    case checking, downloading(Double), verifying, ready, blocked(UpdateBlocker), cancelling, installing, retryQuit
}

#if PINFIND_SPARKLE
/// A new driver owns every callback for one explicit install attempt. No Sparkle scheduler.
@MainActor
final class UpdateTransfer: NSObject, SPUUpdaterDelegate, SPUUserDriver {
    private let offer: PinfindRelease.Installation
    private let blocker: () -> UpdateBlocker?
    private let focus: () -> Void
    private let changed: (TransferPhase) -> Void
    private var completion: ((Bool) -> Void)?
    private var updater: SPUUpdater?
    private var cancelRequest: (() -> Void)?
    private var readyReply: ((SPUUserUpdateChoice) -> Void)?
    private var retryQuit: (() -> Void)?
    private var received: UInt64 = 0
    private var failed = false
    private(set) var phase = TransferPhase.checking { didSet { changed(phase) } }

    init(offer: PinfindRelease.Installation, blocker: @escaping () -> UpdateBlocker?,
         focus: @escaping () -> Void, changed: @escaping (TransferPhase) -> Void,
         completion: @escaping (Bool) -> Void) {
        self.offer = offer; self.blocker = blocker; self.focus = focus
        self.changed = changed; self.completion = completion
    }

    func start() {
        guard updater == nil, completion != nil else { return }
        let engine = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        updater = engine
        engine.userAgentString = "Pinfind"
        do { try engine.start(); engine.checkForUpdates() }
        catch { failed = true; dismissUpdateInstallation() }
    }

    func feedURLString(for updater: SPUUpdater) -> String? { offer.feed.absoluteString }
    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool { false }
    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        guard completion != nil, phase == .checking else { cancellation(); return }
        cancelRequest = cancellation
    }
    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        cancelRequest = nil
        guard completion != nil, phase == .checking, state.userInitiated,
              item.signingValidationStatus == .succeeded, item.installationType == "application",
              !item.isDeltaUpdate, !item.isInformationOnlyUpdate,
              let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              offer.accepts(version: item.displayVersionString, build: item.versionString, current: current,
                            url: item.fileURL, bytes: item.contentLength) else {
            failed = phase != .cancelling
            reply(state.stage == .installing ? .skip : .dismiss)
            return
        }
        if state.stage == .installing { showReady(toInstallAndRelaunch: reply) }
        else { reply(.install) }
    }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        guard completion != nil, phase == .checking else { cancellation(); return }
        cancelRequest = cancellation
        phase = .downloading(0)
    }
    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {
        guard case .downloading = phase else { return }
        received += min(length, offer.length - received)
        phase = .downloading(Double(received) / Double(offer.length))
    }
    func showDownloadDidStartExtractingUpdate() {
        cancelRequest = nil
        if phase != .cancelling { phase = .verifying }
    }
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        cancelRequest = nil
        guard completion != nil, !failed, phase != .cancelling, readyReply == nil else { reply(.skip); return }
        readyReply = reply
        phase = .ready
    }

    func cancel() {
        guard completion != nil, phase != .installing, phase != .retryQuit, phase != .cancelling else { return }
        let stop = cancelRequest, reply = readyReply
        cancelRequest = nil; readyReply = nil
        phase = .cancelling
        // During extraction there is no cancellation handler. Decline at the next safe callback.
        stop?(); reply?(.skip)
    }

    func confirm() {
        guard completion != nil else { return }
        if phase == .retryQuit, let retry = retryQuit {
            guard blocker() == nil else { phase = .retryQuit; focus(); return }
            retryQuit = nil; phase = .installing; retry()
            return
        }
        guard let reply = readyReply else { return }
        if let reason = blocker() { phase = .blocked(reason); return }
        // Rechecking after a blocker clears must not install without a fresh confirmation.
        guard phase == .ready else { phase = .ready; return }
        readyReply = nil; phase = .installing
        reply(.install)
    }

    func permitTermination() -> Bool {
        guard completion != nil else { return true }
        guard phase == .installing || phase == .retryQuit else { focus(); return false }
        guard blocker() == nil else {
            if retryQuit != nil { phase = .retryQuit }
            focus(); return false
        }
        return true
    }
    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication retry: @escaping () -> Void) {
        guard completion != nil, phase == .installing || phase == .retryQuit else { return }
        retryQuit = terminated ? nil : retry
        phase = terminated ? .installing : .retryQuit
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        showUpdaterError(error, acknowledgement: acknowledgement)
    }
    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        failed = phase != .cancelling
        acknowledgement()
    }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdateInFocus() { if completion != nil { focus() } }
    func dismissUpdateInstallation() {
        let finish = completion
        completion = nil; cancelRequest = nil; readyReply = nil; retryQuit = nil; updater = nil
        finish?(failed)
    }
}
#endif
