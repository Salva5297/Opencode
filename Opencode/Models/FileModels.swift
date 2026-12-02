import Foundation

/// Entry of a server directory. `path` is relative to the requested location
/// (with the server's `/` root, the full path without the leading slash),
/// exactly as `/api/fs/list` returns it.
struct FileEntry: Identifiable, Hashable {
    let path: String
    let isDirectory: Bool

    var id: String { path }

    /// Path without the trailing slash the server adds to directories.
    var normalizedPath: String {
        path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    var name: String {
        let value = (normalizedPath as NSString).lastPathComponent
        return value.isEmpty ? normalizedPath : value
    }

    /// `true` if the entry hangs directly from `parent` (relative path).
    func isChild(of parent: String) -> Bool {
        let normalizedPath = self.normalizedPath
        let normalizedParent = parent.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if normalizedParent.isEmpty {
            return !normalizedPath.contains("/")
        }

        guard normalizedPath.hasPrefix(normalizedParent + "/") else { return false }
        let rest = normalizedPath.dropFirst(normalizedParent.count + 1)
        return !rest.contains("/")
    }

    static func parse(_ value: JSONValue) -> FileEntry? {
        guard let path = value["path"]?.stringValue, !path.isEmpty else { return nil }
        let type = value["type"]?.stringValue ?? "file"
        return FileEntry(path: path, isDirectory: type == "directory")
    }
}
