import Darwin

/// Check the entry itself before handing a URL to a reader that could hydrate a placeholder.
public enum LocalFileAccess {
    static func available(_ info: stat, allowDirectory: Bool) -> Bool {
        let type = info.st_mode & S_IFMT
        return info.st_flags & UInt32(SF_DATALESS) == 0 && (type == S_IFREG || (allowDirectory && type == S_IFDIR))
    }

    public static func metadata(_ path: String, allowDirectory: Bool = false) -> stat? {
        var info = stat()
        guard lstat(path, &info) == 0, available(info, allowDirectory: allowDirectory) else { return nil }
        return info
    }
}
