import Darwin
import CPinfind

// Only the manager's atomically replaced snapshots can back live pointers. In
// particular, don't depend on an arbitrary import or a removable volume staying
// available. A renamed/unlinked snapshot remains valid through its mapping.
final class MappedNames {
    static let minimumBytes = 1 << 20
    private let base: UnsafeMutableRawPointer
    private let length: Int
    private let mappedLength: Int
    let bytes: UnsafeMutablePointer<UInt8>
    var isFileBacked: Bool { mappedLength > 0 }

    // Large scan buffers must actually leave the process on publication. A
    // plain free() can leave the entire old blob in the allocator's cache.
    init?(anonymousCapacity capacity: Int) {
        guard capacity >= Self.minimumBytes,
              let base = mmap(nil, capacity, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0),
              base != MAP_FAILED else { return nil }
        self.base = base; length = capacity; mappedLength = 0
        bytes = base.bindMemory(to: UInt8.self, capacity: capacity)
    }

    static func localSnapshotSize(_ fd: Int32) -> Int? {
        var file = stat(), data = stat()
        guard fstat(fd, &file) == 0, file.st_mode & S_IFMT == S_IFREG,
              file.st_uid == geteuid(), file.st_mode & 0o077 == 0, file.st_nlink == 1,
              file.st_size >= minimumBytes, stat("/System/Volumes/Data", &data) == 0,
              file.st_dev == data.st_dev else { return nil }
        return Int(file.st_size)
    }

    init?(fd: Int32, offset: Int, source: UnsafeRawPointer, count: Int, capacity: Int) {
        guard count >= Self.minimumBytes, count <= capacity else { return nil }
        let page = Int(getpagesize()), prefix = offset % page
        let mapped = (prefix + count) / page * page
        let length = prefix + capacity
        let protection = PROT_READ | PROT_WRITE
        // Reserve our own contiguous address range first. MAP_FIXED replaces only
        // whole pages in that reservation, never the caller's or another thread's.
        guard let base = mmap(nil, length, protection, MAP_ANON | MAP_PRIVATE, -1, 0), base != MAP_FAILED else { return nil }
        guard mmap(base, mapped, protection, MAP_PRIVATE | MAP_FIXED, fd, off_t(offset - prefix)) == base else {
            munmap(base, length); return nil
        }
        // Case-only renames use private copy-on-write. Appends and the final
        // partial page live in anonymous memory, even at the end of the file.
        let copied = mapped - prefix
        if copied < count { memcpy(base + mapped, source + copied, count - copied) }
        self.base = base; self.length = length; mappedLength = mapped
        bytes = (base + prefix).bindMemory(to: UInt8.self, capacity: capacity)
    }

    // A newly mapped address still incurs soft faults for cached pages. Do this
    // on the loading or saving queue before exposing the pointer to a query.
    func prepareForSearch() {
        pinfind_touch_pages(base.assumingMemoryBound(to: UInt8.self), mappedLength)
    }

    deinit { munmap(base, length) }
}
