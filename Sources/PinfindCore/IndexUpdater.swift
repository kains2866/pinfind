import Foundation
import Darwin
import CoreServices
import CPinfind

public struct FSChange {
    public var path: String, flags: UInt32, eventId: UInt64
    public init(path: String, flags: UInt32 = 0, eventId: UInt64 = 0) { self.path = path; self.flags = flags; self.eventId = eventId }
}
public struct ApplySummary {
    public var inserted: Int = 0, updated: Int = 0, removed: Int = 0, scannedDirs: Int = 0, elapsedMs: Double = 0, mutationMs: Double = 0
    public init() {}
}
private struct DiskChange {
    var bytes: [UInt8], flags: UInt32, attrs: EntryAttrs?, nameStart: Int, previousBytes: [UInt8]? = nil
}
private struct ScanRequest { var change: Int, end: Int, reconcile: Bool }
private final class Subtree {
    var count = 0, namesLen = 0
    private var capacity = 256, namesCapacity = 4096
    var parent: UnsafeMutablePointer<UInt32>, nameOff: UnsafeMutablePointer<UInt32>
    var type: UnsafeMutablePointer<UInt32>, bsdFlags: UnsafeMutablePointer<UInt32>
    var fileid: UnsafeMutablePointer<UInt64>, dev: UnsafeMutablePointer<Int32>
    var size: UnsafeMutablePointer<UInt64>, mtime: UnsafeMutablePointer<Int64>, names: UnsafeMutablePointer<UInt8>
    private static func alloc<T>(_ t: T.Type, _ n: Int) -> UnsafeMutablePointer<T> {
        malloc(n * MemoryLayout<T>.stride)!.bindMemory(to: t, capacity: n)
    }
    init() {
        parent = Self.alloc(UInt32.self, 256); nameOff = Self.alloc(UInt32.self, 257)
        type = Self.alloc(UInt32.self, 256); bsdFlags = Self.alloc(UInt32.self, 256)
        fileid = Self.alloc(UInt64.self, 256); dev = Self.alloc(Int32.self, 256)
        size = Self.alloc(UInt64.self, 256); mtime = Self.alloc(Int64.self, 256); names = Self.alloc(UInt8.self, 4096)
        nameOff[0] = 0
    }
    deinit { free(parent); free(nameOff); free(type); free(bsdFlags); free(fileid); free(dev); free(size); free(mtime); free(names) }
    private func grow<T>(_ p: inout UnsafeMutablePointer<T>, _ n: Int) {
        p = realloc(p, n * MemoryLayout<T>.stride)!.bindMemory(to: T.self, capacity: n)
    }
    func append(parent p: Int, name: UnsafeBufferPointer<UInt8>, attrs: EntryAttrs, fileid: UInt64 = 0, dev: Int32 = 0) {
        if count == capacity {
            capacity += capacity / 2
            grow(&parent, capacity); grow(&nameOff, capacity+1); grow(&type, capacity)
            grow(&bsdFlags, capacity); grow(&self.fileid, capacity); grow(&self.dev, capacity); grow(&size, capacity); grow(&mtime, capacity)
        }
        if namesLen + name.count > namesCapacity {
            namesCapacity = max(namesLen + name.count, namesCapacity + namesCapacity / 2); grow(&names, namesCapacity)
        }
        self.fileid[count] = fileid; self.dev[count] = dev
        parent[count] = UInt32(p); type[count] = attrs.type; bsdFlags[count] = attrs.bsdFlags
        size[count] = attrs.size; mtime[count] = attrs.mtime
        if !name.isEmpty { names.advanced(by: namesLen).update(from: name.baseAddress!, count: name.count) }
        namesLen += name.count; count += 1; nameOff[count] = UInt32(namesLen)
    }
    func attrs(_ i: Int) -> EntryAttrs { EntryAttrs(type: type[i], bsdFlags: bsdFlags[i], size: size[i], mtime: mtime[i]) }
    func name(_ i: Int) -> UnsafeBufferPointer<UInt8> {
        UnsafeBufferPointer(start: names.advanced(by: Int(nameOff[i])), count: Int(nameOff[i+1]-nameOff[i]))
    }
}

public final class IndexUpdater {
    private let cancellationLock = NSLock()
    private var cancelled = false
    private var descriptors: [DirectoryDescriptor] = []
    internal var isCancelled: Bool { cancellationLock.lock(); defer { cancellationLock.unlock() }; return cancelled }
    public func cancel() {
        cancellationLock.lock(); cancelled = true; let handles = descriptors; cancellationLock.unlock()
        for handle in handles { handle.close() }
    }
    private func register(_ fd: Int32) -> DirectoryDescriptor? {
        let handle = DirectoryDescriptor(fd)
        cancellationLock.lock(); defer { cancellationLock.unlock() }
        guard !cancelled else { handle.close(); return nil }
        descriptors.append(handle); return handle
    }
    private func release(_ handle: DirectoryDescriptor) {
        handle.close()
        cancellationLock.lock(); descriptors.removeAll { $0 === handle }; cancellationLock.unlock()
    }
    private var coverage = CoverageStats()
    private let config: IndexConfig
    private let devices: Set<dev_t>
    private let privateRoot: String?
    internal var onPhase3: (() -> Void)?
    internal var onReconcilePass: (() -> Void)?
    internal var onMergeChunk: (() -> Void)?
    internal var onSubtreeDirectoryOpen: ((UnsafeBufferPointer<UInt8>) -> Void)?
    // Only the path-normalization phase owns Strings; merge loops use byte spans.
    public init(config: IndexConfig) {
        self.config = config
        // Foundation can shorten /private/var to /var. FSEvents delivers the
        // physical spelling. Only translate aliases that resolve to this root.
        if config.rootPath != "/", let resolved = realpath(config.rootPath, nil) {
            defer { free(resolved) }
            let physical = String(cString: resolved)
            privateRoot = physical == "/private" + config.rootPath ? physical : nil
        } else { privateRoot = nil }
        var s = stat(), d = Set<dev_t>()
        if stat(config.rootPath, &s) == 0 { d.insert(s.st_dev) }
        if config.rootPath == "/" && stat("/System/Volumes/Data", &s) == 0 { d.insert(s.st_dev) }
        devices = d
        _ = Pinyin.shared
    }
    private func allowed(_ bytes: UnsafeBufferPointer<UInt8>, isDirectory: Bool = true) -> Bool {
        let root = config.rootPath.utf8
        if bytes.count < root.count || !bytes.prefix(root.count).elementsEqual(root) { return false }
        if config.rootPath != "/" && bytes.count > root.count && bytes[root.count] != 47 { return false }
        if config.isExcluded(path: bytes, isDirectory: isDirectory) { return false }
        return true
    }
    private func attrs(_ path: [UInt8]) -> EntryAttrs? {
        guard !isCancelled else { return nil }
        var s = stat(), cpath = path; cpath.append(0)
        let ok = cpath.withUnsafeBufferPointer { lstat(UnsafeRawPointer($0.baseAddress!).assumingMemoryBound(to: CChar.self), &s) == 0 }
        if !ok && (errno == EPERM || errno == EACCES) {
            path.withUnsafeBufferPointer { coverage.record(.noAccess, path: $0) }
        }
        guard ok, devices.contains(s.st_dev) else { return nil }
        let t = s.st_mode & S_IFMT
        return EntryAttrs(type: t == S_IFDIR ? 1 : t == S_IFLNK ? 2 : t == S_IFREG ? 0 : 3, bsdFlags: s.st_flags, size: UInt64(max(0, s.st_size)), mtime: Int64(s.st_mtimespec.tv_sec))
    }
    public func apply(_ changes: [FSChange], to store: IndexStore) -> ApplySummary {
        apply(changes, to: store, mutationTime: nil)
    }
    // Internal timing excludes all disk I/O and measures exactly phases 2 and 4.
    internal func apply(_ changes: [FSChange], to store: IndexStore, mutationTime: ((Double) -> Void)?) -> ApplySummary {
        guard !isCancelled else { return ApplySummary() }
        let start = CFAbsoluteTimeGetCurrent()
        coverage = CoverageStats()
        var paths: [String: UInt32] = [:], rawPaths: [String: String] = [:], maxId: UInt64 = 0
        var skippedPaths = Set<String>()
        for change in changes {
            if isCancelled { return ApplySummary() }
            maxId = max(maxId, change.eventId)
            var path = change.path
            if config.rootPath == "/" && (path == "/System/Volumes/Data" || path.hasPrefix("/System/Volumes/Data/")) {
                path.removeFirst("/System/Volumes/Data".count); if path.isEmpty { path = "/" }
            } else if let privateRoot, path == privateRoot || path.hasPrefix(privateRoot + "/") {
                path.removeFirst("/private".count)
            }
            while path.count > 1 && path.last == "/" { path.removeLast() }
            let rawPath = path
            if path.utf8.contains(where: { $0 >= 128 }) { path = path.precomposedStringWithCanonicalMapping }
            let bytes = Array(path.utf8)
            let accepted = bytes.withUnsafeBufferPointer { span in
                // A file can be replaced by an excluded directory at the same path.
                // Keep the event so the previous file can be removed below.
                allowed(span) || allowed(span, isDirectory: false)
            }
            if accepted {
                paths[path, default: 0] |= change.flags
                if !rawPath.utf8.elementsEqual(path.utf8) { rawPaths[path] = rawPath }
            }
            else if skippedPaths.insert(path).inserted {
                bytes.withUnsafeBufferPointer { if let reason = config.exclusionReason(path: $0) { coverage.record(reason, path: $0) } }
            }
        }
        // FileEvents do not always include a separate parent-directory mtime event.
        // Refresh each immediate parent from disk in the same unlocked I/O phase.
        for path in Array(paths.keys) where path != config.rootPath {
            if let slash = path.lastIndex(of: "/") {
                let parent = slash == path.startIndex ? "/" : String(path[..<slash])
                if Array(parent.utf8).withUnsafeBufferPointer({ allowed($0) }) { paths[parent, default: 0] |= 0 }
            }
        }
        var actualName = [UInt8](repeating: 0, count: 1024)
        let disk = paths.keys.sorted().map { path -> DiskChange in
            var bytes = Array(path.utf8)
            var diskPath = path
            var attributes = attrs(bytes)
            if attributes == nil, let raw = rawPaths[path] {
                attributes = attrs(Array(raw.utf8))
                if attributes != nil { diskPath = raw }
            }
            let originalBytes = bytes
            let nameStart = (bytes.lastIndex(of: 47) ?? -1) + 1
            if attributes != nil && path != config.rootPath {
                let n = diskPath.withCString { pinfind_actual_name($0, &actualName, actualName.count) }
                if n > 0 {
                    bytes.removeSubrange(nameStart...)
                    let raw = actualName.prefix(Int(n))
                    if raw.contains(where: { $0 >= 128 }) { bytes.append(contentsOf: String(decoding: raw, as: UTF8.self).precomposedStringWithCanonicalMapping.utf8) }
                    else { bytes.append(contentsOf: raw) }
                }
            }
            let previousBytes = bytes != originalBytes ? originalBytes : nil
            if attributes?.type == 1 && !bytes.withUnsafeBufferPointer({ allowed($0) }) {
                bytes.withUnsafeBufferPointer { if let reason = config.exclusionReason(path: $0) { coverage.record(reason, path: $0) } }
                return DiskChange(bytes: bytes, flags: paths[path]!, attrs: nil, nameStart: nameStart, previousBytes: previousBytes)
            }
            return DiskChange(bytes: bytes, flags: paths[path]!, attrs: attributes, nameStart: nameStart, previousBytes: previousBytes)
        }
        guard !isCancelled else { return ApplySummary() }
        var summary = ApplySummary(), requests: [ScanRequest] = [], mutationMs = 0.0
        requests.reserveCapacity(disk.count)
        var inheritedChanges = Set<UInt32>()
        func childInheritance(_ i: UInt32) -> UInt8 {
            let n = Int(i)
            return Classifier.inheritedForChildren(dirFlags: store.flags[n], dirName: store.nameBytes(i), dirDepth: store.depth[n], parentName: store.nameBytes(store.parent[Int(store.parent[n])]), isHome: i == store.homeIndex)
        }
        func update(_ i: UInt32, name: UnsafeBufferPointer<UInt8>, attrs: EntryAttrs) -> UInt32 {
            let wasDir = store.flags[Int(i)] & PinfindFlag.dir != 0
            let before = wasDir ? childInheritance(i) : 0
            let result = store.update(i, name: name, attrs: attrs)
            if attrs.type == 1 && (!wasDir || result != i || childInheritance(result) != before) {
                inheritedChanges.insert(result)
            }
            return result
        }
        store.write {
            let begin = CFAbsoluteTimeGetCurrent(), beforeDeleted = store.deletedCount
            var sweep = false, changed = false
            for (ordinal, change) in disk.enumerated() {
                change.bytes.withUnsafeBufferPointer { path in
                    guard let attrs = change.attrs else {
                        if let i = store.resolve(bytes: path), i != 0 { sweep = store.remove(i) || sweep; changed = true }
                        return
                    }
                    if attrs.type != 1 && config.hasExcludedExtensions && config.excludesFile(name: UnsafeBufferPointer(start: path.baseAddress!.advanced(by: change.nameStart), count: path.count - change.nameStart)) {
                        coverage.record(.fileType, path: path)
                        if let i = store.resolve(bytes: path), i != 0 { sweep = store.remove(i) || sweep; changed = true }
                        return
                    }
                    if path.elementsEqual(config.rootPath.utf8) {
                        if attrs.type == 1 && change.flags & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 { requests.append(ScanRequest(change: ordinal, end: path.count, reconcile: true)) }
                        return
                    }
                    let parentEnd = change.nameStart == 1 ? 1 : change.nameStart - 1
                    let parentPath = UnsafeBufferPointer(start: path.baseAddress!, count: parentEnd)
                    guard let p = store.resolve(bytes: parentPath), store.flags[Int(p)] & PinfindFlag.dir != 0 else {
                        var end = config.rootPath.utf8.count, ancestor: UInt32 = 0
                        while end < parentEnd {
                            if path[end] == 47 { end += 1 }
                            let a = end; while end < parentEnd && path[end] != 47 { end += 1 }
                            let name = UnsafeBufferPointer(start: path.baseAddress!.advanced(by: a), count: end-a)
                            guard let child = store.lookup(parent: ancestor, name: name), store.flags[Int(child)] & PinfindFlag.dir != 0 else { break }
                            ancestor = child
                        }
                        requests.append(ScanRequest(change: ordinal, end: end, reconcile: false)); return
                    }
                    let name = UnsafeBufferPointer(start: path.baseAddress!.advanced(by: change.nameStart), count: path.count-change.nameStart)
                    if let i = store.lookup(parent: p, name: name) {
                        if let old = change.previousBytes,
                           let oldIndex = old.withUnsafeBufferPointer({ store.resolve(bytes: $0) }),
                           oldIndex != 0, oldIndex != i {
                            sweep = store.remove(oldIndex) || sweep; changed = true
                        }
                        let n = update(i, name: name, attrs: attrs); changed = true
                        if n != i { summary.inserted += 1; sweep = true; if attrs.type == 1 { requests.append(ScanRequest(change: ordinal, end: path.count, reconcile: false)) } }
                        else {
                            summary.updated += 1
                            // FSEvents can coalesce a replacement into a single event at
                            // the old path, without reporting any of either tree's children.
                            let replacement = UInt32(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved)
                            if attrs.type == 1 && change.flags & replacement != 0 {
                                requests.append(ScanRequest(change: ordinal, end: path.count, reconcile: true))
                            }
                        }
                    } else if let old = change.previousBytes,
                              let oldIndex = old.withUnsafeBufferPointer({ store.resolve(bytes: $0) }), oldIndex != 0 {
                        // Non-ASCII case-only renames hash to a different bucket; replace the old entry cleanly.
                        sweep = store.remove(oldIndex) || sweep
                        _ = store.insert(parent: p, name: name, attrs: attrs); summary.inserted += 1; changed = true
                        if attrs.type == 1 { requests.append(ScanRequest(change: ordinal, end: path.count, reconcile: false)) }
                    } else {
                        _ = store.insert(parent: p, name: name, attrs: attrs); summary.inserted += 1; changed = true
                        if attrs.type == 1 { requests.append(ScanRequest(change: ordinal, end: path.count, reconcile: false)) }
                    }
                    if attrs.type == 1 && change.flags & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 { requests.append(ScanRequest(change: ordinal, end: path.count, reconcile: true)) }
                }
            }
            if sweep { store.sweep(); changed = true }
            if changed { store.version &+= 1 }
            summary.removed += Int(store.deletedCount - beforeDeleted)
            mutationMs += (CFAbsoluteTimeGetCurrent()-begin)*1000
        }
        var roots: [String: Bool] = [:]
        for request in requests {
            let path = String(decoding: disk[request.change].bytes.prefix(request.end), as: UTF8.self)
            // Sorting with the separator keeps a/ next to a/b/ even when a-1/ exists.
            let prefix = path == "/" ? path : path + "/"
            roots[prefix] = (roots[prefix] ?? false) || request.reconcile
        }
        var outer: [(prefix: String, reconcile: Bool)] = []
        for prefix in roots.keys.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
            if let last = outer.last, prefix.utf8.starts(with: last.prefix.utf8) {
                if roots[prefix] == true { outer[outer.count - 1].reconcile = true }
            } else { outer.append((prefix, roots[prefix]!)) }
        }
        guard !isCancelled else { return summary }
        onPhase3?()
        let beforeDeleted = store.read { store.deletedCount }
        var reconcileBits: UnsafeMutablePointer<UInt8>?, bitsCapacity = 0
        defer { free(reconcileBits) }
        func mark(_ i: UInt32, bit: UInt8) {
            if Int(i) >= bitsCapacity {
                let capacity = store.capacity
                reconcileBits = realloc(reconcileBits, capacity)!.bindMemory(to: UInt8.self, capacity: capacity)
                reconcileBits!.advanced(by: bitsCapacity).initialize(repeating: 0, count: capacity - bitsCapacity)
                bitsCapacity = capacity
            }
            reconcileBits![Int(i)] |= bit
        }
        var phase4Mutated = false
        func finishCancelledPhase4() {
            guard phase4Mutated else { return }
            store.write {
                if store.deletedCount != beforeDeleted { store.sweep() }
                if !store.fsEventsUUID.isEmpty { store.fsEventsUUID = "" }
                store.snapshotVersion &+= 1
                store.version &+= 1
            }
        }
        // Keep only one subtree and its ID map alive, even during a wide directory burst.
        for (prefix, reconcile) in outer {
            if isCancelled { finishCancelledPhase4(); return summary }
            let path = prefix == "/" ? prefix : String(prefix.dropLast())
            guard let tree = readSubtree(path, rawRoot: rawPaths[path]) else { continue }
            summary.scannedDirs += 1
            let isRoot = path == config.rootPath
            let parent = isRoot ? path : (path as NSString).deletingLastPathComponent
            guard let rootParent = store.read({ store.resolve(path: parent) }) else { continue }
            let ids = UnsafeMutablePointer<UInt32>.allocate(capacity: tree.count)
            defer { ids.deallocate() }
            var j = 0
            while j < tree.count {
                if isCancelled { finishCancelledPhase4(); return summary }
                store.write {
                    let begin = CFAbsoluteTimeGetCurrent()
                    var changed = false
                    let end = min(tree.count, j + 20_000)
                    while j < end {
                        if j == 0 && isRoot { ids[j] = 0 }
                        else {
                            let p = j == 0 ? rootParent : ids[Int(tree.parent[j])]
                            let name = tree.name(j), attrs = tree.attrs(j)
                            if let i = store.lookup(parent: p, name: name) {
                                ids[j] = update(i, name: name, attrs: attrs)
                                if ids[j] != i { summary.inserted += 1 } else { summary.updated += 1 }
                            } else {
                                ids[j] = store.insert(parent: p, name: name, attrs: attrs); summary.inserted += 1
                            }
                            changed = true
                        }
                        if reconcile { mark(ids[j], bit: 2) }
                        j += 1
                    }
                    if changed { store.version &+= 1; phase4Mutated = true }
                    mutationMs += (CFAbsoluteTimeGetCurrent()-begin)*1000
                }
                onMergeChunk?()
            }
            if reconcile { mark(ids[0], bit: 1) }
        }
        guard !isCancelled else { finishCancelledPhase4(); return summary }
        store.write {
            let begin = CFAbsoluteTimeGetCurrent()
            var changed = false
            if reconcileBits != nil {
                // Mark all reconciliation roots together, then delete untouched descendants.
                // Non-reconciled merges may have grown the store after the last mark.
                mark(UInt32(store.count - 1), bit: 0)
                let bits = reconcileBits!
                onReconcilePass?()
                for i in 1..<store.count where bits[Int(store.parent[i])] & 1 != 0 { bits[i] |= 1 }
                onReconcilePass?()
                for i in 1..<store.count where bits[i] == 1 && store.isLive(UInt32(i)) {
                    _ = store.remove(UInt32(i)); changed = true
                }
            }
            if store.deletedCount != beforeDeleted { store.sweep(); changed = true }
            if !inheritedChanges.isEmpty {
                let affected = UnsafeMutablePointer<UInt8>.allocate(capacity: store.count)
                affected.initialize(repeating: 0, count: store.count)
                defer { affected.deallocate() }
                for i in inheritedChanges { affected[Int(i)] = 1 }
                let mask = PinfindFlag.noise | PinfindFlag.inPackage | PinfindFlag.userArea
                for i in 1..<store.count {
                    let p = store.parent[i]
                    if affected[Int(p)] != 0 {
                        affected[i] = 1
                        store.flags[i] = (store.flags[i] & ~mask) | childInheritance(p)
                    }
                }
                changed = true
            }
            if !coverage.buckets.isEmpty {
                // The first access denial also changes the empty-results guidance.
                if coverage[.noAccess].count > 0 && store.coverage[.noAccess].count == 0 { changed = true }
                store.coverage.merge(coverage)
                store.snapshotVersion &+= 1
            }
            // A delayed batch still reconciles its paths. Only a new scan can
            // reset the cursor after a journal change or event ID wrap.
            if maxId > store.lastEventId { store.lastEventId = maxId; store.snapshotVersion &+= 1 }
            if changed { store.version &+= 1 }
            summary.removed += Int(store.deletedCount - beforeDeleted)
            mutationMs += (CFAbsoluteTimeGetCurrent()-begin)*1000
        }
        if config.rootPath == "/" {
            var volumes = CoverageStats(); volumes.refreshVolumes()
            store.write {
                if store.coverage[.volumes] != volumes[.volumes] { store.coverage.buckets[.volumes] = volumes[.volumes]; store.version &+= 1 }
            }
        }
        summary.mutationMs = mutationMs
        mutationTime?(mutationMs)
        summary.elapsedMs = (CFAbsoluteTimeGetCurrent()-start)*1000
        return summary
    }
    private func readSubtree(_ root: String, rawRoot: String? = nil) -> Subtree? {
        guard !isCancelled else { return nil }
        var path = Array(root.utf8)
        var diskPath = path
        // Capture the root identity before opening, just as queued children use bulk file IDs.
        var expected = stat()
        var statOK = root.withCString { lstat($0, &expected) == 0 }
        if !statOK, let rawRoot {
            statOK = rawRoot.withCString { lstat($0, &expected) == 0 }
            if statOK { diskPath = Array(rawRoot.utf8) }
        }
        guard statOK, expected.st_mode & S_IFMT == S_IFDIR,
              devices.contains(expected.st_dev), path.withUnsafeBufferPointer({ allowed($0) }) else { return nil }
        let tree = Subtree()
        func appendRoot(_ info: stat) {
            let attrs = EntryAttrs(type: 1, bsdFlags: info.st_flags, size: UInt64(max(0, info.st_size)), mtime: Int64(info.st_mtimespec.tv_sec))
            let name = root == config.rootPath ? [] : Array(path.suffix(from: (path.lastIndex(of: 47) ?? -1)+1))
            name.withUnsafeBufferPointer { tree.append(parent: 0, name: $0, attrs: attrs) }
        }
        if expected.st_flags & config.datalessMask != 0 {
            // Keep the directory searchable and reconcile stale descendants
            // without asking the provider to enumerate an evicted directory.
            path.withUnsafeBufferPointer { coverage.record(.cloud, path: $0) }
            appendRoot(expected)
            return tree
        }
        if let hook = onSubtreeDirectoryOpen { path.withUnsafeBufferPointer(hook) }
        guard !isCancelled else { return nil }
        let rootFD = withUnsafeTemporaryAllocation(of: CChar.self, capacity: diskPath.count + 1) { cpath in
            for i in diskPath.indices { cpath[i] = CChar(bitPattern: diskPath[i]) }
            cpath[diskPath.count] = 0
            return open(cpath.baseAddress!, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard rootFD >= 0 else { if errno == EPERM || errno == EACCES { path.withUnsafeBufferPointer { coverage.record(.noAccess, path: $0) } }; return nil }
        guard let rootHandle = register(rootFD) else { return nil }
        var opened = stat()
        guard rootHandle.use({ fstat($0, &opened) }) == 0, opened.st_mode & S_IFMT == S_IFDIR,
              opened.st_ino == expected.st_ino, opened.st_dev == expected.st_dev,
              devices.contains(opened.st_dev) else { release(rootHandle); return nil }
        appendRoot(opened)
        let scratchSize = 256 * 1024
        let scratch = UnsafeMutableRawPointer.allocate(byteCount: scratchSize, alignment: 8)
        let entries = UnsafeMutablePointer<pinfind_dirent>.allocate(capacity: scratchSize / 32)
        defer { scratch.deallocate(); entries.deallocate() }
        var rawDirNames: [Int: [UInt8]] = [:]
        func descend(_ parent: Int, handle: DirectoryDescriptor) {
            var closed = false
            defer { if !closed { release(handle) } }
            if isCancelled { return }
            if tree.bsdFlags[parent] & config.datalessMask != 0 { path.withUnsafeBufferPointer { coverage.record(.cloud, path: $0) }; return }
            if !config.indexPackageContents {
                let isPackage = path.withUnsafeBufferPointer { bytes in
                    let start = (bytes.lastIndex(of: 47) ?? -1) + 1
                    return Classifier.isPackageExtension(UnsafeBufferPointer(start: bytes.baseAddress!.advanced(by: start), count: bytes.count - start))
                }
                if isPackage { path.withUnsafeBufferPointer { coverage.record(.packages, path: $0) }; return }
            }
            let filterFiles = path.withUnsafeBufferPointer { config.filtersFiles(inDirectory: $0) }
            let first = tree.count
            while true {
                if isCancelled { return }
                let n = handle.use { pinfind_read_dir($0, scratch, scratchSize, entries, Int32(scratchSize/32)) }
                if n <= 0 { if n < 0 && (errno == EPERM || errno == EACCES) { path.withUnsafeBufferPointer { coverage.record(.noAccess, path: $0) } }; break }
                for j in 0..<Int(n) {
                    let e = entries[j]
                    if e.name_len == 0 { continue }
                    if e.error != 0 {
                        if e.error == EPERM || e.error == EACCES {
                            let name = UnsafeBufferPointer(start: UnsafeRawPointer(e.name).assumingMemoryBound(to: UInt8.self), count: Int(e.name_len))
                            path.withUnsafeBufferPointer { coverage.record(.noAccess, parent: $0, name: name) }
                        }
                        continue
                    }
                    if !devices.contains(e.dev) { continue }
                    let raw = UnsafeBufferPointer(start: UnsafeRawPointer(e.name).assumingMemoryBound(to: UInt8.self), count: Int(e.name_len))
                    if raw.elementsEqual([46]) || raw.elementsEqual([46,46]) { continue }
                    func append(_ name: UnsafeBufferPointer<UInt8>, preserveRaw: Bool) {
                        if e.type != 1 && config.hasExcludedExtensions && config.excludesFile(name: name) {
                            path.withUnsafeBufferPointer { coverage.record(.fileType, parent: $0, name: name) }
                            return
                        }
                        let length = path.count
                        if path.last != 47 { path.append(47) }; path.append(contentsOf: name)
                        defer { path.removeLast(path.count-length) }
                        if (e.type == 1 || filterFiles || !config.userExcludedPaths.isEmpty) && !path.withUnsafeBufferPointer({ allowed($0, isDirectory: e.type == 1) }) {
                            path.withUnsafeBufferPointer { if let reason = config.exclusionReason(path: $0, isDirectory: e.type == 1) { coverage.record(reason, path: $0) } }
                            return
                        }
                        let childIndex = tree.count
                        tree.append(parent: parent, name: name, attrs: EntryAttrs(type: e.type, bsdFlags: e.bsd_flags, size: e.size, mtime: e.mtime), fileid: e.fileid, dev: e.dev)
                        if preserveRaw && e.type == 1 { rawDirNames[childIndex] = Array(raw) }
                    }
                    if raw.contains(where: { $0 >= 128 }) {
                        let normalized = Array(String(decoding: raw, as: UTF8.self).precomposedStringWithCanonicalMapping.utf8)
                        normalized.withUnsafeBufferPointer { append($0, preserveRaw: !$0.elementsEqual(raw)) }
                    } else { append(raw, preserveRaw: false) }
                }
            }
            // Close the parent descriptor before recursing so deep trees never exhaust RLIMIT_NOFILE.
            release(handle); closed = true
            let end = tree.count
            for child in first..<end where tree.type[child] == 1 {
                if isCancelled { return }
                let length = path.count, diskLength = diskPath.count
                if path.last != 47 { path.append(47) }
                path.append(contentsOf: tree.name(child))
                if diskPath.last != 47 { diskPath.append(47) }
                if let rawName = rawDirNames.removeValue(forKey: child) { diskPath.append(contentsOf: rawName) }
                else { diskPath.append(contentsOf: tree.name(child)) }
                defer { path.removeLast(path.count-length); diskPath.removeLast(diskPath.count-diskLength) }
                if tree.bsdFlags[child] & config.datalessMask != 0 {
                    path.withUnsafeBufferPointer { coverage.record(.cloud, path: $0) }
                    continue
                }
                if let hook = onSubtreeDirectoryOpen { path.withUnsafeBufferPointer(hook) }
                if isCancelled { return }
                let childFD = withUnsafeTemporaryAllocation(of: CChar.self, capacity: diskPath.count + 1) { cpath in
                    for i in diskPath.indices { cpath[i] = CChar(bitPattern: diskPath[i]) }
                    cpath[diskPath.count] = 0
                    return open(cpath.baseAddress!, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                }
                if childFD >= 0 {
                    guard let childHandle = register(childFD) else { return }
                    var openedChild = stat()
                    if childHandle.use({ fstat($0, &openedChild) }) == 0 && openedChild.st_mode & S_IFMT == S_IFDIR && UInt64(openedChild.st_ino) == tree.fileid[child] && openedChild.st_dev == tree.dev[child] && devices.contains(openedChild.st_dev) {
                        tree.bsdFlags[child] = openedChild.st_flags
                        descend(child, handle: childHandle)
                    } else { release(childHandle) }
                } else if errno == EPERM || errno == EACCES { path.withUnsafeBufferPointer { coverage.record(.noAccess, path: $0) } }
            }
        }
        descend(0, handle: rootHandle); return isCancelled ? nil : tree
    }
}
