import Combine
import Foundation
import PinfindCore

struct SavedSearch: Codable, Equatable {
    var query: String
    var mode: SearchMode = .combined
    var folder: String?
    // Only folder browsing has a depth toggle. Legacy and ordinary scopes search recursively.
    var includeSubfolders: Bool?
    var installedApplications: Bool?
    var conversations: Bool?
    var kind: UInt8?
    var sort = "relevance"
    var ascending = false
    var assetFilter: AssetFilter?
    var finderTag: String?
    var minWidth: Int?
    var minHeight: Int?
    var captured: DateInterval?
    var captureMonth: Int?
    var options: SearchOptions {
        let key: SortKey = sort == "name" ? .name : sort == "modified" ? .modified : sort == "size" ? .size : .relevance
        return SearchOptions(sort: key, ascending: ascending, kind: kind)
    }
    var title: String {
        if conversations == true {
            let title = L10n.text("topicsTitle")
            return query.isEmpty ? title : String(query.prefix(70)) + " · " + title
        }
        let body = query.isEmpty ? (L10n.chinese ? "最近文件" : "Recent files") : query
        let scope = installedApplications == true ? " · " + L10n.installedApps : folder.map { " · " + URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        let depth = includeSubfolders.map { " · " + L10n.text($0 ? "workspace.recursive" : "workspace.direct") } ?? ""
        let modeName = mode == .contents ? (L10n.chinese ? "内容" : "Contents") : mode == .names ? (L10n.chinese ? "文件名" : "Names") : (L10n.chinese ? "综合" : "All")
        let type = installedApplications == true ? "" : kind.map { " · " + Query.kindNames[Int($0) - 1] } ?? ""
        return String(body.prefix(70)) + scope + depth + type + " · " + modeName + (assetFilter.map { " · " + $0.title } ?? "") + (finderTag.map { " · #" + $0 } ?? "")
    }
}

struct RecentFile: Codable, Equatable {
    var sourceID: String
    var path: String
    var openedAt: Date
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
    var parentPath: String { URL(fileURLWithPath: path).deletingLastPathComponent().path }
    init(sourceID: String, path: String, openedAt: Date = Date()) {
        self.sourceID = sourceID
        self.path = URL(fileURLWithPath: path).standardizedFileURL.path
        self.openedAt = openedAt
    }
}

enum HistoryOption: String {
    case recordSearchHistory, recordRecentFiles
    case showHomeSearches, showHomeFavorites, showHomeRecentFiles

    static let recordingChanged = Notification.Name("io.github.kains2866.pinfind.recordingChanged")
    static let historyCleared = Notification.Name("io.github.kains2866.pinfind.historyCleared")

    static func clearAll(in defaults: UserDefaults) {
        for key in ["search.history", "search.recentFiles", "search.usage"] { defaults.removeObject(forKey: key) }
        // Invalidate every live cache before asking the home screen to read it again.
        NotificationCenter.default.post(name: historyCleared, object: defaults)
        NotificationCenter.default.post(name: SettingsPreferences.homeActivityChanged, object: defaults)
    }

    func enabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: rawValue) as? Bool ?? true
    }
}

final class SearchLibrary {
    private let defaults: UserDefaults
    private var clearObserver: AnyCancellable?
    private(set) var favorites: [SavedSearch]
    private(set) var history: [SavedSearch]
    private(set) var recentFiles: [RecentFile]
    init(defaults: UserDefaults) {
        self.defaults = defaults
        func load(_ key: String) -> [SavedSearch] {
            guard let data = defaults.data(forKey: key), let rows = try? JSONDecoder().decode([SavedSearch].self, from: data) else { return [] }
            return rows.filter { $0.kind == nil || (1...8).contains(Int($0.kind!)) }
        }
        favorites = Array(load("search.favorites").prefix(50)); history = Array(load("search.history").prefix(20))
        if let data = defaults.data(forKey: "search.recentFiles"),
           let rows = try? JSONDecoder().decode([RecentFile].self, from: data) {
            var seen = Set<String>()
            recentFiles = Array(rows.filter { !$0.sourceID.isEmpty && $0.path.hasPrefix("/") }
                .map { RecentFile(sourceID: $0.sourceID, path: $0.path, openedAt: $0.openedAt) }
                .filter { seen.insert($0.sourceID + "|" + $0.path).inserted }
                .prefix(12))
        } else {
            recentFiles = []
        }
        clearObserver = NotificationCenter.default.publisher(for: HistoryOption.historyCleared, object: defaults).sink { [weak self] _ in
            self?.history = []; self?.recentFiles = []
        }
    }
    func toggleFavorite(_ value: SavedSearch) {
        if let i = favorites.firstIndex(of: value) { favorites.remove(at: i) }
        else { favorites.insert(value, at: 0); favorites = Array(favorites.prefix(50)) }
        persist(favorites, key: "search.favorites")
    }
    func record(_ value: SavedSearch) {
        guard HistoryOption.recordSearchHistory.enabled(in: defaults),
              !value.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        history.removeAll { $0 == value }; history.insert(value, at: 0)
        history = Array(history.prefix(20)); persist(history, key: "search.history")
    }
    func recordOpened(sourceID: String, path: String, at date: Date = Date()) {
        guard HistoryOption.recordRecentFiles.enabled(in: defaults), !sourceID.isEmpty, path.hasPrefix("/") else { return }
        let entry = RecentFile(sourceID: sourceID, path: path, openedAt: date)
        recentFiles.removeAll { $0.sourceID == entry.sourceID && $0.path == entry.path }
        recentFiles.insert(entry, at: 0)
        recentFiles = Array(recentFiles.prefix(12))
        persist(recentFiles, key: "search.recentFiles")
    }
    func clearHistory() { history = []; defaults.removeObject(forKey: "search.history") }
    func clearRecentFiles() { recentFiles = []; defaults.removeObject(forKey: "search.recentFiles") }
    private func persist<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
}

enum SearchExport {
    static func csv(_ rows: [[String]]) -> String {
        "\u{feff}" + rows.map { $0.map(cell).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }
    static func cell(_ value: String) -> String {
        // A result filename must not become a spreadsheet formula when opened in Excel.
        let first = value.trimmingCharacters(in: .whitespacesAndNewlines).first
        let safe = first.map { "=+-@".contains($0) } == true ? "'" + value : value
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
