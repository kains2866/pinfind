import Foundation
import CPinfind

public struct SearchSource {
    public let id: String, displayName: String, isOnline: Bool, store: IndexStore
    private let explainPath: ((String) -> CoverageExplanation)?
    public init(id: String, displayName: String, isOnline: Bool, store: IndexStore, explainPath: ((String) -> CoverageExplanation)? = nil) {
        self.id = id; self.displayName = displayName; self.isOnline = isOnline; self.store = store
        self.explainPath = explainPath
    }
    // Cold inspection only; the provider uses the same configuration as its index.
    public func explain(path: String) -> CoverageExplanation? {
        let path = path.precomposedStringWithCanonicalMapping
        let root = store.rootPath.precomposedStringWithCanonicalMapping
        guard path == root || path.hasPrefix(root == "/" ? "/" : root + "/") else { return nil }
        if let explainPath { return explainPath(path) }
        return store.read { store.containsPath(path) } ? .indexed : nil
    }
}

public struct SearchHit {
    public let sourceIndex: Int, entryID: UInt32, reason: String?
    public init(sourceIndex: Int, entryID: UInt32, reason: String? = nil) {
        self.sourceIndex = sourceIndex; self.entryID = entryID; self.reason = reason
    }
}

/// Source metadata lives on the snapshot, never on individual result rows.
package struct SearchReference: Hashable {
    private let source: UInt32
    package let id: UInt32
    package var sourceIndex: Int { Int(source) }
    package init(sourceIndex: Int, id: UInt32) {
        source = UInt32(sourceIndex); self.id = id
    }
}

/// Only the global ranking needs a new ordering. Each remaining range shares
/// immutable ID storage with its source, including any locally ranked remainder.
public struct SearchHits: RandomAccessCollection {
    private struct Tail {
        let source: Int, start: Int, ids: ArraySlice<UInt32>
    }
    private let ranked: [SearchReference]
    private let tails: [Tail]
    public let startIndex = 0
    public let endIndex: Int

    fileprivate init(ranked: [SearchReference], results: [SearchResult], consumed: [Int], includeTails: Bool) {
        self.ranked = ranked
        var tails = [Tail](), count = ranked.count
        if includeTails {
            for i in results.indices where consumed[i] < results[i].items.count {
                let ids = results[i].items[consumed[i]...]
                tails.append(Tail(source: i, start: count, ids: ids))
                count += ids.count
            }
        }
        self.tails = tails; endIndex = count
    }

    package func reference(at position: Int) -> SearchReference {
        if position < ranked.count { return ranked[position] }
        precondition(position < endIndex)
        // Find the last range starting at or before this row. Empty sources
        // have no range, so even a large catalog needs only one lookup per disk.
        var low = 0, high = tails.count
        while low + 1 < high {
            let mid = (low + high) / 2
            if tails[mid].start <= position { low = mid } else { high = mid }
        }
        let tail = tails[low]
        return SearchReference(sourceIndex: tail.source, id: tail.ids[tail.ids.startIndex + position - tail.start])
    }

    public subscript(position: Int) -> SearchHit {
        let ref = reference(at: position)
        return SearchHit(sourceIndex: ref.sourceIndex, entryID: ref.id)
    }

    package func index(of ref: SearchReference) -> Int? {
        if let i = ranked.firstIndex(of: ref) { return i }
        guard let tail = tails.first(where: { $0.source == ref.sourceIndex }),
              let i = tail.ids.firstIndex(of: ref.id) else { return nil }
        return tail.start + (i - tail.ids.startIndex)
    }
}

public final class MultiSearchResult {
    public let sources: [SearchSource], results: [SearchResult], items: SearchHits
    public let total: Int, sortedCount: Int, elapsedMs: Double, query: Query, createdAt: Date
    internal init(sources: [SearchSource], results: [SearchResult], items: SearchHits, sortedCount: Int, elapsedMs: Double, query: Query) {
        self.sources = sources; self.results = results; self.items = items
        self.total = items.count; self.sortedCount = sortedCount
        self.elapsedMs = elapsedMs; self.query = query; createdAt = Date()
    }
}

public enum MultiSearcher {
    public static func search(_ query: Query, options: SearchOptions = SearchOptions(), in sources: [SearchSource], previous: MultiSearchResult? = nil, caches: [String: SearchCache] = [:], isCancelled: () -> Bool = { false }) -> MultiSearchResult? {
        let began = CFAbsoluteTimeGetCurrent()
        if isCancelled() { return nil }
        let slots = UnsafeMutablePointer<SearchResult?>.allocate(capacity: max(1, sources.count))
        slots.initialize(repeating: nil, count: max(1, sources.count))
        defer { slots.deinitialize(count: max(1, sources.count)); slots.deallocate() }
        func searchSource(_ i: Int) {
            let source = sources[i]
            if isCancelled() { return }
            if let cached = caches[source.id]?.lookup(query: query, options: options, store: source.store) { slots[i] = cached; return }
            let old = previous.flatMap { result -> SearchResult? in
                guard let position = result.sources.firstIndex(where: { $0.id == source.id && $0.store === source.store }) else { return nil }
                return result.results[position]
            }
            slots[i] = Searcher.search(query, options: options, in: source.store, previous: old, isCancelled: isCancelled)
            if let result = slots[i] { caches[source.id]?.insert(result) }
        }
        // Each source already parallelizes its chunks. Nested parallelism multiplies
        // both the worker count and scratch buffers across connected/offline disks.
        for i in sources.indices { searchSource(i) }
        if isCancelled() || sources.indices.contains(where: { slots[$0] == nil }) { return nil }
        let results = sources.indices.map { slots[$0]! }
        // Lock once per source for the merge; no names or paths are materialized.
        let stores = sources.map(\.store)
        func mergeLocked(_ i: Int) -> MultiSearchResult? {
            if i < stores.count { return stores[i].read { mergeLocked(i + 1) } }
            guard !isCancelled(), results.indices.allSatisfy({ results[$0].storeVersion == stores[$0].version }) else { return nil }
            let total = results.reduce(0) { $0 + $1.total }
            let limit = query.isEmpty ? min(200, total) : (total > 200_000 ? min(5000, total) : total)
            struct Head { var source: Int, position: Int }
            func better(_ a: Head, _ b: Head) -> Bool {
                let x = results[a.source].items[a.position], y = results[b.source].items[b.position]
                let lhs = stores[a.source], rhs = stores[b.source]
                switch query.isEmpty ? SortKey.modified : options.sort {
                case .relevance:
                    let xs = results[a.source].scores[a.position], ys = results[b.source].scores[b.position]
                    if xs != ys { return xs > ys }
                case .name:
                    let xn = lhs.nameBytes(x), yn = rhs.nameBytes(y)
                    let cmp = pinfind_name_compare(xn.baseAddress, xn.count, yn.baseAddress, yn.count)
                    if cmp != 0 { return options.ascending ? cmp < 0 : cmp > 0 }
                case .modified:
                    let xs = lhs.mtime[Int(x)], ys = rhs.mtime[Int(y)]
                    if xs != ys { return !query.isEmpty && options.ascending ? xs < ys : xs > ys }
                case .size:
                    let xs = lhs.size(x), ys = rhs.size(y)
                    if xs != ys { return options.ascending ? xs < ys : xs > ys }
                }
                return a.source == b.source ? x < y : a.source < b.source
            }
            var heap: [Head] = [], ranked: [SearchReference] = []
            ranked.reserveCapacity(limit)
            for source in results.indices where results[source].sortedCount > 0 {
                heap.append(Head(source: source, position: 0))
                var child = heap.count - 1
                while child > 0 {
                    let parent = (child - 1) / 2
                    if !better(heap[child], heap[parent]) { break }
                    heap.swapAt(child, parent); child = parent
                }
            }
            var consumed = [Int](repeating: 0, count: results.count)
            while !heap.isEmpty && ranked.count < limit {
                if ranked.count & 4095 == 0 && isCancelled() { return nil }
                let head = heap[0], next = head.position + 1
                ranked.append(SearchReference(sourceIndex: head.source, id: results[head.source].items[head.position]))
                consumed[head.source] = next
                if next < results[head.source].sortedCount { heap[0] = Head(source: head.source, position: next) }
                else { heap.swapAt(0, heap.count - 1); heap.removeLast() }
                var parent = 0
                while parent * 2 + 1 < heap.count {
                    var child = parent * 2 + 1
                    if child + 1 < heap.count && better(heap[child + 1], heap[child]) { child += 1 }
                    if !better(heap[child], heap[parent]) { break }
                    heap.swapAt(child, parent); parent = child
                }
            }
            let items = SearchHits(ranked: ranked, results: results, consumed: consumed, includeTails: !query.isEmpty)
            guard !isCancelled() else { return nil }
            return MultiSearchResult(sources: sources, results: results, items: items, sortedCount: ranked.count,
                                     elapsedMs: (CFAbsoluteTimeGetCurrent() - began) * 1000, query: query)
        }
        return mergeLocked(0)
    }
}
