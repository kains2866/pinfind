import Foundation
import PinfindCore

struct LauncherApplication: Equatable {
    let path: String, name: String, bundleID: String
    let browser: String?
    let modified: Int64
    let title: String
    let bundleFilename: String
    let searchNames: [String]
    private let literalNameCount: Int
    private let searchWords: [String]
    init(path: String, name: String, bundleID: String, aliases: [String] = [], browser: String? = nil, modified: Int64 = 0) {
        self.path = path; self.name = name; self.bundleID = bundleID
        self.browser = browser; self.modified = modified
        title = browser.map { name + " · " + $0 } ?? name
        let url = URL(fileURLWithPath: path)
        bundleFilename = Self.normalize(url.lastPathComponent)
        let names = [name, url.deletingPathExtension().lastPathComponent] + aliases
        let literals = Set(names.map(Self.normalize))
        var pinyin = Set<String>()
        for name in names {
            if name.unicodeScalars.contains(where: { (0x3400...0x9fff).contains($0.value) }),
               let latin = name.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) {
                pinyin.insert(Self.normalize(latin.replacingOccurrences(of: " ", with: "")))
                pinyin.insert(Self.normalize(latin.split(separator: " ").compactMap(\.first).map(String.init).joined()))
            }
        }
        literalNameCount = literals.count
        searchNames = literals.sorted() + pinyin.subtracting(literals).sorted()
        searchWords = Set(literals.filter { $0.contains(" ") }.flatMap { $0.split(separator: " ").map(String.init) }).sorted()
    }
    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    func score(_ query: String, pinyin: Bool, allowSingleLetterSubstring: Bool = false) -> Int? {
        var best = Int.max
        let substring = allowSingleLetterSubstring || query.utf8.count >= 2
        for name in searchNames.prefix(pinyin ? searchNames.count : literalNameCount) {
            if name == query { return 0 }
            if name.hasPrefix(query) { best = min(best, 10) }
            else if substring && name.contains(query) { best = min(best, 30) }
        }
        if best > 20 && searchWords.contains(where: { $0.hasPrefix(query) }) { best = 20 }
        return best == Int.max ? nil : best
    }
}

/// A small, in-memory view of the launcher's bundles. Reuse normal result rows,
/// path actions and sorting without requiring a finished disk scan.
struct ApplicationIndex {
    let store: IndexStore
    let byPath: [String: LauncherApplication]
    private let byID: [UInt32: LauncherApplication]

    init(_ apps: [LauncherApplication]) {
        let scan = ScanOutput(buffers: [ScanBuffer()], count: 1, homeIndex: .max, elapsed: 0, finishedAt: 0)
        let store = IndexStore(scan: scan, config: IndexConfig(rootPath: "/"))
        var byID = [UInt32: LauncherApplication]()
        store.write {
            store.buildHash()
            for app in apps {
                var parent: UInt32 = 0
                for component in app.path.split(separator: "/") {
                    parent = Array(component.utf8).withUnsafeBufferPointer { bytes in
                        store.lookup(parent: parent, name: bytes) ?? store.insert(parent: parent, name: bytes, attrs: EntryAttrs(type: 1, mtime: app.modified))
                    }
                }
                byID[parent] = app
            }
        }
        self.store = store; self.byID = byID
        byPath = Dictionary(apps.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // Only size queries pay for a package walk. Keep the measured sizes on this
    // in-memory catalog, never on the user's disk index or under its read lock.
    private func measureSizes(_ ids: [UInt32], cancelled: () -> Bool) -> Bool {
        let missing = store.read { ids.filter { store.size($0) == 0 } }
        for id in missing {
            guard !cancelled(), let app = byID[id] else { return false }
            guard let bytes = Scanner.packageSize(at: app.path, cancelled: cancelled), bytes > 0 else { continue }
            store.write {
                store.sizeC[Int(id)] = IndexStore.encodeSize(bytes)
                store.version &+= 1
            }
        }
        return !cancelled()
    }

    func search(_ query: Query, options: SearchOptions, cancelled: () -> Bool) -> SearchResult? {
        // Use launcher aliases for ordinary names. Leave explicit file syntax to the file matcher.
        let text = LauncherApplication.normalize(query.raw)
        let listing = text == "*"
        let plain = !query.clauses.isEmpty && query.clauses.allSatisfy { clause in
            guard clause.alternatives.count == 1, let atom = clause.alternatives.first,
                  !atom.negated, case .name(_, false) = atom.matcher else { return false }
            return true
        }
        guard listing || (plain && !text.hasSuffix(".app") && !text.contains("\"")) else {
            let filtersSize = query.clauses.contains { clause in
                clause.alternatives.contains { if case .size = $0.matcher { return true }; return false }
            }
            if options.sort == .size || filtersSize {
                guard measureSizes(Array(byID.keys), cancelled: cancelled) else { return nil }
            }
            return Searcher.search(query, options: options, in: store, isCancelled: cancelled)
        }
        let started = CFAbsoluteTimeGetCurrent()
        let words = text.split(separator: " ").map(String.init)
        var matches = [(id: UInt32, app: LauncherApplication, score: Int)]()
        for (id, app) in byID {
            if cancelled() { return nil }
            if listing { matches.append((id, app, 0)) }
            else if let score = app.score(text, pinyin: options.pinyin, allowSingleLetterSubstring: true) { matches.append((id, app, score)) }
            else if words.count > 1 && words.allSatisfy({ app.score($0, pinyin: options.pinyin, allowSingleLetterSubstring: true) != nil }) { matches.append((id, app, 40)) }
        }
        var sizes = [UInt32: UInt64]()
        if options.sort == .size {
            guard measureSizes(matches.map(\.id), cancelled: cancelled) else { return nil }
            store.read { for match in matches { sizes[match.id] = store.size(match.id) } }
        }
        matches.sort { a, b in
            if options.sort == .relevance, a.score != b.score { return a.score < b.score }
            if options.sort == .modified, a.app.modified != b.app.modified { return options.ascending ? a.app.modified < b.app.modified : a.app.modified > b.app.modified }
            if options.sort == .size, let x = sizes[a.id], let y = sizes[b.id], x != y { return options.ascending ? x < y : x > y }
            let order = a.app.title.localizedStandardCompare(b.app.title)
            if order == .orderedSame { return a.app.path < b.app.path }
            return options.sort == .name && !options.ascending ? order == .orderedDescending : order == .orderedAscending
        }
        return SearchResult(store: store, query: query, options: options, items: matches.map(\.id), total: matches.count, sortedCount: matches.count,
                            elapsedMs: (CFAbsoluteTimeGetCurrent() - started) * 1000, scores: options.sort == .relevance ? matches.map { Int32(100 - $0.score) } : [])
    }
}

/// Main-thread snapshots; discovery and plist/name decoding stay off the typing path.
final class ApplicationCatalog {
    private(set) var applications: [LauncherApplication] = []
    private(set) var index: ApplicationIndex?
    private let queue = DispatchQueue(label: "io.github.kains2866.pinfind.applications", qos: .utility)
    private var refreshing = false
    private var refreshedAt = Date.distantPast
    var onChange: (() -> Void)?
    func replace(_ applications: [LauncherApplication]) { publish(applications, index: ApplicationIndex(applications)) }
    private func publish(_ applications: [LauncherApplication], index: ApplicationIndex) {
        refreshedAt = Date()
        guard self.index == nil || self.applications != applications else { return }
        self.applications = applications; self.index = index; onChange?()
    }
    func refreshIfNeeded() {
        guard !refreshing, Date().timeIntervalSince(refreshedAt) > 30 else { return }
        refreshing = true
        queue.async { [weak self] in
            let applications = Self.discover()
            let index = ApplicationIndex(applications)
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshing = false; self.publish(applications, index: index)
            }
        }
    }
    func matches(_ text: String, limit: Int = 3, pinyin: Bool = true) -> [LauncherApplication] {
        let query = LauncherApplication.normalize(text)
        guard !query.isEmpty, query.count <= 100,
              query.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(.whitespaces).union(CharacterSet(charactersIn: ".-_+&")).contains($0) }) else { return [] }
        let explicitFilename = query.hasSuffix(".app")
        return applications.compactMap { app -> (LauncherApplication, Int)? in
            if explicitFilename { return app.bundleFilename == query ? (app, 0) : nil }
            return app.score(query, pinyin: pinyin).map { (app, $0) }
        }.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            let order = lhs.0.name.localizedStandardCompare(rhs.0.name)
            return order == .orderedSame ? lhs.0.path < rhs.0.path : order == .orderedAscending
        }.prefix(limit).map(\.0)
    }
    static func discover(roots: [URL]? = nil) -> [LauncherApplication] {
        let fm = FileManager.default
        let folders = roots ?? [URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"), URL(fileURLWithPath: "/System/Applications"), URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications")]
        var paths = Set<String>(), found: [LauncherApplication] = []
        func inspect(_ url: URL) {
            let canonical = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard paths.insert(canonical).inserted,
                  let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  (info["CFBundlePackageType"] as? String) == "APPL",
                  !isTrue(info["LSBackgroundOnly"]),
                  let executable = info["CFBundleExecutable"] as? String,
                  fm.isExecutableFile(atPath: url.appendingPathComponent("Contents/MacOS/" + executable).path) else { return }
            let bundleID = info["CFBundleIdentifier"] as? String ?? url.path
            let values = try? url.resourceValues(forKeys: [.localizedNameKey, .contentModificationDateKey])
            let name = values?.localizedName ?? url.deletingPathExtension().lastPathComponent
            var browser: String?
            if info["CrAppModeShortcutID"] != nil {
                switch info["CrBundleIdentifier"] as? String {
                case "com.citrolabs.ego.lite": browser = "Ego"
                case "com.google.Chrome": browser = "Chrome"
                default:
                    let folder = url.deletingLastPathComponent().deletingPathExtension().lastPathComponent
                    if folder.hasSuffix(" Apps"), folder.count > 5 { browser = String(folder.dropLast(5)) }
                }
            }
            var aliases = [info["CFBundleDisplayName"] as? String, info["CFBundleName"] as? String].compactMap { $0 }
            // Include both English and Chinese display names independently of the current OS language.
            for locale in ["en", "zh_CN", "zh-Hans", "zh_TW", "zh-Hant"] {
                let file = url.appendingPathComponent("Contents/Resources/" + locale + ".lproj/InfoPlist.strings")
                if let data = try? Data(contentsOf: file), let names = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                    aliases += [names["CFBundleDisplayName"] as? String, names["CFBundleName"] as? String].compactMap { $0 }
                }
            }
            let tableURL = url.appendingPathComponent("Contents/Resources/InfoPlist.loctable")
            if let data = try? Data(contentsOf: tableURL), let table = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                for locale in ["en", "en_US", "zh_CN", "zh-Hans", "zh_TW", "zh-Hant"] {
                    if let names = table[locale] as? [String: Any] {
                        aliases += [names["CFBundleDisplayName"] as? String, names["CFBundleName"] as? String].compactMap { $0 }
                    }
                }
            }
            found.append(.init(path: url.path, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, bundleID: bundleID, aliases: aliases,
                               browser: browser, modified: Int64(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)))
        }
        for root in folders {
            // Some system app links (including Safari) are hidden from recursive enumeration.
            for url in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where url.pathExtension.lowercased() == "app" && !url.lastPathComponent.hasPrefix(".") { inspect(url) }
            guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            while let url = enumerator.nextObject() as? URL {
                if url.pathExtension.lowercased() == "app" { inspect(url); enumerator.skipDescendants() }
                else if enumerator.level >= 3 { enumerator.skipDescendants() }
            }
        }
        if roots == nil { inspect(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")) }
        return found.sorted { $0.path < $1.path }
    }
    private static func isTrue(_ value: Any?) -> Bool {
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String { return ["1", "true", "yes"].contains(text.lowercased()) }
        return false
    }
}
