import Foundation
import PinfindCore

final class ContentCancellation {
    private let lock = NSLock()
    private var value = false
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func cancel() { lock.lock(); value = true; lock.unlock() }
}

struct ContentCandidate {
    var source: String, relative: String, path: String
    var mtime: UInt32, size: UInt64
}

final class ContentEngine {
    /// Only the worker queue accesses completed passes. Never retain a replaced, multi-GB store.
    private struct Pass {
        weak var store: IndexStore?
        let version: UInt64, root: String, folders: [String], options: ExtractionOptions
        let finished: TimeInterval
    }
    private var completed = [String: Pass]()
    private let pdfProgress = ContentExtractor.PDFProgress()
    private var lastWrite: Int64 = -1
    private let clock: () -> TimeInterval
    private var observers = [NSObjectProtocol]()
    let database: ContentDatabase
    let settings: ContentSettings
    let budget: BackgroundWorkBudget
    private let queue = DispatchQueue(label: FileSearchProfile.identifier + ".content", qos: .background)
    private var sources = [SearchSource]()
    private var token: ContentCancellation?
    private var running = false, dirty = false, stopped = false
    private var pending: DispatchWorkItem?
    // Main queue only. A deferred or deduplicated pass may never show UI progress.
    var hasScheduledOrRunningPass: Bool { running || pending?.isCancelled == false }
    private var lastInteraction = Date.distantPast
    private let availableCapacity: (URL) -> Int64?
    var onResultsChange: (() -> Void)?
    init(database: ContentDatabase, settings: ContentSettings, budget: BackgroundWorkBudget = BackgroundWorkBudget(),
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         availableCapacity: @escaping (URL) -> Int64? = { try? $0.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage }) {
        self.database = database; self.settings = settings; self.budget = budget; self.availableCapacity = availableCapacity; self.clock = clock
        for name in [ProcessInfo.thermalStateDidChangeNotification, .NSProcessInfoPowerStateDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                if Self.constrained { self?.token?.cancel() } else { self?.request() }
            })
        }
    }
    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }
    private static var constrained: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled || [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
    }
    func updateSources(_ sources: [SearchSource]) {
        if running && self.sources.contains(where: { old in
            !sources.contains { $0.id == old.id && $0.store === old.store && $0.isOnline == old.isOnline }
        }) { token?.cancel() }
        self.sources = sources
        if pending == nil { request() }
    }
    func settingsChanged() { token?.cancel(); queue.async { [pdfProgress] in pdfProgress.reset() }; request() }
    func stop() { stopped = true; pending?.cancel(); token?.cancel(); queue.async { [pdfProgress] in pdfProgress.reset() } }
    func userActivity(typing: Bool) {
        guard typing else { return }
        budget.userActivity()
        lastInteraction = Date(); token?.cancel(); request(delay: 8)
    }
    func request(delay: Double = 0.6) {
        guard !stopped else { return }
        if running { dirty = true; return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.begin() }
        pending = work; DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    func clear() {
        token?.cancel(); pending?.cancel(); pending = nil
        queue.async { [weak self] in
            guard let self else { return }
            self.completed.removeAll(); self.pdfProgress.reset()
            do { try self.database.clear() }
            catch { DispatchQueue.main.async { self.settings.error = error.localizedDescription } }
            DispatchQueue.main.async { self.settings.indexed = 0; self.settings.skipped = 0; self.onResultsChange?(); self.request() }
        }
    }
    func retryIncomplete() {
        token?.cancel()
        queue.async { [weak self] in
            guard let self else { return }
            self.completed.removeAll()
            do { try self.database.retryIncomplete() }
            catch { DispatchQueue.main.async { self.settings.error = error.localizedDescription } }
            DispatchQueue.main.async { self.request() }
        }
    }
    func loadDiagnostics(_ completion: @escaping ([ContentIssue]) -> Void) {
        let roots = Dictionary(sources.map { ($0.id, $0.store.rootPath == "/" ? "" : $0.store.rootPath) }, uniquingKeysWith: { a, _ in a })
        DispatchQueue.global(qos: .utility).async { [database] in
            let rows = (try? database.diagnostics()) ?? []
            let issues = rows.map { ContentIssue(path: (roots[$0.source] ?? "") + $0.path, note: $0.note) }
            DispatchQueue.main.async { completion(issues) }
        }
    }
    private func begin() {
        pending = nil
        guard !stopped, !running else { return }
        guard settings.enabled, !settings.paused else { settings.running = false; return }
        if Date().timeIntervalSince(lastInteraction) < 8 { request(delay: 8); return }
        if Self.constrained {
            request(delay: 30); return
        }
        let token = ContentCancellation()
        guard budget.beginBackground(token) else { request(delay: 8); return }
        running = true; dirty = false
        let sources = self.sources, folders = settings.folders, options = settings.options
        self.token = token
        let db = database, capacity = availableCapacity, budget = budget
        queue.async { [weak self] in
            var changed = false, started = false
            var publishedFirstContent = false
            defer {
                budget.endBackground(token)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.running = false; self.token = nil
                    if started { self.settings.running = false; self.settings.currentFile = "" }
                    if changed { self.onResultsChange?() }
                    if self.dirty || token.cancelled { self.request(delay: token.cancelled ? 8 : 0.6) }
                }
            }
            guard let worker = self, !token.cancelled else { return }
            if worker.lastWrite != db.changeCount { worker.completed.removeAll() }
            worker.completed = worker.completed.filter { $0.value.store != nil }
            let work = sources.compactMap { source -> (SearchSource, UInt64, String)? in
                // Offline filters can hide entries, but cannot establish a deletion on disk.
                guard source.isOnline else { worker.completed[source.id] = nil; return nil }
                let (version, root) = source.store.read { (source.store.version, source.store.rootPath) }
                if let pass = worker.completed[source.id], pass.store === source.store,
                   pass.version == version, pass.root == root,
                   pass.folders == folders, pass.options == options, worker.clock() - pass.finished < 900 { return nil }
                return (source, version, root)
            }
            guard !work.isEmpty, !token.cancelled else { return }
            started = true
            DispatchQueue.main.async {
                guard let self, !token.cancelled else { return }
                self.settings.running = !folders.isEmpty; self.settings.completed = 0; self.settings.total = 0; self.settings.error = ""
            }
            budget.prepareBackground?()
            // Purgeable-space accounting can block on system services. Never run it on the UI queue.
            guard !token.cancelled else { return }
            if !folders.isEmpty, let available = capacity(db.directory), available < 500 * 1024 * 1024 {
                DispatchQueue.main.async {
                    guard let self, !token.cancelled else { return }
                    self.settings.error = self.settings.text("磁盘可用空间不足 500 MB，暂缓内容索引；已有内容仍可搜索。", "Less than 500 MB free. Content indexing is waiting; cached search remains available.")
                }
                return
            }
            guard !token.cancelled else { return }
            do {
                for (source, version, root) in work {
                    if token.cancelled { break }
                    worker.completed[source.id] = nil
                    var cached = try db.metadata(source: source.id, cancelled: { token.cancelled })
                    var stable = true
                    try Self.visitCandidates(source, folders: folders, options: options, cancelled: { token.cancelled }) { batch in
                        let count = batch.count
                        DispatchQueue.main.async { self?.settings.total += count }
                        var reported = 0
                        for (i, item) in batch.enumerated() {
                            if token.cancelled { break }
                            let previous = cached.removeValue(forKey: item.relative)
                            let outcome = autoreleasepool { worker.read(item, previous: previous, options: options, token: token, stable: &stable) }
                            if token.cancelled { break }
                            switch outcome {
                            case .unchanged: break
                            case .syncMetadata(let mtime, let size):
                                try db.syncMetadata(source: item.source, path: item.relative, mtime: mtime, size: size)
                                changed = true
                            case .record(let record):
                                try db.put(record); changed = true
                                if !publishedFirstContent && !record.text.isEmpty {
                                    publishedFirstContent = true
                                    let stats = try db.statistics()
                                    DispatchQueue.main.async {
                                        guard !token.cancelled else { return }
                                        self?.settings.indexed = stats.indexed; self?.settings.skipped = stats.skipped
                                        self?.onResultsChange?()
                                    }
                                }
                            }
                            if i % 32 == 0 || i == count - 1 {
                                let increment = i + 1 - reported; reported = i + 1
                                DispatchQueue.main.async {
                                    guard !token.cancelled else { return }
                                    self?.settings.currentFile = (item.path as NSString).lastPathComponent
                                    self?.settings.completed += increment
                                }
                            }
                        }
                    }
                    // A cancelled or changing listing cannot establish that a cached file was deleted.
                    guard !token.cancelled, stable, source.store.read({ source.store.version == version && source.store.rootPath == root }) else { continue }
                    if !cached.isEmpty {
                        try db.remove(source: source.id, paths: Array(cached.keys)); changed = true
                    }
                    worker.completed[source.id] = Pass(store: source.store, version: version, root: root,
                        folders: folders, options: options, finished: worker.clock())
                }
                worker.lastWrite = db.changeCount
                let stats = try db.statistics()
                DispatchQueue.main.async { self?.settings.indexed = stats.indexed; self?.settings.skipped = stats.skipped }
            } catch { DispatchQueue.main.async { self?.settings.error = error.localizedDescription } }
        }
    }
    private enum ReadOutcome {
        case unchanged
        case syncMetadata(mtime: UInt32, size: UInt64)
        case record(ContentRecord)
    }
    private func read(_ item: ContentCandidate, previous: (fingerprint: String, mtime: UInt32, size: UInt64)?, options: ExtractionOptions,
                             token: ContentCancellation, stable: inout Bool) -> ReadOutcome {
        let url = URL(fileURLWithPath: item.path)
        let suffix = (url.pathExtension.lowercased() == "pdf" ? "#positions-v2" : "") + "#" + options.fingerprint
        let stat = LocalFileAccess.metadata(url.path)
        let stamp = try? ContentExtractor.stamp(url)
        let diskMtime = stat.map { UInt32(max(0, $0.st_mtimespec.tv_sec)) } ?? item.mtime
        let diskSize = stat.map { UInt64(max(0, $0.st_size)) } ?? item.size
        let fingerprint = (stamp ?? "unavailable") + suffix
        if let previous, fingerprint == previous.fingerprint {
            if previous.mtime != diskMtime || previous.size != diskSize {
                return .syncMetadata(mtime: diskMtime, size: diskSize)
            }
            return .unchanged
        }
        let output: ExtractedContent
        do {
            output = try ContentExtractor(progress: pdfProgress).extract(url, options: options, cancelled: { token.cancelled })
        } catch {
            output = ExtractedContent(text: "", category: "skipped", note: String(describing: error))
        }
        guard !token.cancelled, (try? ContentExtractor.stamp(url)) == stamp else { stable = false; return .unchanged }
        return .record(ContentRecord(source: item.source, path: item.relative, fingerprint: fingerprint,
                             text: output.text, category: output.category, note: output.note,
                             mtime: diskMtime, size: diskSize, segments: output.segments))
    }
    static func candidates(_ source: SearchSource, folders: [String], options: ExtractionOptions, cancelled: () -> Bool) -> [ContentCandidate] {
        var result = [ContentCandidate]()
        visitCandidates(source, folders: folders, options: options, cancelled: cancelled) { result.append(contentsOf: $0) }
        return result
    }
    private static func visitCandidates(_ source: SearchSource, folders: [String], options: ExtractionOptions,
                                        cancelled: () -> Bool, visit: ([ContentCandidate]) throws -> Void) rethrows {
        guard !folders.isEmpty else { return }
        let store = source.store, count = store.read { store.count }
        let scope = ExcludedFolders.Matcher(folders)
        var batch = [ContentCandidate]()
        // Drain bridged names/paths per batch, and release the index lock often
        // enough that FSEvents writers cannot stall foreground result reads.
        for start in stride(from: 1, to: count, by: 256) {
            if cancelled() { break }
            batch.removeAll(keepingCapacity: true)
            autoreleasepool { store.read {
                var previousParent: UInt32?, inScope = false
                for i in start..<min(start + 256, min(count, store.count)) {
                    if i % 32 == 0 && cancelled() { break }
                    let id = UInt32(i)
                    guard store.isLive(id), store.flags[i] & (PinfindFlag.dir | PinfindFlag.symlink) == 0 else { continue }
                    let parent = store.parent[i]
                    if parent != previousParent {
                        previousParent = parent; inScope = scope.containsIndexedPath(store.path(parent))
                    }
                    guard inScope else { continue }
                    let bytes = store.nameBytes(id)
                    guard let dot = bytes.lastIndex(of: 46), dot > 0 else { continue }
                    let ext = String(decoding: bytes[(dot + 1)...], as: UTF8.self).lowercased()
                    guard ContentExtractor.supports(ext, options: options) else { continue }
                    let path = store.path(id)
                    let root = store.rootPath == "/" ? "" : store.rootPath
                    batch.append(ContentCandidate(source: source.id, relative: root.isEmpty ? path : String(path.dropFirst(root.count)), path: path,
                                                   mtime: store.mtime[i], size: store.size(id)))
                }
            } }
            if !batch.isEmpty && !cancelled() { try visit(batch) }
        }
    }
}
