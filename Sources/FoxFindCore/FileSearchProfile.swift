import Foundation

/// Keep every writable index separate from other installations, including unbundled tools.
public enum FileSearchProfile {
    public static let identifier = "io.github.kains2866.fox-find"
    public static let data: URL = {
        #if DEBUG
        if let profile = ProcessInfo.processInfo.environment["LOCALFIND_TEST_PROFILE"], profile.hasPrefix("/") {
            return URL(fileURLWithPath: profile, isDirectory: true)
        }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/" + identifier, isDirectory: true)
    }()
    public static let cliIndex = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/" + identifier + "/cli-index.oilfind")
}
