import Foundation
import Darwin
import CoreServices

public final class IndexManager {
    public enum State { case idle, loading, scanning, ready }
    // The requested config belongs to eventQueue; each scan captures its own value.
    private var config: IndexConfig
    private var settingsObserver: NSObjectProtocol?
    private let settingsDefaults: UserDefaults?
    private var offline = false
    private let dbURL: URL
    private let volumeUUID: String?
    private let lock = NSLock()
    private let eventQueue = DispatchQueue(label: "io.github.kains2866.pinfind.events", qos: .utility)
    private let scanQueue = DispatchQueue(label: "io.github.kains2866.pinfind.scan", qos: .utility)
    private let saveQueue = DispatchQueue(label: "io.github.kains2866.pinfind.save", qos: .background)
    private let eventKey = DispatchSpecificKey<Bool>(), saveKey = DispatchSpecificKey<Bool>()
    private var currentState: State = .idle, currentStore: IndexStore?, currentScanner: Scanner?
    private var rescanning = false, active = false, generation = 0, summary: ApplySummary?
    private var scanWatcher: FSWatcher?, bufferedEvents: [FSChange] = [], bufferingToken: Int?, bufferedRescan = false
    private var watcher: FSWatcher?, timer: DispatchSourceTimer?
    internal var onBeforeLoadedHashBuild: (() -> Void)?
    internal var onRescanStart: (() -> Void)?
    internal var onScannerCreated: ((Scanner) -> Void)?
    internal var onBufferedEvents: (([FSChange]) -> Void)?
    internal var onUpdaterCreated: ((IndexUpdater) -> Void)?
    private var recoveryRescanPending = false
    private var delayedRecovery: (work: DispatchWorkItem, limit: DispatchTime)?
    private var updater: IndexUpdater?
    private weak var savedStore: IndexStore?
    private var savedVersion: UInt64 = 0
    private var pendingNotification: DispatchWorkItem?, lastNotification = -Double.infinity
    private var notificationInterval: TimeInterval = 1
    private var stateCallback: ((State) -> Void)?, indexCallback: (() -> Void)?, batchCallback: ((ApplySummary) -> Void)?
    private var replayCount = 0, dataPrefix = false, hashMs = 0.0
    public init(config: IndexConfig, dbURL: URL, volumeUUID: String? = nil, settingsDefaults: UserDefaults? = .standard) {
        self.config = config; self.dbURL = dbURL; self.volumeUUID = volumeUUID
        self.settingsDefaults = settingsDefaults
        if let values = settingsDefaults?.stringArray(forKey: "excludedExtensions") { self.config.excludedExtensions = Set(values) }
        eventQueue.setSpecific(key: eventKey, value: true); saveQueue.setSpecific(key: saveKey, value: true)
        if let settingsDefaults {
            settingsObserver = NotificationCenter.default.addObserver(forName: SettingsPreferences.excludedExtensionsChanged, object: settingsDefaults, queue: nil) { [weak self] notification in
                guard let extensions = notification.userInfo?["extensions"] as? Set<String> else { return }
                self?.eventQueue.async { [weak self] in
                    guard let self, self.config.excludedExtensions != extensions else { return }
                    self.config.excludedExtensions = extensions
                    if self.locked({ self.offline }) { self.reloadOffline() }
                    else { self.beginRescan() }
                }
            }
        }
    }
    deinit { if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }; timer?.cancel(); pendingNotification?.cancel(); currentScanner?.cancel() }
    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    public var state: State { locked { currentState } }
    public var store: IndexStore? { locked { currentStore } }
    public var scannedCount: Int { let scanner = locked { currentScanner }; return scanner?.scannedCount ?? 0 }
    public var isRescanning: Bool { locked { rescanning } }
    public var lastSummary: ApplySummary? { locked { summary } }
    public var replayedEventCount: Int { locked { replayCount } }
    public var reportedDataPrefix: Bool { locked { dataPrefix } }
    public var buildHashMs: Double { locked { hashMs } }
    public var onStateChange: ((State) -> Void)? { get { locked { stateCallback } } set { locked { stateCallback = newValue } } }
    public var onIndexChange: (() -> Void)? { get { locked { indexCallback } } set { locked { indexCallback = newValue } } }
    // Each batch is observable independently of the UI notification throttle.
    public var onApply: ((ApplySummary) -> Void)? { get { locked { batchCallback } } set { locked { batchCallback = newValue } } }
    private func setState(_ state: State) {
        let callback = locked { () -> ((State) -> Void)? in
            if currentState == state { return nil }; currentState = state; return stateCallback
        }
        DispatchQueue.main.async { callback?(state) }
    }
    private func valid(_ token: Int) -> Bool { locked { active && generation == token } }
    private func device(config: IndexConfig) -> dev_t? {
        var s = stat(); guard stat(config.rootPath == "/" ? "/System/Volumes/Data" : config.rootPath, &s) == 0 else { return nil }
        return s.st_dev
    }
    private func mountedVolumeMatches(_ config: IndexConfig) -> Bool {
        guard let volumeUUID else { return true }
        guard let actual = try? URL(fileURLWithPath: config.rootPath).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString else { return false }
        return actual.caseInsensitiveCompare(volumeUUID) == .orderedSame
    }
    private func deviceUUID(config: IndexConfig) -> String? { device(config: config).flatMap(FSWatcher.uuid) }
    private func fingerprint(_ config: IndexConfig) -> UInt64 { volumeUUID.map { config.fingerprint(volumeUUID: $0) } ?? config.fingerprint }
    private func cursorIsValid(_ store: IndexStore, config: IndexConfig, uuid: String?) -> Bool {
        guard let uuid, store.fsEventsUUID == uuid else { return false }
        guard volumeUUID != nil else { return true }
        guard let device = device(config: config) else { return false }
        let latest = FSWatcher.currentEventId(forDevice: device)
        // The per-device value can lag delivered events until the journal flushes.
        return store.lastEventId <= max(latest, FSWatcher.currentEventId())
    }
    public func startOffline() {
        eventQueue.async { [weak self] in
            guard let self, !self.locked({ self.active }) else { return }
            self.locked { self.active = true; self.offline = true }
            self.reloadOffline()
        }
    }
    private func scopeFingerprint(_ config: IndexConfig) -> UInt64 {
        volumeUUID.map { config.offlineScopeFingerprint(volumeUUID: $0) } ?? config.scopeFingerprint
    }
    /// Filter a fresh, unpublished copy on the scan queue. A wider scope needs a reconnect
    /// for files that were never scanned. Never overwrite the saved catalog while offline.
    private func prepareOffline(_ store: IndexStore, config: IndexConfig, token: Int) -> Bool {
        let scope = scopeFingerprint(config), exact = store.configFingerprint == fingerprint(config)
        guard exact || store.scopeFingerprint == scope || store.configFingerprint == scope, valid(token) else { return false }
        if volumeUUID != nil { store.rebase(to: config.rootPath) }
        store.buildHash()
        guard !exact else { return true }
        let excludeRoot = config.userExcludedPaths.contains { ExcludedFolders.contains($0, path: store.rootPath) }
        for path in config.userExcludedPaths {
            if let id = store.resolve(path: path), id != 0 { store.remove(id) }
        }
        var bucket = store.coverage[.fileType]
        // Parent IDs always precede children. Propagate exclusions without building a path for every row.
        for i in 1..<store.count {
            if i % 256 == 0 && !valid(token) { return false }
            let id = UInt32(i), flags = store.flags[i]
            guard store.isLive(id) else { continue }
            if excludeRoot || !store.isLive(store.parent[i]) || (!config.indexPackageContents && flags & PinfindFlag.inPackage != 0) {
                store.remove(id)
            } else if flags & PinfindFlag.dir != 0 {
                if !config.indexDependencyDirs && IndexConfig.isDependencyDirectory(store.nameBytes(id)) { store.remove(id) }
            } else if config.hasExcludedExtensions && config.excludesFile(name: store.nameBytes(id)) {
                bucket.count &+= 1
                if bucket.examples.count < 5 {
                    let path = store.path(id)
                    if !bucket.examples.contains(path) { bucket.examples.append(path) }
                }
                store.remove(id)
            }
        }
        store.coverage.buckets[.fileType] = bucket
        return true
    }
    private func reloadOffline() {
        guard locked({ active && offline }) else { return }
        let token = locked { generation += 1; return generation }
        setState(.loading)
        let config = self.config
        scanQueue.async { [weak self] in
            guard let self, self.valid(token) else { return }
            let loaded = IndexStore.loadSnapshot(from: self.dbURL.path).flatMap { self.prepareOffline($0, config: config, token: token) ? $0 : nil }
            self.eventQueue.async {
                guard self.valid(token) else { return }
                guard let loaded else {
                    self.locked { self.currentStore = nil }
                    self.setState(.idle); self.notifyIndex(replaced: true); return
                }
                self.locked { self.currentStore = loaded }
                self.saveQueue.sync { self.savedStore = loaded; self.savedVersion = loaded.snapshotVersion }
                self.setState(.ready); self.notifyIndex(replaced: true)
            }
        }
    }
    public func start() {
        eventQueue.async { [weak self] in
            guard let self, !self.locked({ self.active }) else { return }
            let token = self.locked { self.active = true; self.offline = false; self.replayCount = 0; self.dataPrefix = false; self.generation += 1; return self.generation }
            self.setState(.loading)
            let config = self.config
            self.scanQueue.async { [weak self] in
                guard let self, self.valid(token) else { return }
                guard self.mountedVolumeMatches(config) else {
                    self.eventQueue.async { if self.valid(token) { self.locked { self.active = false }; self.setState(.idle) } }
                    return
                }
                let uuid = self.deviceUUID(config: config)
                if let s = IndexStore.loadSnapshot(from: self.dbURL.path), s.configFingerprint == self.fingerprint(config),
                   (self.volumeUUID != nil || s.rootPath == config.rootPath), self.cursorIsValid(s, config: config, uuid: uuid) {
                    let rootChanged = s.rootPath != config.rootPath
                    if self.volumeUUID != nil { s.rebase(to: config.rootPath) }
                    self.eventQueue.async { [weak self] in
                        guard let self, self.valid(token) else { return }
                        self.locked { self.currentStore = s; self.hashMs = 0 }
                        self.saveQueue.sync { self.savedStore = s; self.savedVersion = rootChanged ? UInt64.max : s.snapshotVersion }
                        self.setState(.ready); self.notifyIndex(replaced: true)
                        DispatchQueue.global(qos: .utility).async { _ = Pinyin.shared }
                        self.onBeforeLoadedHashBuild?()
                        let begin = CFAbsoluteTimeGetCurrent()
                        // A snapshot save may swap the name buffer once readers leave.
                        let built = s.read { s.makeHash() }
                        s.write { s.installHash(built) }
                        self.locked { self.hashMs = (CFAbsoluteTimeGetCurrent() - begin) * 1000 }
                        let updater = IndexUpdater(config: config)
                        self.onUpdaterCreated?(updater)
                        self.locked { self.updater = updater }
                        self.startWatcher(s, token: token); self.startTimer()
                        self.scanLatestConfigIfNeeded()
                        let now = UInt64(max(0, Date().timeIntervalSince1970))
                        let (expiresAt, overflow) = s.scanFinishedAt.addingReportingOverflow(7 * 86400)
                        if !overflow && now > expiresAt {
                            self.eventQueue.asyncAfter(deadline: .now()+60) { [weak self] in if let self, self.valid(token) { self.rescan() } }
                        }
                    }
                } else {
                    guard self.valid(token) else { return }
                    self.eventQueue.async { if self.valid(token) { self.setState(.scanning) } }
                    self.scan(config: config, token: token, isRescan: false, uuid: uuid)
                }
            }
        }
    }
    private func scan(config: IndexConfig, token: Int, isRescan: Bool, uuid: String?) {
        guard mountedVolumeMatches(config) else {
            eventQueue.async { if self.valid(token) { self.locked { self.rescanning = false; if !isRescan { self.active = false } }; if !isRescan { self.setState(.idle) } } }
            return
        }
        let startId = volumeUUID.flatMap { _ in device(config: config).map(FSWatcher.currentEventId(forDevice:)) } ?? FSWatcher.currentEventId(), scanner = Scanner(config: config)
        if volumeUUID != nil && uuid == nil {
            eventQueue.sync {
                guard self.valid(token), let device = self.device(config: config) else { return }
                self.scanWatcher?.stop(); self.bufferedEvents.removeAll(keepingCapacity: true)
                self.bufferingToken = token; self.bufferedRescan = false
                let monitor = FSWatcher(paths: [config.rootPath], sinceWhen: UInt64(kFSEventStreamEventIdSinceNow), device: device, queue: self.eventQueue) { [weak self] changes, rescan in
                    guard let self, self.valid(token) else { return }
                    if self.bufferingToken == token {
                        self.bufferedEvents.append(contentsOf: changes); self.bufferedRescan = self.bufferedRescan || rescan
                        self.onBufferedEvents?(changes)
                    } else { self.handleEvents(changes, mustRescanAll: rescan) }
                }
                if monitor.start() { self.scanWatcher = monitor }
            }
        }
        onScannerCreated?(scanner)
        let proceed = locked { () -> Bool in
            guard active && generation == token else { return false }; currentScanner = scanner; return true
        }
        guard proceed else { return }
        guard let output = scanner.run(), valid(token) else {
            eventQueue.async { [weak self] in
                guard let self, self.valid(token) else { return }
                if self.bufferingToken == token {
                    self.scanWatcher?.stop(); self.scanWatcher = nil
                    self.bufferingToken = nil; self.bufferedEvents.removeAll(); self.bufferedRescan = false
                }
                self.locked { self.currentScanner = nil; self.rescanning = false; if !isRescan { self.active = false } }
                if !isRescan { self.setState(.idle) }
            }
            return
        }
        let s = IndexStore(scan: output, config: config)
        guard valid(token) else { return }
        s.configFingerprint = fingerprint(config)
        s.scopeFingerprint = scopeFingerprint(config)
        let begin = CFAbsoluteTimeGetCurrent(); s.write { s.buildHash() }
        let ms = (CFAbsoluteTimeGetCurrent()-begin)*1000
        s.lastEventId = startId; s.scanFinishedAt = UInt64(Date().timeIntervalSince1970); s.fsEventsUUID = uuid ?? ""
        eventQueue.async { [weak self] in
            guard let self, self.valid(token) else { return }
            self.watcher?.stop(); self.watcher = nil
            self.locked { self.currentStore = s; self.currentScanner = nil; self.rescanning = false; self.hashMs = ms }
            let updater = IndexUpdater(config: config)
            self.onUpdaterCreated?(updater)
            self.locked { self.updater = updater }
            self.setState(.ready); self.notifyIndex(replaced: true)
            DispatchQueue.global(qos: .utility).async { _ = Pinyin.shared }
            if let monitor = self.scanWatcher, self.bufferingToken == token {
                self.scanWatcher = nil; self.watcher = monitor; self.bufferingToken = nil
                let buffered = self.bufferedEvents; self.bufferedEvents.removeAll(keepingCapacity: true)
                self.handleEvents(buffered, mustRescanAll: false)
                if self.bufferedRescan { self.recoveryRescanPending = true }; self.bufferedRescan = false
            } else { self.startWatcher(s, token: token) }
            if self.recoveryRescanPending { self.invalidateJournal(s) }
            self.saveNow(); self.startTimer()
            self.scanLatestConfigIfNeeded()
            self.startPendingRecovery()
        }
    }
    private func startWatcher(_ s: IndexStore, token: Int) {
        let w = FSWatcher(paths: [s.rootPath], sinceWhen: volumeUUID != nil && s.fsEventsUUID.isEmpty ? UInt64(kFSEventStreamEventIdSinceNow) : s.lastEventId, device: volumeUUID == nil ? nil : device(config: config), queue: eventQueue) { [weak self] changes, rescan in
            guard let self, self.valid(token) else { return }
            if let w = self.watcher { self.locked { self.replayCount = w.replayedEventCount; self.dataPrefix = w.reportedDataPrefix } }
            self.handleEvents(changes, mustRescanAll: rescan)
        }
        watcher = w
        if !w.start() { fputs("Pinfind: cannot start FSEvents\n", stderr) }
    }
    // Test injection and FSEvents share the event-queue implementation.
    internal func injectEvents(_ changes: [FSChange], mustRescanAll: Bool) {
        eventQueue.async { [weak self] in
            guard let self, self.locked({ self.active }) else { return }
            self.handleEvents(changes, mustRescanAll: mustRescanAll)
        }
    }
    private func handleEvents(_ changes: [FSChange], mustRescanAll: Bool) {
        if mustRescanAll {
            if let store { invalidateJournal(store) }
            if isRescanning { recoveryRescanPending = true; return }
            let dropped = UInt32(kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped)
            let reset = UInt32(kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged)
            if changes.contains(where: { $0.flags & dropped != 0 }) && !changes.contains(where: { $0.flags & reset != 0 }) {
                scheduleDropRecovery()
            } else { beginRescan() }
            return
        }
        guard !changes.isEmpty, let store = self.store, let updater = locked({ self.updater }) else { return }
        let previous = store.read { store.version }
        let result = updater.apply(changes, to: store)
        guard !updater.isCancelled else { return }
        let callback = locked { self.summary = result; return batchCallback }
        if let callback { DispatchQueue.main.async { callback(result) } }
        guard store.read({ store.version != previous }) else { return }
        if store.read({ store.needsCompaction }) {
            // The event queue is the sole writer; readers may continue during copying.
            let compact = store.read { store.compacted() }
            locked { currentStore = compact }; notifyIndex(replaced: true)
        } else { notifyIndex(replaced: false) }
    }
    // A clean shutdown can save the old catalog while a recovery is pending.
    // Keep its offline entries, but never resume a journal with a known gap.
    private func invalidateJournal(_ store: IndexStore) {
        store.write {
            guard !store.fsEventsUUID.isEmpty else { return }
            store.fsEventsUUID = ""; store.snapshotVersion &+= 1
        }
    }
    // FSEvents can report the same overflow repeatedly while writers are busy.
    // Wait for a short quiet period, bounded even under continuous pressure.
    private func scheduleDropRecovery() {
        let now = DispatchTime.now(), limit = delayedRecovery?.limit ?? now + 4
        guard now < limit else { beginRescan(); return }
        delayedRecovery?.work.cancel()
        let work = DispatchWorkItem { [weak self] in self?.beginRescan() }
        delayedRecovery = (work, limit)
        eventQueue.asyncAfter(deadline: min(now + .milliseconds(400), limit), execute: work)
    }
    public func explain(path: String) -> CoverageExplanation {
        let config = DispatchQueue.getSpecific(key: eventKey) == true ? self.config : eventQueue.sync { self.config }
        return Coverage.explain(path: path, config: config, store: store)
    }
    public func rescan() {
        eventQueue.async { [weak self] in
            self?.beginRescan()
        }
    }
    public func updateConfig(_ config: IndexConfig) {
        eventQueue.async { [weak self] in
            guard let self, self.fingerprint(self.config) != self.fingerprint(config) else { return }
            self.config = config
            if let values = self.settingsDefaults?.stringArray(forKey: "excludedExtensions") { self.config.excludedExtensions = Set(values) }
            if self.locked({ self.offline }) { self.reloadOffline() }
            else { self.beginRescan() }
        }
    }
    private func scanLatestConfigIfNeeded() {
        if store?.configFingerprint != fingerprint(config) {
            recoveryRescanPending = false
            beginRescan()
        }
    }
    private func beginRescan() {
        delayedRecovery?.work.cancel(); delayedRecovery = nil
        let token: Int? = locked {
            guard active && !offline && currentState == .ready && !rescanning else { return nil }
            rescanning = true; return generation
        }
        guard let token else { return }
        let config = self.config
        onRescanStart?()
        scanQueue.async { [weak self] in
            if let self, self.valid(token) {
                self.scan(config: config, token: token, isRescan: true, uuid: self.deviceUUID(config: config))
            }
        }
    }
    private func startPendingRecovery() {
        guard recoveryRescanPending, !isRescanning else { return }
        recoveryRescanPending = false
        beginRescan()
    }
    // Keep background catalogs quiet. A visible query needs a shorter trailing
    // update, including a batch already queued before the search panel opened.
    public func setLiveSearchActive(_ active: Bool) {
        eventQueue.async { [weak self] in
            let interval: TimeInterval = active ? 0.35 : 1
            guard let self, self.notificationInterval != interval else { return }
            self.notificationInterval = interval
            if let pending = self.pendingNotification {
                pending.cancel(); self.pendingNotification = nil
                self.notifyIndex(replaced: false)
            }
        }
    }
    private func notifyIndex(replaced: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let remaining = notificationInterval - (now - lastNotification)
        if replaced || remaining <= 0 {
            pendingNotification?.cancel(); pendingNotification = nil; lastNotification = now
            let callback = locked { indexCallback }; DispatchQueue.main.async { callback?() }
        } else if pendingNotification == nil {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.locked({ self.active }) else { return }
                self.pendingNotification = nil; self.notifyIndex(replaced: false)
            }
            pendingNotification = work; eventQueue.asyncAfter(deadline: .now() + remaining, execute: work)
        }
    }
    private func startTimer() {
        if timer != nil { return }
        let timer = DispatchSource.makeTimerSource(queue: eventQueue)
        timer.schedule(deadline: .now()+1800, repeating: 1800)
        timer.setEventHandler { [weak self] in self?.saveQueue.async { [weak self] in self?.saveChanged() } }
        self.timer = timer; timer.resume()
    }
    private func saveChanged() {
        guard !locked({ offline }), let s = store else { return }
        let version = s.read { s.snapshotVersion }
        if savedStore === s && savedVersion == version { return }
        do {
            // The saved version is captured under the same read lock as the file snapshot.
            let saved = try s.saveSnapshot(to: dbURL.path)
            savedStore = s; savedVersion = saved
        } catch { fputs("Pinfind: save failed: \(error)\n", stderr) }
    }
    public func saveNow() {
        if DispatchQueue.getSpecific(key: saveKey) == true { saveChanged() }
        else { saveQueue.sync { saveChanged() } }
    }
    public func stop() {
        let resources = locked { (currentScanner, updater) }
        let scanner = resources.0
        scanner?.cancel(); resources.1?.cancel()
        let stopEvents = {
            let pending = self.locked { () -> (Scanner?, IndexUpdater?) in
                let pending = (self.currentScanner, self.updater)
                self.active = false; self.generation += 1; self.currentScanner = nil; self.updater = nil; self.rescanning = false
                return pending
            }
            pending.0?.cancel(); pending.1?.cancel()
            self.recoveryRescanPending = false
            self.delayedRecovery?.work.cancel(); self.delayedRecovery = nil
            self.watcher?.stop(); self.watcher = nil
            self.scanWatcher?.stop(); self.scanWatcher = nil; self.bufferingToken = nil; self.bufferedEvents.removeAll(); self.bufferedRescan = false
            self.timer?.cancel(); self.timer = nil; self.pendingNotification?.cancel(); self.pendingNotification = nil
            self.setState(.idle)
        }
        if DispatchQueue.getSpecific(key: eventKey) == true { stopEvents() } else { eventQueue.sync(execute: stopEvents) }
        // Jobs publish only through the generation-checked event queue. Cancellation
        // releases directory handles without waiting for a discarded store build.
        saveNow()
    }
}
