import PinfindCore
import Foundation
import CPinfind

/// A submitted query snapshot. Relevance results share the filename arrays and
/// store only additional content matches. Other sorts and filters can replace
/// that ordering with an explicit list of compact references.
final class SearchPresentation {
    // Refresh checks run on the main thread. Beyond this many rows, fall back
    // to refreshing the visible cells instead of resolving every decoration.
    private static let comparisonLimit = 5_000
    let single: SearchResult?
    let multiple: MultiSearchResult?
    let sources: [SearchSource]
    private var filenameCount: Int
    private var supplementedRows: [SearchReference]?
    private(set) var sortedCount: Int
    private var details: [String: [UInt32: SupplementaryHit]] = [:]
    var refinementChecked: Int?
    var refinementLimited = false
    var refinementTotal = 0
    var refinementUnknown = 0
    var refinementRunning = false
    var refinementPaused = false
    private(set) var refinementOrigin: SearchPresentation?
    private(set) var refinementFilter: AssetRefinement?
    private var refinementOrder: [Int]?
    private var refinementAccepted: [Int] = []
    private var promotions: Promotions?
    let createdAt: Date
    init(_ result: SearchResult) {
        single = result; multiple = nil; createdAt = result.createdAt
        sources = [SearchSource(id: "startup", displayName: "", isOnline: true, store: result.store)]
        filenameCount = result.items.count; sortedCount = result.sortedCount
    }
    init(_ result: MultiSearchResult) {
        single = nil; multiple = result; createdAt = result.createdAt; sources = result.sources
        filenameCount = result.items.count; sortedCount = result.sortedCount
    }
    var query: Query { single?.query ?? multiple!.query }
    var total: Int { supplementedRows == nil ? (single?.total ?? multiple!.total) - excludedCount : count }
    var elapsedMs: Double { single?.elapsedMs ?? multiple!.elapsedMs }
    private var excludedCount: Int { promotions?.excluded.count ?? 0 }
    var count: Int { filenameCount + (supplementedRows?.count ?? 0) - excludedCount }
    var store: IndexStore { single?.store ?? multiple!.sources[0].store }
    private func reference(at position: Int) -> SearchReference {
        let index = promotions?.originalIndex(position) ?? position
        if index >= filenameCount { return supplementedRows![index - filenameCount] }
        if let single { return SearchReference(sourceIndex: 0, id: single.items[index]) }
        return multiple!.items.reference(at: index)
    }
    func row(_ index: Int) -> (source: SearchSource, id: UInt32)? {
        guard index >= 0, index < count else { return nil }
        let ref = reference(at: index)
        return (sources[ref.sourceIndex], ref.id)
    }
    func detail(at index: Int) -> SupplementaryHit? {
        guard let row = row(index) else { return nil }; return details[row.source.id]?[row.id]
    }
    func supplement(_ hits: [SupplementaryHit], options: SearchOptions, only: Bool = false) -> SearchPresentation {
        supplement(hits, options: options, only: only, cancelled: { false })!
    }
    func supplement(_ hits: [SupplementaryHit], options: SearchOptions, only: Bool = false,
                    cancelled: () -> Bool) -> SearchPresentation? {
        let captured = sources
        // The filename buffers belong to this immutable query. Scan them before
        // taking store locks so writers can keep applying filesystem events.
        var pending = [Int: Set<UInt32>]()
        for hit in hits {
            guard let i = captured.firstIndex(where: { $0.id == hit.sourceID }) else { continue }
            pending[i, default: []].insert(hit.entryID)
        }
        if !only {
            if filenameCount > 0, query.isEmpty, let multiple {
                // Only the global top 200 recent rows are actually displayed.
                for hit in multiple.items { pending[hit.sourceIndex]?.remove(hit.entryID) }
            } else if filenameCount > 0 {
                for i in Array(pending.keys) {
                    let ids = single?.items ?? multiple!.results[i].items
                    var candidates = pending.removeValue(forKey: i)!
                    guard Self.removeMatches(in: ids, from: &candidates, cancelled: cancelled) else { return nil }
                    pending[i] = candidates
                }
            }
            if let supplementedRows {
                for (i, ref) in supplementedRows.enumerated() {
                    if i & 4095 == 0 && cancelled() { return nil }
                    pending[ref.sourceIndex]?.remove(ref.id)
                }
            }
        }
        func mergeLocked(_ position: Int) -> SearchPresentation? {
            if cancelled() { return nil }
            if position < captured.count { return captured[position].store.read { mergeLocked(position + 1) } }
            let result = single.map(SearchPresentation.init) ?? SearchPresentation(multiple!)
            for hit in hits {
                guard let i = captured.firstIndex(where: { $0.id == hit.sourceID }) else { continue }
                let store = captured[i].store
                guard Int(hit.entryID) < store.count, store.isLive(hit.entryID) else {
                    pending[i]?.remove(hit.entryID); continue
                }
                result.details[hit.sourceID, default: [:]][hit.entryID] = hit
            }
            var extra = [SearchReference]()
            for (i, ids) in pending {
                for id in ids { extra.append(SearchReference(sourceIndex: i, id: id)) }
            }
            func better(_ a: SearchReference, _ b: SearchReference) -> Bool {
                let lhs = captured[a.sourceIndex], rhs = captured[b.sourceIndex]
                switch options.sort {
                case .name:
                    let x = lhs.store.nameBytes(a.id), y = rhs.store.nameBytes(b.id)
                    let cmp = pinfind_name_compare(x.baseAddress, x.count, y.baseAddress, y.count)
                    if cmp != 0 { return options.ascending ? cmp < 0 : cmp > 0 }
                case .size:
                    let x = lhs.store.size(a.id), y = rhs.store.size(b.id)
                    if x != y { return options.ascending ? x < y : x > y }
                case .modified, .relevance:
                    if options.sort == .relevance {
                        let x = result.details[lhs.id]?[a.id]?.semanticScore
                        let y = result.details[rhs.id]?[b.id]?.semanticScore
                        if x == nil && y != nil { return true }
                        if x != nil && y == nil { return false }
                        if let x, let y, x != y { return x > y }
                        if x == nil && y == nil {
                            let lx = result.details[lhs.id]?[a.id]?.lexicalScore ?? 0
                            let ly = result.details[rhs.id]?[b.id]?.lexicalScore ?? 0
                            if lx != ly { return lx > ly }
                        }
                    }
                    let x = lhs.store.mtime[Int(a.id)], y = rhs.store.mtime[Int(b.id)]
                    if x != y { return options.sort != .relevance && options.ascending ? x < y : x > y }
                }
                return a.sourceIndex == b.sourceIndex ? a.id < b.id : a.sourceIndex < b.sourceIndex
            }
            if !only && options.sort == .relevance {
                extra.sort(by: better)
                result.filenameCount = filenameCount; result.promotions = promotions
                result.supplementedRows = supplementedRows.map { $0 + extra } ?? extra
                result.sortedCount = sortedCount < count ? sortedCount : result.count
            } else {
                result.filenameCount = 0
                if !only {
                    extra.reserveCapacity(count + extra.count)
                    for i in 0..<count {
                        if i & 4095 == 0 && cancelled() { return nil }
                        extra.append(reference(at: i))
                    }
                }
                var comparisons = 0
                do {
                    try extra.sort { a, b in
                        comparisons += 1
                        if comparisons & 4095 == 0 && cancelled() { throw CancellationError() }
                        return better(a, b)
                    }
                } catch { return nil }
                result.supplementedRows = extra; result.sortedCount = extra.count
            }
            return result
        }
        return mergeLocked(0)
    }
    private static func removeMatches(in ids: [UInt32], from candidates: inout Set<UInt32>, cancelled: () -> Bool) -> Bool {
        // Avoid setting up a table for one match or a short filename buffer.
        if ids.count <= 4096 && candidates.count <= 8 {
            candidates = candidates.filter { !ids.contains($0) }
            return true
        }
        let single = candidates.count == 1 ? candidates.first : nil
        // Multiple hits scan long buffers once. Bucket collisions still require
        // exact set membership, even for IDs sharing all their low bits.
        var buckets = [UInt8](repeating: 0, count: single == nil ? 8192 : 0)
        if single == nil { for id in candidates { buckets[Int(id & 8191)] = 1 } }
        for start in stride(from: 0, to: ids.count, by: 4096) {
            if cancelled() { return false }
            let chunk = ids[start..<min(start + 4096, ids.count)]
            if let single {
                if chunk.contains(single) { candidates.remove(single); break }
            } else {
                for id in chunk where buckets[Int(id & 8191)] != 0 { candidates.remove(id) }
            }
            if candidates.isEmpty { break }
        }
        return true
    }
    /// Bounded work per interaction; resume holds the exact original result snapshot.
    /// Slow ImageIO calls stay on a shared four-worker pool, never the UI/search queue.
    func refined(_ filter: AssetRefinement, reader: AssetMetadataReader, cancelled: () -> Bool,
                 progress: ((SearchPresentation) -> Void)? = nil, budget: TimeInterval = .infinity,
                 resume: SearchPresentation? = nil, continuous: Bool = false,
                 inspect: ((String, Date) -> AssetMetadata?)? = nil) -> SearchPresentation? {
        guard filter.active else { return self }
        let previous = resume?.refinementOrigin === self && resume?.refinementFilter == filter ? resume : nil
        var accepted = previous?.refinementAccepted ?? [], checked = previous?.refinementChecked ?? 0
        var unknown = previous?.refinementUnknown ?? 0, lastUpdate = ProcessInfo.processInfo.systemUptime
        var deadline = lastUpdate + max(0, budget), completed = checked, stalls = 0
        let order: [Int]?
        if let previous { order = previous.refinementOrder }
        else if filter.hasCaptureFilter {
            let paths = reader.captureCandidates(filter.captured, month: filter.captureMonth)
            var candidates: [String: Set<UInt32>] = [:]
            for source in sources {
                source.store.read {
                    guard source.store.hashReady else { return }
                    candidates[source.id] = Set(paths.compactMap { source.store.resolve(path: $0) })
                }
            }
            if candidates.values.contains(where: { !$0.isEmpty }) {
                var first: [Int] = [], rest: [Int] = []
                for i in 0..<count {
                    if i % 256 == 0 && cancelled() { return nil }
                    if let hit = row(i), candidates[hit.source.id]?.contains(hit.id) == true { first.append(i) }
                    else { rest.append(i) }
                }
                order = first + rest
            } else { order = nil }
        } else { order = nil }
        func snapshot(running: Bool) -> SearchPresentation {
            let result = single.map(SearchPresentation.init) ?? SearchPresentation(multiple!)
            let positions = accepted.sorted()
            result.filenameCount = 0; result.details = details
            result.supplementedRows = positions.map { reference(at: $0) }
            result.sortedCount = positions.firstIndex { $0 >= sortedCount } ?? positions.count
            result.refinementChecked = checked
            result.refinementOrder = order; result.refinementAccepted = accepted
            result.refinementTotal = count; result.refinementUnknown = unknown
            result.refinementLimited = checked < count || count < total || unknown > 0
            result.refinementRunning = running && checked < count
            result.refinementPaused = !running && checked < count
            result.refinementOrigin = self; result.refinementFilter = filter
            return result
        }
        // A slice boundary publishes progress without discarding work. Out-of-order
        // completions count toward liveness, but only a contiguous prefix is shown.
        func extendBudget(finished: Int) -> Bool {
            guard continuous, budget > 0, !cancelled() else { return false }
            stalls = completed == finished ? stalls + 1 : 0
            guard stalls < 3 else { return false }
            completed = finished
            progress?(snapshot(running: true))
            lastUpdate = ProcessInfo.processInfo.systemUptime
            deadline = lastUpdate + budget
            return !cancelled()
        }
        guard !cancelled() else { return nil }
        if checked < count { progress?(snapshot(running: true)) }
        scan: while checked < count {
            guard !cancelled() else { return nil }
            if ProcessInfo.processInfo.systemUptime >= deadline && !extendBudget(finished: checked) { break }
            let end = min(count, checked + 32), start = checked
            let batch = MetadataRefinementBatch()
            for i in start..<end {
                guard let hit = row(order?[i] ?? i) else { batch.set(i, .skipped); continue }
                let file: (String, Date)? = hit.source.store.read {
                    let store = hit.source.store
                    guard Int(hit.id) < store.count, store.isLive(hit.id) else { return nil }
                    if filter.needsMedia && store.kind[Int(hit.id)] != 4 && store.kind[Int(hit.id)] != 5 { return nil }
                    return (store.path(hit.id), store.modified(hit.id))
                }
                guard let file else { batch.set(i, .skipped); continue }
                batch.add(i) {
                    let info: AssetMetadata?
                    if let inspect { info = inspect(file.0, file.1) }
                    else { info = hit.source.isOnline ? reader.read(path: file.0, modified: file.1, media: filter.needsMedia) : reader.offline(path: file.0, modified: file.1, media: filter.needsMedia) }
                    guard let info, filter.hasRequiredMetadata(info) else { return .unknown }
                    return filter.matches(info) ? .matched : .skipped
                }
            }
            while checked < end {
                while !batch.finished && ProcessInfo.processInfo.systemUptime < deadline && !cancelled() { batch.wait() }
                guard !cancelled() else { batch.cancelPending(); return nil }
                while checked < end, let outcome = batch.get(checked) {
                    if outcome == .matched { accepted.append(order?[checked] ?? checked) }
                    if outcome == .unknown { unknown += 1 }
                    checked += 1
                }
                if checked < end && !extendBudget(finished: start + batch.completedCount) {
                    batch.cancelPending(); break scan
                }
            }
            let now = ProcessInfo.processInfo.systemUptime
            if checked < count && now < deadline && now - lastUpdate > 0.35 {
                progress?(snapshot(running: true)); lastUpdate = now
            }
        }
        guard !cancelled() else { return nil }; return snapshot(running: false)
    }
    /// Continue productive slices automatically. Only repeatedly stalled I/O pauses;
    /// user edits cancel within a polling interval, and late callbacks cannot publish.
    func refineContinuously(_ filter: AssetRefinement, reader: AssetMetadataReader, cancelled: () -> Bool,
                            progress: ((SearchPresentation) -> Void)? = nil, budget: TimeInterval = 4,
                            resume: SearchPresentation? = nil,
                            inspect: ((String, Date) -> AssetMetadata?)? = nil) -> SearchPresentation? {
        refined(filter, reader: reader, cancelled: cancelled, progress: progress,
                budget: budget, resume: resume, continuous: true, inspect: inspect)
    }
    /// Only remember moved or hidden rows. A removed original position at offset i
    /// leaves a gap after `position - i` unpromoted rows.
    private struct Promotions: Equatable {
        let front: [Int], excluded: [Int], removed: [Int]
        init(_ front: [Int], excluded: [Int] = []) {
            self.front = front; self.excluded = excluded
            removed = (front + excluded).sorted()
        }

        func originalIndex(_ displayed: Int) -> Int {
            if displayed < front.count { return front[displayed] }
            let offset = displayed - front.count
            var lo = 0, hi = removed.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if removed[mid] - mid <= offset { lo = mid + 1 } else { hi = mid }
            }
            return offset + lo
        }

        func displayedIndex(_ original: Int) -> Int? {
            if excluded.contains(original) { return nil }
            if let index = front.firstIndex(of: original) { return index }
            return original + front.count - removed.prefix(while: { $0 < original }).count
        }
    }

    /// Hide only bundles already offered above the file list. Keep the original
    /// buffers intact for cached searches, query narrowing and content merges.
    func excludingApplications(at paths: Set<String>) -> SearchPresentation {
        guard !paths.isEmpty, count > 0 else { return self }
        var hidden = [Int]()
        for (i, source) in sources.enumerated() where source.isOnline {
            let store = source.store
            let ids: [UInt32] = store.read {
                if store.hashReady { return paths.compactMap { store.resolve(path: $0) } }
                // Before the path hash is ready, inspect only matching bundles.
                let candidates = single?.items ?? multiple!.results[i].items
                return candidates.filter { id in
                    Int(id) < store.count && store.kind[Int(id)] == 2 && store.isLive(id) && paths.contains(store.path(id))
                }
            }
            for id in Set(ids) {
                if let row = index(of: SearchReference(sourceIndex: i, id: id)) { hidden.append(row) }
            }
        }
        guard !hidden.isEmpty else { return self }
        let excluded = hidden.map { promotions?.originalIndex($0) ?? $0 } + (promotions?.excluded ?? [])
        let front = promotions?.front.filter { !excluded.contains($0) } ?? []
        let result = reordered(Promotions(front, excluded: excluded.sorted()))
        result.sortedCount -= hidden.filter { $0 < sortedCount }.count
        return result
    }

    func ranked(_ scores: [String: Int], options: SearchOptions) -> SearchPresentation {
        guard options.sort == .relevance, !scores.isEmpty else { return self }
        var weighted: [SearchReference: Int] = [:]
        for (i, source) in sources.enumerated() {
            let prefix = "file:" + source.id + "|"
            source.store.read {
                guard source.store.hashReady else { return }
                for (target, score) in scores where target.hasPrefix(prefix) {
                    if let id = source.store.resolve(path: String(target.dropFirst(prefix.count))) {
                        weighted[SearchReference(sourceIndex: i, id: id)] = score
                    }
                }
            }
        }
        guard !weighted.isEmpty else { return self }
        var promoted = [(Int, Int)]()
        if weighted.count <= 8 {
            for (ref, score) in weighted {
                if let i = index(of: ref) { promoted.append((i, score)) }
            }
        } else {
            for i in 0..<count {
                if let score = weighted[reference(at: i)] { promoted.append((i, score)) }
            }
        }
        guard !promoted.isEmpty else { return self }
        promoted.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
        var front = promoted.map { promotions?.originalIndex($0.0) ?? $0.0 }
        if let promotions {
            let selected = Set(front)
            front.append(contentsOf: promotions.front.filter { !selected.contains($0) })
        }
        return reordered(Promotions(front, excluded: promotions?.excluded ?? []))
    }
    private func reordered(_ order: Promotions) -> SearchPresentation {
        let result = single.map(SearchPresentation.init) ?? SearchPresentation(multiple!)
        result.details = details; result.supplementedRows = supplementedRows
        result.filenameCount = filenameCount; result.sortedCount = sortedCount
        result.promotions = order
        result.refinementChecked = refinementChecked; result.refinementLimited = refinementLimited
        result.refinementTotal = refinementTotal; result.refinementUnknown = refinementUnknown
        result.refinementRunning = refinementRunning; result.refinementPaused = refinementPaused
        result.refinementOrigin = refinementOrigin; result.refinementFilter = refinementFilter
        result.refinementOrder = refinementOrder; result.refinementAccepted = refinementAccepted
        return result
    }
    var hasSupplements: Bool { supplementedRows != nil }
    var hasContentHits: Bool { !details.isEmpty }
    func withoutSupplements() -> SearchPresentation { single.map(SearchPresentation.init) ?? SearchPresentation(multiple!) }
    func index(sourceID: String, store: IndexStore?, id: UInt32, path: String) -> Int? {
        guard let sourceIndex = sources.firstIndex(where: { $0.id == sourceID }) else { return nil }
        let source = sources[sourceIndex]
        let resolved: UInt32? = source.store === store ? id : source.store.read { source.store.hashReady ? source.store.resolve(path: path) : nil }
        guard let resolved else { return nil }
        return index(of: SearchReference(sourceIndex: sourceIndex, id: resolved))
    }
    /// Look up a whole selection in one pass, including promoted and supplemental rows.
    func remappedRows(_ rows: IndexSet, from previous: SearchPresentation) -> [Int: Int] {
        var pending = [SearchReference: Int]()
        for oldRow in rows {
            guard let old = previous.row(oldRow),
                  let sourceIndex = sources.firstIndex(where: { $0.id == old.source.id }) else { continue }
            let store = sources[sourceIndex].store
            var id = old.id
            if store === old.source.store {
                guard store.read({ Int(id) < store.count && store.isLive(id) }) else { continue }
            } else {
                // Entry IDs are local to a catalog. Resolve by path across rebuilds.
                let prior = old.source.store
                let path = prior.read { Int(old.id) < prior.count && prior.isLive(old.id) ? prior.path(old.id) : nil }
                guard let path, let resolved = store.read({ store.hashReady ? store.resolve(path: path) : nil }) else { continue }
                id = resolved
            }
            pending[SearchReference(sourceIndex: sourceIndex, id: id)] = oldRow
        }
        var mapped = [Int: Int]()
        for row in 0..<count {
            if pending.isEmpty { break }
            if let old = pending.removeValue(forKey: reference(at: row)) { mapped[old] = row }
        }
        return mapped
    }
    private func index(of ref: SearchReference) -> Int? {
        let original: Int?
        if let offset = supplementedRows?.firstIndex(of: ref) { original = filenameCount + offset }
        else if filenameCount == 0 { return nil }
        else if let single { original = single.items.firstIndex(of: ref.id) }
        else { original = multiple!.items.index(of: ref) }
        guard let original else { return nil }
        if let promotions { return promotions.displayedIndex(original) }
        return original
    }
    func sameRows(as other: SearchPresentation) -> Bool {
        if self === other { return true }
        guard count == other.count else { return false }
        // A cache hit can produce a new merge over the same immutable results.
        // A detail-only refresh then needs to compare just the appended rows.
        if filenameCount == other.filenameCount, promotions == other.promotions,
           sources.count == other.sources.count,
           zip(sources, other.sources).allSatisfy({ $0.id == $1.id && $0.store === $1.store }),
           (supplementedRows?.count ?? 0) <= Self.comparisonLimit,
           (supplementedRows ?? []) == (other.supplementedRows ?? []) {
            if filenameCount == 0 { return true }
            if let single, single === other.single { return true }
            if let multiple, let rhs = other.multiple,
               multiple === rhs || zip(multiple.results, rhs.results).allSatisfy({ $0 === $1 }) { return true }
        }
        // This is a main-thread reload optimization. Prefer a viewport-preserving
        // reload when proving equality would walk a large unrelated snapshot.
        guard count <= Self.comparisonLimit else { return false }
        for i in 0..<count {
            guard let a = row(i), let b = other.row(i), a.source.id == b.source.id, a.source.store === b.source.store, a.id == b.id else { return false }
        }
        return true
    }
    func sameMetadata(as other: SearchPresentation) -> Bool {
        if self === other { return true }
        guard details.count == other.details.count,
              details.values.reduce(0, { $0 + $1.count }) <= Self.comparisonLimit else { return false }
        for (source, hits) in details {
            guard let rhs = other.details[source], hits.count == rhs.count else { return false }
            for (id, hit) in hits {
                guard let otherHit = rhs[id], hit.samePresentation(as: otherHit) else { return false }
            }
        }
        let a = sources, b = other.sources
        guard a.count == b.count else { return false }
        let versions = single.map { [$0.storeVersion] } ?? multiple!.results.map(\.storeVersion)
        let rhs = other.single.map { [$0.storeVersion] } ?? other.multiple!.results.map(\.storeVersion)
        return zip(a, b).allSatisfy { $0.id == $1.id && $0.store === $1.store && $0.isOnline == $1.isOnline && $0.displayName == $1.displayName } && versions == rhs
    }
    func hasSameSources(as current: [SearchSource]) -> Bool {
        let captured = sources
        return captured.count == current.count && zip(captured, current).allSatisfy {
            $0.id == $1.id && $0.store === $1.store && $0.isOnline == $1.isOnline && $0.displayName == $1.displayName
        }
    }
    func isCurrent(_ current: [SearchSource]) -> Bool {
        let captured = sources
        guard captured.count == current.count else { return false }
        let versions = single.map { [$0.storeVersion] } ?? multiple!.results.map(\.storeVersion)
        return captured.indices.allSatisfy { i in
            captured[i].id == current[i].id && captured[i].store === current[i].store && captured[i].isOnline == current[i].isOnline && captured[i].displayName == current[i].displayName && current[i].store.read { current[i].store.version == versions[i] }
        }
    }
}

private final class MetadataRefinementBatch {
    enum Outcome { case matched, skipped, unknown }
    private static let queue: OperationQueue = {
        let queue = OperationQueue(); queue.name = "io.github.kains2866.pinfind.metadata.read"
        queue.maxConcurrentOperationCount = 4; queue.qualityOfService = .utility
        return queue
    }()
    private let lock = NSLock(), group = DispatchGroup()
    private var outcomes: [Int: Outcome] = [:]
    private var operations: [Operation] = []
    func set(_ index: Int, _ outcome: Outcome) { lock.lock(); outcomes[index] = outcome; lock.unlock() }
    func get(_ index: Int) -> Outcome? { lock.lock(); defer { lock.unlock() }; return outcomes[index] }
    var completedCount: Int { lock.lock(); defer { lock.unlock() }; return outcomes.count }
    func add(_ index: Int, read: @escaping () -> Outcome) {
        group.enter()
        let operation = BlockOperation { [weak self] in
            autoreleasepool { let outcome = read(); self?.set(index, outcome) }
        }
        operation.completionBlock = { [group] in group.leave() }
        operations.append(operation); Self.queue.addOperation(operation)
    }
    var finished: Bool { group.wait(timeout: .now()) == .success }
    func wait() { _ = group.wait(timeout: .now() + 0.02) }
    func cancelPending() { operations.filter { !$0.isExecuting && !$0.isFinished }.forEach { $0.cancel() } }
}
