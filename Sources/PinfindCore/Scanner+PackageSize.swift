import CPinfind
import Darwin
import Foundation

extension Scanner {
    /// Sum logical file lengths without reading contents, following nested links,
    /// or building a second index for the files inside the application.
    package static func packageSize(at path: String, cancelled: () -> Bool) -> UInt64? {
        let capacity = 64 * 1024
        let scratch = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 8)
        let entries = UnsafeMutablePointer<pinfind_dirent>.allocate(capacity: capacity / 32)
        defer { scratch.deallocate(); entries.deallocate() }
        let root = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        var directories = [root], total: UInt64 = 0
        while let directory = directories.popLast() {
            if cancelled() { return nil }
            let fd = open(directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            while true {
                if cancelled() { return nil }
                let count = pinfind_read_dir(fd, scratch, capacity, entries, Int32(capacity / 32))
                guard count >= 0 else { return nil }
                if count == 0 { break }
                for i in 0..<Int(count) {
                    let entry = entries[i]
                    guard entry.error == 0 else { return nil }
                    if entry.type == 0 { total += entry.size }
                    if entry.type == 1, entry.bsd_flags & UInt32(SF_DATALESS) == 0, let name = entry.name {
                        let component = String(cString: name)
                        if component != "." && component != ".." { directories.append(directory + "/" + component) }
                    }
                }
            }
        }
        return total
    }
}
