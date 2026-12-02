import Foundation

struct ConnectionSettings: Codable, Equatable {
    var baseURL: String = "http://127.0.0.1:4096"
    var defaultDirectory: String = ""
    var username: String = "opencode"

    /// Root of the file tree in the **Files** section. Empty or `/` means the
    /// server's whole system; a specific folder limits the tree to that folder
    /// and its children.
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

    /// Settings saved by earlier versions do not have every key: they are
    /// completed with their defaults instead of failing.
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

    /// Normalized tree folder: always absolute and without a trailing slash.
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

        // `ftp://…`, `file://…` and the like are not an OpenCode server: without
        // this they would become `http://ftp://…`, which is a valid address
        // for `URL` but leads nowhere.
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
