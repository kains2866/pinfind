import Foundation
import Darwin

public enum ProfileMigration {
    public enum Failure: Error { case previousAppRunning, invalidReference, unsafeProfile }

    private struct PreviousRelease: Decodable {
        var identifier: String
        var indexExtension: String
        enum CodingKeys: String, CodingKey {
            case identifier = "CFBundleIdentifier"
            case indexExtension = "IndexExtension"
        }
    }

    private static let release: PreviousRelease? = {
        guard Bundle.main.bundleIdentifier == FileSearchProfile.identifier,
              let url = Bundle.main.url(forResource: "previous-release", withExtension: "plist", subdirectory: "References"),
              let data = try? Data(contentsOf: url),
              let entry = try? PropertyListDecoder().decode(PreviousRelease.self, from: data),
              entry.identifier.hasPrefix("io.github.kains2866."), entry.identifier != FileSearchProfile.identifier,
              !entry.identifier.contains("/"), !entry.indexExtension.isEmpty, !entry.indexExtension.contains("/") else { return nil }
        return entry
    }()

    static var previousDirectory: URL? {
        release.map { FileSearchProfile.data.deletingLastPathComponent().appendingPathComponent($0.identifier) }
    }

    /// Run before constructing content stores, loading preferences or registering shortcuts.
    public static func prepareForLaunch(isRunning: (String) -> Bool) throws {
        guard Bundle.main.bundleIdentifier == FileSearchProfile.identifier else { return }
        #if DEBUG
        guard !CommandLine.arguments.contains("--snapshot"), !CommandLine.arguments.contains("--workflow-demo"),
              ProcessInfo.processInfo.environment["PINFIND_TEST_PROFILE"] == nil else { return }
        #endif
        guard let release else { throw Failure.invalidReference }
        try prepare(support: FileSearchProfile.data.deletingLastPathComponent(), previous: release.identifier,
                    indexExtension: release.indexExtension, current: FileSearchProfile.identifier,
                    defaults: .standard, running: isRunning(release.identifier))
    }

    static func prepare(support: URL, previous: String, indexExtension: String, current: String,
                        defaults: UserDefaults, running: Bool) throws {
        let marker = "pinfind.profileImportedThroughBuild44"
        var preferences = defaults.persistentDomain(forName: current) ?? [:]
        guard preferences[marker] == nil else { return }
        guard !running else { throw Failure.previousAppRunning }

        let files = FileManager.default
        let source = support.appendingPathComponent(previous)
        let destination = support.appendingPathComponent(current)
        if try !directoryExists(destination), try directoryExists(source) {
            // Never expose a partial database or follow a redirected catalog folder.
            let staging = support.appendingPathComponent(".pinfind-import-\(UUID())")
            try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: staging) }
            let copy = staging.appendingPathComponent(current)
            try files.copyItem(at: source, to: copy)
            guard try directoryExists(copy) else { throw Failure.unsafeProfile }
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: copy.path)
            // A copied symlink could redirect future SQLite or model writes into the old profile.
            guard let entries = files.enumerator(at: copy, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { throw Failure.unsafeProfile }
            for case let entry as URL in entries where try entry.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
                throw Failure.unsafeProfile
            }
            for directory in [copy, copy.appendingPathComponent("external-drives")] where try directoryExists(directory) {
                for file in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where file.pathExtension == indexExtension {
                    let renamed = file.deletingPathExtension().appendingPathExtension("pinfind")
                    try files.moveItem(at: file, to: renamed)
                }
            }
            // The destination could have appeared since the initial check.
            guard renamex_np(copy.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        if let old = defaults.persistentDomain(forName: previous) {
            for (key, value) in old where preferences[key] == nil && !key.hasPrefix("SU") && !key.hasPrefix("NS") && !key.hasPrefix("Apple") {
                preferences[key] = value
            }
        }
        preferences[marker] = true
        defaults.setPersistentDomain(preferences, forName: current)
    }

    private static func directoryExists(_ url: URL) throws -> Bool {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw Failure.unsafeProfile }
            return true
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile { return false }
    }
}
