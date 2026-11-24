import Foundation

/// Entrada de un directorio del servidor. `path` es relativo a la ubicación
/// pedida (con la raíz `/` del servidor, la ruta completa sin la barra
/// inicial), tal y como lo devuelve `/api/fs/list`.
struct FileEntry: Identifiable, Hashable {
    let path: String
    let isDirectory: Bool

    var id: String { path }

    /// Ruta sin la barra final que el servidor añade a los directorios.
    var normalizedPath: String {
        path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    var name: String {
        let value = (normalizedPath as NSString).lastPathComponent
        return value.isEmpty ? normalizedPath : value
    }

    /// `true` si la entrada cuelga directamente de `parent` (ruta relativa).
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
