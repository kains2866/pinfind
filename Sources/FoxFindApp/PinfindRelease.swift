import Foundation

/// GitHub supplies discovery metadata only. Derive every link from the pinned repository and tag.
struct PinfindRelease {
    static let repository = URL(string: "https://github.com/kains2866/fox-find")!
    static let releases = repository.appendingPathComponent("releases")
    static let endpoint = URL(string: "https://api.github.com/repos/kains2866/fox-find/releases/latest")!
    let version: String
    let download: URL
    let notes: URL
    let summary: String
    let installation: Installation?

    struct Installation {
        let version: String
        let feed: URL
        let archive: URL
        let length: UInt64

        func accepts(version: String, build: String, current: String, url: URL?, bytes: UInt64) -> Bool {
            guard let old = UInt64(current), let new = UInt64(build), String(new) == build, new > old else { return false }
            return version == self.version && url?.absoluteString == archive.absoluteString && bytes == length
        }
    }

    enum Failure: Error { case invalid, unavailable, network }
    private struct Metadata: Decodable {
        struct Asset: Decodable {
            let name: String
            let state, browserDownloadUrl: String?
            let size: Int64?
        }
        let tagName, htmlUrl: String
        let body: String?
        let draft, prerelease: Bool
        let assets: [Asset]
    }

    private static func components(_ text: String) throws -> [UInt64] {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw Failure.invalid }
        return try parts.map {
            guard let n = UInt64($0), String(n) == $0 else { throw Failure.invalid }
            return n
        }
    }

    static func parse(_ data: Data, current: String) throws -> Self? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let prefix = "pinfind-v"
        guard data.count <= 1_048_576, let metadata = try? decoder.decode(Metadata.self, from: data),
              !metadata.draft, !metadata.prerelease, metadata.tagName.hasPrefix(prefix) else { throw Failure.invalid }
        let version = String(metadata.tagName.dropFirst(prefix.count))
        let numbers = try components(version)
        let tag = releases.appendingPathComponent("tag/" + metadata.tagName)
        let directory = releases.appendingPathComponent("download/" + metadata.tagName)
        func asset(_ name: String) -> (url: URL, length: UInt64)? {
            let url = directory.appendingPathComponent(name)
            let matches = metadata.assets.filter { $0.name == name }
            guard matches.count == 1, let file = matches.first, file.state == "uploaded",
                  let size = file.size, size > 0, file.browserDownloadUrl == url.absoluteString else { return nil }
            return (url, UInt64(size))
        }
        guard metadata.htmlUrl == tag.absoluteString, let dmg = asset("Pinfind-\(version).dmg") else { throw Failure.invalid }
        guard try components(current).lexicographicallyPrecedes(numbers) else { return nil }
        var installation: Installation?
        if let feed = asset("appcast.xml"), let zip = asset("Pinfind-\(version).zip") {
            installation = Installation(version: version, feed: feed.url, archive: zip.url, length: zip.length)
        }
        return Self(version: version, download: dmg.url, notes: tag,
                    summary: String((metadata.body ?? "").prefix(4096)), installation: installation)
    }

    static func validate(_ data: Data, response: URLResponse, current: String) throws -> Self? {
        guard let http = response as? HTTPURLResponse, http.url == endpoint else { throw Failure.invalid }
        if http.statusCode == 404 { throw Failure.unavailable }
        guard http.statusCode == 200 else { throw Failure.network }
        return try parse(data, current: current)
    }

    static func check(current: String) async throws -> Self? {
        guard Bundle.main.object(forInfoDictionaryKey: "PinfindUpdateFeedURL") as? String == endpoint.absoluteString else { throw Failure.invalid }
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: endpoint)
        request.setValue("Pinfind", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        return try validate(data, response: response, current: current)
    }
}
