import Foundation
import Darwin

public final class IndexStore {
    public internal(set) var rootPath: String
    public let caseSensitiveNames: Bool
    public internal(set) var count: Int, namesLen: Int, altCount: Int, altLen: Int
    public internal(set) var capacity: Int, namesCapacity: Int, altCapacity: Int, altNamesCapacity: Int
    public internal(set) var configFingerprint: UInt64
    internal var scopeFingerprint: UInt64 = 0
    public var homeIndex: UInt32, deletedCount: UInt32 = 0, liveCount: Int
    // Cursor and coverage changes must be saved without evicting filename results.
    internal var snapshotVersion: UInt64 = 0
    public var version: UInt64 = 0 { didSet { snapshotVersion &+= 1 } }
    public var lastEventId: UInt64 = 0, scanFinishedAt: UInt64
    public var coverage = CoverageStats()
    public var fsEventsUUID: String = ""
    public internal(set) var nameOff: UnsafeMutablePointer<UInt32>, parent: UnsafeMutablePointer<UInt32>
    public internal(set) var sizeC: UnsafeMutablePointer<UInt32>, mtime: UnsafeMutablePointer<UInt32>
    public internal(set) var flags: UnsafeMutablePointer<UInt8>, depth: UnsafeMutablePointer<UInt8>, kind: UnsafeMutablePointer<UInt8>
    public internal(set) var names: UnsafeMutablePointer<UInt8>
    private var nameRegion: MappedNames?
    // A rescan can retire over 100 MiB of metadata and hash storage at once.
    // Only large anonymous allocations are tracked, outside query loops.
    private var mappedColumns: [UnsafeMutableRawPointer: Int] = [:]
    internal var mappedNames: MappedNames? { nameRegion?.isFileBacked == true ? nameRegion : nil }
    public internal(set) var altOff: UnsafeMutablePointer<UInt32>, altOwner: UnsafeMutablePointer<UInt32>, altNames: UnsafeMutablePointer<UInt8>
    public internal(set) var table: UnsafeMutablePointer<UInt32>?
    public internal(set) var tableCapacity = 0
    // Read under the store lock, as with other store properties.
    public var hashReady: Bool { table != nil }
    internal var tableUsed = 0
    internal var fullKey: [UInt8] = [], initialKey: [UInt8] = []
    private var rwlock = pthread_rwlock_t()
    private static func alloc<T>(_ type: T.Type, _ count: Int) -> UnsafeMutablePointer<T> {
        let ptr = malloc(max(1, count) * MemoryLayout<T>.stride)!
        return ptr.bindMemory(to: T.self, capacity: max(1, count))
    }
    static func allocateColumn<T: FixedWidthInteger>(_ type: T.Type, _ count: Int) -> (pointer: UnsafeMutablePointer<T>, mappedBytes: Int) {
        let bytes = count * MemoryLayout<T>.stride
        if bytes >= MappedNames.minimumBytes,
           let ptr = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0), ptr != MAP_FAILED {
            return (ptr.bindMemory(to: type, capacity: count), bytes)
        }
        return (alloc(type, count), 0)
    }
    private static func column<T: FixedWidthInteger>(_ type: T.Type, _ count: Int, _ regions: inout [UnsafeMutableRawPointer: Int]) -> UnsafeMutablePointer<T> {
        let (pointer, bytes) = allocateColumn(type, count)
        if bytes > 0 { regions[UnsafeMutableRawPointer(pointer)] = bytes }
        return pointer
    }
    private func releaseColumn(_ pointer: UnsafeMutableRawPointer) {
        if let bytes = mappedColumns.removeValue(forKey: pointer) { munmap(pointer, bytes) }
        else { free(pointer) }
    }
    func grow<T: FixedWidthInteger>(_ pointer: inout UnsafeMutablePointer<T>, to capacity: Int) {
        let raw = UnsafeMutableRawPointer(pointer)
        guard let bytes = mappedColumns[raw] else {
            pointer = realloc(raw, capacity * MemoryLayout<T>.stride)!.bindMemory(to: T.self, capacity: capacity)
            return
        }
        pointer = Self.column(T.self, capacity, &mappedColumns)
        memcpy(pointer, raw, bytes)
        releaseColumn(raw)
    }
    func installHash(_ built: (pointer: UnsafeMutablePointer<UInt32>, capacity: Int, mappedBytes: Int)) {
        if let table { releaseColumn(table) }
        if built.mappedBytes > 0 { mappedColumns[UnsafeMutableRawPointer(built.pointer)] = built.mappedBytes }
        table = built.pointer; tableCapacity = built.capacity; tableUsed = count
    }
    init(rootPath: String, count: Int, namesLen: Int, altCount: Int, altLen: Int, fingerprint: UInt64, homeIndex: UInt32, finishedAt: UInt64, caseSensitiveNames: Bool = false,
         mapNames: (Int) -> MappedNames? = { _ in nil }) {
        self.rootPath = rootPath; self.count = count; self.namesLen = namesLen; self.altCount = altCount; self.altLen = altLen
        // Keep insertion slack for FSEvents, but reserve less space for large, mostly stable catalogs.
        let divisor = count >= 100_000 ? 8 : 4
        self.capacity = count + count / divisor; self.namesCapacity = namesLen + namesLen / divisor
        self.altCapacity = altCount + altCount / divisor; self.altNamesCapacity = altLen + altLen / divisor
        self.configFingerprint = fingerprint; self.homeIndex = homeIndex; self.scanFinishedAt = finishedAt; self.liveCount = count
        self.caseSensitiveNames = caseSensitiveNames
        nameOff = Self.column(UInt32.self, capacity + 1, &mappedColumns)
        parent = Self.column(UInt32.self, capacity, &mappedColumns)
        sizeC = Self.column(UInt32.self, capacity, &mappedColumns)
        mtime = Self.column(UInt32.self, capacity, &mappedColumns)
        flags = Self.column(UInt8.self, capacity, &mappedColumns)
        depth = Self.column(UInt8.self, capacity, &mappedColumns)
        kind = Self.column(UInt8.self, capacity, &mappedColumns)
        let region = mapNames(namesCapacity) ?? MappedNames(anonymousCapacity: namesCapacity)
        nameRegion = region; names = region?.bytes ?? Self.alloc(UInt8.self, namesCapacity)
        altOff = Self.column(UInt32.self, altCapacity + 1, &mappedColumns)
        altOwner = Self.column(UInt32.self, altCapacity, &mappedColumns)
        altNames = Self.column(UInt8.self, altNamesCapacity, &mappedColumns)
        pthread_rwlock_init(&rwlock, nil)
    }
    deinit {
        releaseColumn(nameOff); releaseColumn(parent); releaseColumn(sizeC); releaseColumn(mtime)
        releaseColumn(flags); releaseColumn(depth); releaseColumn(kind)
        if nameRegion == nil { free(names) }
        if let table { releaseColumn(table) }
        releaseColumn(altOff); releaseColumn(altOwner); releaseColumn(altNames)
        pthread_rwlock_destroy(&rwlock)
    }
    // A save can race a search or a newer event. Never queue a writer in front
    // of a search just to replace equivalent bytes with a file-backed buffer.
    internal func installNamesIfIdle(_ mapping: MappedNames, savedVersion: UInt64) {
        guard pthread_rwlock_trywrlock(&rwlock) == 0 else { return }
        defer { pthread_rwlock_unlock(&rwlock) }
        guard snapshotVersion == savedVersion else { return }
        if nameRegion == nil { free(names) }
        names = mapping.bytes; nameRegion = mapping
    }
    internal func growNames(to capacity: Int) {
        let region = MappedNames(anonymousCapacity: capacity)
        if nameRegion != nil || region != nil {
            let buffer = region?.bytes ?? Self.alloc(UInt8.self, capacity)
            buffer.update(from: names, count: namesLen)
            if nameRegion == nil { free(names) }
            names = buffer; nameRegion = region
        } else {
            names = realloc(names, capacity)!.bindMemory(to: UInt8.self, capacity: capacity)
        }
        namesCapacity = capacity
    }
    public func read<T>(_ body: () throws -> T) rethrows -> T { pthread_rwlock_rdlock(&rwlock); defer { pthread_rwlock_unlock(&rwlock) }; return try body() }
    public func write<T>(_ body: () throws -> T) rethrows -> T { pthread_rwlock_wrlock(&rwlock); defer { pthread_rwlock_unlock(&rwlock) }; return try body() }
    // Called only on a newly loaded store, before publishing it to readers.
    internal func rebase(to root: String) {
        let delta = root.split(separator: "/").count - rootPath.split(separator: "/").count
        if delta != 0 { for i in 0..<count { depth[i] = UInt8(clamping: Int(depth[i]) + delta) } }
        rootPath = root
    }
    public func nameBytes(_ i: UInt32) -> UnsafeBufferPointer<UInt8> {
        let n = Int(i); return UnsafeBufferPointer(start: names.advanced(by: Int(nameOff[n])), count: Int(nameOff[n+1] - nameOff[n]))
    }
    public func name(_ i: UInt32) -> String { String(decoding: nameBytes(i), as: UTF8.self) }
    public func path(_ i: UInt32) -> String {
        if i == 0 { return rootPath }
        var chain: [UInt32] = []; var e = i
        while e != 0 { chain.append(e); e = parent[Int(e)] }
        let root = rootPath == "/" ? "" : rootPath
        let length = root.utf8.count + chain.reduce(0) { $0 + 1 + Int(nameOff[Int($1)+1] - nameOff[Int($1)]) }
        return String(unsafeUninitializedCapacity: length) { out in
            var p = 0
            for b in root.utf8 { out[p] = b; p += 1 }
            for e in chain.reversed() { out[p] = 47; p += 1; for b in nameBytes(e) { out[p] = b; p += 1 } }
            return p
        }
    }
    public func parentPath(_ i: UInt32) -> String { path(parent[Int(i)]) }
    public static func encodeSize(_ size: UInt64) -> UInt32 { size < 0x80000000 ? UInt32(size) : 0x80000000 | UInt32(min(size >> 12, 0x7fffffff)) }
    public static func decodeSize(_ c: UInt32) -> UInt64 { c & 0x80000000 == 0 ? UInt64(c) : UInt64(c & 0x7fffffff) << 12 }
    public func size(_ i: UInt32) -> UInt64 { Self.decodeSize(sizeC[Int(i)]) }
    public func modified(_ i: UInt32) -> Date { Date(timeIntervalSince1970: TimeInterval(mtime[Int(i)])) }
    public func isLive(_ i: UInt32) -> Bool { flags[Int(i)] & PinfindFlag.deleted == 0 }
    public var allocatedBytes: Int { (capacity + 1) * 4 + capacity * 4 * 3 + capacity * 3 + namesCapacity + (altCapacity + 1) * 4 + altCapacity * 4 + altNamesCapacity + tableCapacity * 4 }
}
