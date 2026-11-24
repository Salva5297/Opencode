import Foundation

struct ConnectionSettings: Codable, Equatable {
    var baseURL: String = "http://127.0.0.1:4096"
    var defaultDirectory: String = ""
    var username: String = "opencode"

    /// Raíz del árbol de archivos de la sección **Archivos**. Vacía o `/`
    /// significa el sistema completo del servidor; una carpeta concreta limita
    /// el árbol a esa carpeta y sus hijos.
    var filesDirectory: String = ""

    private enum CodingKeys: String, CodingKey {
        case baseURL
        case defaultDirectory
        case username
        case filesDirectory
    }

    init(
        baseURL: String = "http://127.0.0.1:4096",
        defaultDirectory: String = "",
        username: String = "opencode",
        filesDirectory: String = ""
    ) {
        self.baseURL = baseURL
        self.defaultDirectory = defaultDirectory
        self.username = username
        self.filesDirectory = filesDirectory
    }

    /// Los ajustes guardados por versiones anteriores no tienen todas las
    /// claves: se completan con sus valores por defecto en vez de fallar.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ConnectionSettings()
        baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? defaults.baseURL
        defaultDirectory = try container.decodeIfPresent(String.self, forKey: .defaultDirectory)
            ?? defaults.defaultDirectory
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? defaults.username
        filesDirectory = try container.decodeIfPresent(String.self, forKey: .filesDirectory)
            ?? defaults.filesDirectory
    }

    /// Carpeta normalizada del árbol: siempre absoluta y sin barra final.
    var normalizedFilesDirectory: String {
        let trimmed = filesDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "/" }

        var value = trimmed
        if !value.hasPrefix("/") {
            value = "/" + value
        }
        while value.count > 1, value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }

    var normalizedBaseURL: URL? {
        var value = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        // `ftp://…`, `file://…` y demás no son un servidor de OpenCode: sin
        // esto se convertirían en `http://ftp://…`, que es una dirección válida
        // para `URL` pero no lleva a ninguna parte.
        if let scheme = AddressText.schemePrefix(value), !AddressText.isWebScheme(scheme) {
            return nil
        }

        let lowered = value.lowercased()
        if !lowered.hasPrefix("http://") && !lowered.hasPrefix("https://") {
            value = "http://" + value
        }

        while value.hasSuffix("/") {
            value.removeLast()
        }

        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil
        else {
            return nil
        }

        return url
    }
}

enum SettingsStorage {
    private static let key = "opencode.settings.v1"

    static func load(defaults: UserDefaults = .standard) -> ConnectionSettings? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(ConnectionSettings.self, from: data)
    }

    static func save(_ settings: ConnectionSettings, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
    }
}
