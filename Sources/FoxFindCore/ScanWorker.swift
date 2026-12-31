import Darwin

struct ScanRecord {
    let id, parent, size, mtime, length: UInt32
    let flags, depth, kind: UInt8
}

// Each worker appends to its own chain of anonymous blocks. A full scan used
// to grow nine arrays per worker and leave their old allocations cached after
// publication. Blocks never move and go back to the OS with the scan output.
final class ScanWorker {
    private final class Block {
        let base: UnsafeMutableRawPointer, capacity: Int
        private let mapped: Bool
        var used = 0

        init(minimum: Int) {
            capacity = max(1 << 20, minimum)
            if let ptr = mmap(nil, capacity, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0), ptr != MAP_FAILED {
                base = ptr; mapped = true
            } else {
                base = .allocate(byteCount: capacity, alignment: MemoryLayout<ScanRecord>.alignment); mapped = false
            }
        }

        deinit {
            if mapped { munmap(base, capacity) } else { base.deallocate() }
        }
    }

    private var blocks = [Block]()
    private(set) var nameByteCount = 0

    func append(id: UInt32, parent: UInt32, size: UInt32, mtime: UInt32, flags: UInt8, depth: UInt8, kind: UInt8, name: UnsafeBufferPointer<UInt8>) {
        let record = ScanRecord(id: id, parent: parent, size: size, mtime: mtime, length: UInt32(name.count), flags: flags, depth: depth, kind: kind)
        let bytes = MemoryLayout<ScanRecord>.size + name.count
        let block: Block
        if let last = blocks.last, bytes <= last.capacity - last.used { block = last }
        else { block = Block(minimum: bytes); blocks.append(block) }
        let start = block.base + block.used
        // Packed records can be unaligned. Both the header and UTF-8 bytes are trivial values.
        start.storeBytes(of: record, as: ScanRecord.self)
        if let source = name.baseAddress { (start + MemoryLayout<ScanRecord>.size).copyMemory(from: source, byteCount: name.count) }
        block.used += bytes; nameByteCount += name.count
    }

    func forEach(_ body: (ScanRecord, UnsafeBufferPointer<UInt8>) -> Void) {
        for block in blocks {
            var offset = 0
            while offset < block.used {
                let record = block.base.loadUnaligned(fromByteOffset: offset, as: ScanRecord.self)
                offset += MemoryLayout<ScanRecord>.size
                body(record, UnsafeBufferPointer(start: (block.base + offset).assumingMemoryBound(to: UInt8.self), count: Int(record.length)))
                offset += Int(record.length)
            }
        }
    }
}
