import AppKit

// Compiled separately. Only this temporary host accepts a loopback feed.
@main @MainActor
final class Fixture: NSObject, NSApplicationDelegate {
    private let root = Bundle.main.bundleURL.deletingLastPathComponent()
    private var transfer: UpdateTransfer!
    private var mode = ""
    private var blocker: UpdateBlocker?
    private var acted = false
    private var refused = false
    private var retried = false

    static func main() {
        let delegate = Fixture()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let id = Bundle.main.bundleIdentifier, id.hasPrefix("org.pinfind.fixture.") else { exit(2) }
        if Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String == "2" {
            precondition(UserDefaults.standard.string(forKey: "sample") == "kept")
            UserDefaults.standard.removePersistentDomain(forName: id)
            try! Data(Bundle.main.bundleURL.path.utf8).write(to: root.appendingPathComponent("reopened"), options: .atomic)
            NSApp.terminate(nil); return
        }
        let args = CommandLine.arguments
        mode = args[1]
        let base = URL(string: args[2])!
        precondition(base.host == "127.0.0.1")
        let item = PinfindRelease.Installation(version: "2.0.0", feed: base.appendingPathComponent("appcast.xml"),
            archive: base.appendingPathComponent("Pinfind-2.0.0.zip"), length: UInt64(args[3])!)
        if mode == "upgrade" { UserDefaults.standard.set("kept", forKey: "sample") }
        start(item)
    }

    private func start(_ item: PinfindRelease.Installation) {
        transfer = UpdateTransfer(offer: item, blocker: { self.blocker }, focus: {}, changed: { phase in
            DispatchQueue.main.async { self.inspect(phase) }
        }, completion: { failed in
            if self.mode == "upgrade" && !self.retried {
                precondition(!failed && self.acted)
                self.retried = true
                DispatchQueue.main.async {
                    self.acted = false
                    self.start(item)
                }
                return
            }
            if ["cancel", "verify-cancel", "blocked"].contains(self.mode) { precondition(!failed && self.acted) }
            else { precondition(failed && self.mode != "upgrade") }
            exit(0)
        })
        transfer.start(); transfer.start()
    }

    private func inspect(_ phase: TransferPhase) {
        if phase == .retryQuit, refused { transfer.confirm(); return }
        guard !acted else { return }
        if case .downloading(let value) = phase, value > 0, mode == "cancel" || (mode == "upgrade" && !retried) {
            acted = true; transfer.cancel(); return
        }
        if phase == .verifying && mode == "verify-cancel" {
            precondition(!transfer.permitTermination()); acted = true; transfer.cancel(); return
        }
        guard phase == .ready else { return }
        precondition(mode == "blocked" || (mode == "upgrade" && retried))
        precondition(!transfer.permitTermination())
        acted = true
        for reason in [UpdateBlocker.writing, .indexing, .draft] {
            blocker = reason; transfer.confirm()
            precondition(transfer.phase == .blocked(reason) && !transfer.permitTermination())
        }
        if mode == "blocked" { transfer.cancel(); return }
        blocker = nil; transfer.confirm()
        precondition(transfer.phase == .ready && !transfer.permitTermination())
        transfer.confirm()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let transfer else { return .terminateNow }
        if mode == "upgrade" && !refused {
            blocker = .writing; refused = true
            precondition(!transfer.permitTermination()); blocker = nil
            return .terminateCancel
        }
        return transfer.permitTermination() ? .terminateNow : .terminateCancel
    }
}
