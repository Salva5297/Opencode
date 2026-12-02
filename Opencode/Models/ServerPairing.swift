import Foundation

/// An OpenCode v2 server described by a QR code or by the manual form.
/// The QR can be the address itself, an `opencode://pair?url=…` link or a
/// JSON object with the address and the password; the text `opencode serve`
/// prints on startup is also accepted.
struct ServerPairing: Equatable {
    var baseURL: String
    var username: String
    var password: String
    var directory: String
    var name: String
    /// Full `/auth/connect/<code>` link when the QR is OpenCode's connect one.
    /// The code lasts five minutes and is redeemed when it is added.
    var connectURL: String

    init(
        baseURL: String,
        username: String = "opencode",
        password: String = "",
        directory: String = "",
        name: String = "",
        connectURL: String = ""
    ) {
        self.baseURL = baseURL
        self.username = username
        self.password = password
        self.directory = directory
        self.name = name
        self.connectURL = connectURL
    }

    var connectionSettings: ConnectionSettings {
        ConnectionSettings(
            baseURL: baseURL,
            defaultDirectory: directory,
            username: username
        )
    }

    /// `host:port`, without scheme, for lists and notices.
    var displayHost: String {
        guard let url = URL(string: baseURL), let host = url.host, !host.isEmpty else {
            return baseURL
        }
        if let port = url.port {
            return "\(host):\(port)"
        }
        return host
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? displayHost : trimmed
    }

    var hasPassword: Bool {
        !password.isEmpty
    }

    /// The QR is OpenCode's connect link, with its code.
    var hasConnectCode: Bool {
        !connectURL.isEmpty
    }

    /// Link to share this server with another device: it can be turned
    /// into a QR with the camera or pasted into the pairing sheet.
    var encoded: String {
        var components = URLComponents()
        components.scheme = "opencode"
        components.host = "pair"

        var items: [URLQueryItem] = [URLQueryItem(name: "url", value: baseURL)]
        if !username.isEmpty, username != "opencode" {
            items.append(URLQueryItem(name: "user", value: username))
        }
        if !password.isEmpty {
            items.append(URLQueryItem(name: "password", value: password))
        }
        if !directory.isEmpty {
            items.append(URLQueryItem(name: "directory", value: directory))
        }
        if !name.isEmpty {
            items.append(URLQueryItem(name: "name", value: name))
        }
        // The connect link is single-use: it is not shared in the QR.
        components.queryItems = items

        return components.url?.absoluteString ?? baseURL
    }
}

// MARK: - Reading the code

extension ServerPairing {
    /// Accepts an OpenCode QR in any of its usual forms. Returns `nil` when
    /// the text contains no usable address.
    static func parse(_ raw: String) -> ServerPairing? {
        let text = cleaned(raw)
        guard !text.isEmpty else { return nil }

        // OpenCode's connect link carries the code: it must be kept whole.
        // The base address alone answers 404.
        if let connect = connectTarget(in: text) {
            return ServerPairing(
                baseURL: connect.base,
                name: URL(string: connect.link)?.host ?? "",
                connectURL: connect.link
            )
        }

        // A connect link without the code cannot be redeemed: better to
        // reject it than to save the base address and get a 404.
        if isCodeLessConnectLink(text) {
            return nil
        }

        if text.hasPrefix("{") {
            return parseJSON(text)
        }

        if let link = parseLink(text) {
            return link
        }

        return parseAddress(text)
    }

    /// Builds a pairing from the manual form.
    static func manual(
        url: String,
        username: String,
        password: String,
        directory: String,
        name: String = ""
    ) -> ServerPairing? {
        // Pasting the full connect link into the address field also works:
        // the code is kept and its host is used as the server.
        if let connect = connectTarget(in: url) {
            let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
            return ServerPairing(
                baseURL: connect.base,
                username: user.isEmpty ? "opencode" : user,
                password: password,
                directory: directory.trimmingCharacters(in: .whitespacesAndNewlines),
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                connectURL: connect.link
            )
        }

        if isCodeLessConnectLink(url) {
            return nil
        }

        guard let base = normalizedBaseURL(url) else { return nil }

        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        return ServerPairing(
            baseURL: base,
            username: user.isEmpty ? "opencode" : user,
            password: password,
            directory: directory.trimmingCharacters(in: .whitespacesAndNewlines),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// Normalized address: http/https scheme, mandatory host, no trailing
    /// slash and no query parameters.
    static func normalizedBaseURL(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(" ") else { return nil }

        // A QR with `ftp://…` is not an OpenCode server.
        if let scheme = AddressText.schemePrefix(value), !AddressText.isWebScheme(scheme) {
            return nil
        }

        let lowered = value.lowercased()
        if !lowered.hasPrefix("http://") && !lowered.hasPrefix("https://") {
            value = "http://" + value
        }

        guard var components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty
        else {
            return nil
        }

        components.query = nil
        components.fragment = nil

        var path = components.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        components.path = path

        return components.string
    }

    // MARK: Pieces

    private static let linkSchemes = ["opencode://", "oc://", "opencode-pair://"]
    private static let linkHosts: Set<String> = ["pair", "connect", "join", "add"]

    private static func cleaned(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: "\u{200B}", with: "")
        text = text.replacingOccurrences(of: "\u{FEFF}", with: "")

        let quotes = "\"'`“”‘’"
        while let first = text.first, quotes.contains(first) {
            text.removeFirst()
        }
        while let last = text.last, quotes.contains(last) {
            text.removeLast()
        }

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseJSON(_ text: String) -> ServerPairing? {
        guard let data = text.data(using: .utf8),
              let object = JSONValue.parse(data)?.objectValue
        else {
            return nil
        }

        // Some clients wrap the data in `server` or `connection`.
        let payload = object["server"]?.objectValue
            ?? object["connection"]?.objectValue
            ?? object["data"]?.objectValue
            ?? object

        var address = string(in: payload, keys: ["url", "baseURL", "base_url", "address", "endpoint"])
            ?? ""

        if address.isEmpty {
            if let host = string(in: payload, keys: ["host", "hostname"]) {
                if let port = payload["port"]?.intValue {
                    address = "\(host):\(port)"
                } else {
                    address = host
                }
            } else {
                address = string(in: payload, keys: ["server"]) ?? ""
            }
        }

        guard let base = normalizedBaseURL(address) else { return nil }

        return ServerPairing(
            baseURL: base,
            username: string(in: payload, keys: ["username", "user"]) ?? "opencode",
            password: string(in: payload, keys: ["password", "token", "key", "secret"]) ?? "",
            directory: string(in: payload, keys: ["directory", "cwd", "folder"]) ?? "",
            name: string(in: payload, keys: ["name", "title", "label"]) ?? ""
        )
    }

    private static func parseLink(_ text: String) -> ServerPairing? {
        let lowered = text.lowercased()
        guard linkSchemes.contains(where: { lowered.hasPrefix($0) }),
              let components = URLComponents(string: text)
        else {
            return nil
        }

        let params = queryDictionary(components)

        if let rawConnect = params["connect"], !rawConnect.isEmpty,
           let connect = connectTarget(in: rawConnect) {
            return ServerPairing(
                baseURL: connect.base,
                username: nonEmpty(params["user"]) ?? nonEmpty(params["username"]) ?? "opencode",
                password: params["password"] ?? params["token"] ?? params["key"] ?? "",
                directory: params["directory"] ?? params["cwd"] ?? params["folder"] ?? "",
                name: params["name"] ?? params["title"] ?? "",
                connectURL: connect.link
            )
        }

        var address = params["url"]
            ?? params["baseurl"]
            ?? params["server"]
            ?? params["host"]
            ?? ""

        if let port = params["port"], !port.isEmpty {
            address = joinedHostPort(address, port: port)
        }

        // `opencode://192.168.1.10:4096` without parameters.
        if address.isEmpty,
           let host = components.host,
           !linkHosts.contains(host.lowercased())
        {
            address = host
            if let port = components.port {
                address = "\(host):\(port)"
            }
        }

        guard let base = normalizedBaseURL(address) else { return nil }

        return ServerPairing(
            baseURL: base,
            username: nonEmpty(params["user"]) ?? nonEmpty(params["username"]) ?? "opencode",
            password: params["password"] ?? params["token"] ?? params["key"] ?? "",
            directory: params["directory"] ?? params["cwd"] ?? params["folder"] ?? "",
            name: params["name"] ?? params["title"] ?? ""
        )
    }

    private static func parseAddress(_ text: String) -> ServerPairing? {
        // The QR may carry the whole `opencode serve` notice.
        if let range = rangeOfURL(in: text) {
            return payload(from: String(text[range]))
        }

        guard looksLikeHost(text) else { return nil }
        return payload(from: text)
    }

    private static func payload(from address: String) -> ServerPairing? {
        guard let base = normalizedBaseURL(address) else { return nil }

        var params: [String: String] = [:]
        if let components = URLComponents(string: address) {
            params = queryDictionary(components)
        }

        return ServerPairing(
            baseURL: base,
            username: nonEmpty(params["user"]) ?? nonEmpty(params["username"]) ?? "opencode",
            password: params["password"] ?? params["token"] ?? params["key"] ?? "",
            directory: params["directory"] ?? params["cwd"] ?? "",
            name: params["name"] ?? ""
        )
    }

    private static func rangeOfURL(in text: String) -> Range<String.Index>? {
        let starts = ["http://", "https://"].compactMap {
            text.range(of: $0, options: .caseInsensitive)?.lowerBound
        }
        guard let start = starts.min() else { return nil }

        let terminators = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "\"'“”"))

        var index = start
        while index < text.endIndex {
            let character = text[index]
            if String(character).rangeOfCharacter(from: terminators) != nil { break }
            index = text.index(after: index)
        }

        return start..<index
    }

    private static func looksLikeHost(_ text: String) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              !value.contains(" "),
              !value.contains("/"),
              value.range(of: "^[A-Za-z0-9._-]+(:[0-9]{1,5})?$", options: .regularExpression) != nil
        else {
            return false
        }

        return value.contains(".") || value.contains(":") || value.lowercased() == "localhost"
    }

    private static func joinedHostPort(_ host: String, port: String) -> String {
        guard !host.isEmpty else { return host }

        if host.lowercased().hasPrefix("http://") || host.lowercased().hasPrefix("https://") {
            guard var components = URLComponents(string: host) else { return host }
            if components.port == nil, let value = Int(port) {
                components.port = value
            }
            return components.string ?? host
        }

        if host.contains(":") { return host }
        return "\(host):\(port)"
    }

    private static func queryDictionary(_ components: URLComponents) -> [String: String] {
        var values: [String: String] = [:]
        for item in components.queryItems ?? [] {
            let key = item.name.lowercased()
            guard values[key] == nil, let value = item.value else { continue }
            values[key] = value
        }
        return values
    }

    private static func string(in object: [String: JSONValue], keys: [String]) -> String? {
        for key in keys {
            if let value = nonEmpty(object[key]?.stringValue) {
                return value
            }
        }
        return nil
    }

    /// Base address and full link of an `https://…/auth/connect/<code>`.
    /// The code is kept because the base address alone returns 404.
    static func connectTarget(in text: String) -> (base: String, link: String)? {
        guard let range = rangeOfURL(in: text) else { return nil }
        let link = String(text[range])
        guard let url = URL(string: link), isConnectLink(url) else { return nil }

        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host,
              !host.isEmpty
        else {
            return nil
        }

        components.path = ""
        components.query = nil
        components.fragment = nil
        guard let base = components.string,
              let normalized = normalizedBaseURL(base)
        else {
            return nil
        }

        return (normalized, link)
    }

    /// `/auth/connect/<code>`: without the last segment the server gives 404.
    static func isConnectLink(_ url: URL) -> Bool {
        let segments = url.path.split(separator: "/").filter { !$0.isEmpty }
        guard segments.count >= 3,
              segments[0].lowercased() == "auth",
              segments[1].lowercased() == "connect"
        else {
            return false
        }
        return true
    }

    /// Connect link missing its code (`…/auth/connect`, with or without a
    /// trailing slash). It is rejected when pasted instead of saving an
    /// address that answers 404.
    static func isCodeLessConnectLink(_ text: String) -> Bool {
        let lowered = text.lowercased()
        guard lowered.contains("/auth/connect") else { return false }

        guard let range = rangeOfURL(in: text),
              let url = URL(string: String(text[range])),
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.path
        else {
            // Without a full URL, all that is left is the shape of the text.
            return !lowered.contains("/auth/connect/") || lowered.hasSuffix("/auth/connect/")
        }

        let segments = path.lowercased().split(separator: "/").filter { !$0.isEmpty }
        guard let index = segments.firstIndex(of: "auth"),
              segments.count > index + 1,
              segments[index + 1] == "connect"
        else {
            return false
        }

        // With a code there is one more segment after "connect".
        return segments.count == index + 2
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Saved servers

/// An already paired server. The password is not stored here: it lives in the
/// Keychain under `keychainAccount`.
struct ServerBookmark: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var baseURL: String
    var username: String
    var defaultDirectory: String
    var lastUsed: Date?
    var serverVersion: String?
    /// Root of this server's file tree (see `ConnectionSettings`).
    var filesDirectory: String

    init(
        id: UUID = UUID(),
        name: String = "",
        baseURL: String,
        username: String = "opencode",
        defaultDirectory: String = "",
        lastUsed: Date? = nil,
        serverVersion: String? = nil,
        filesDirectory: String = ""
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.username = username
        self.defaultDirectory = defaultDirectory
        self.lastUsed = lastUsed
        self.serverVersion = serverVersion
        self.filesDirectory = filesDirectory
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case baseURL
        case username
        case defaultDirectory
        case lastUsed
        case serverVersion
        case filesDirectory
    }

    /// Servers saved before the configurable tree existed have no
    /// `filesDirectory`: it is read as empty instead of failing.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        baseURL = try container.decode(String.self, forKey: .baseURL)
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? "opencode"
        defaultDirectory = try container.decodeIfPresent(String.self, forKey: .defaultDirectory) ?? ""
        lastUsed = try container.decodeIfPresent(Date.self, forKey: .lastUsed)
        serverVersion = try container.decodeIfPresent(String.self, forKey: .serverVersion)
        filesDirectory = try container.decodeIfPresent(String.self, forKey: .filesDirectory) ?? ""
    }

    var connectionSettings: ConnectionSettings {
        ConnectionSettings(
            baseURL: baseURL,
            defaultDirectory: defaultDirectory,
            username: username,
            filesDirectory: filesDirectory
        )
    }

    var keychainAccount: String {
        "server-\(id.uuidString)"
    }

    var displayHost: String {
        guard let url = URL(string: baseURL), let host = url.host, !host.isEmpty else {
            return baseURL
        }
        if let port = url.port {
            return "\(host):\(port)"
        }
        return host
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? displayHost : trimmed
    }
}

enum ServerBookmarksStorage {
    private static let key = "opencode.bookmarks.v1"

    static func load(defaults: UserDefaults = .standard) -> [ServerBookmark] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([ServerBookmark].self, from: data)) ?? []
    }

    static func save(_ bookmarks: [ServerBookmark], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(bookmarks) else { return }
        defaults.set(data, forKey: key)
    }
}


extension ServerBookmarksStorage {
    private static let activeKey = "opencode.bookmarks.active.v1"

    /// Whether the server list was ever saved (even if empty). It avoids
    /// converting the old configuration again.
    static func hasStored(defaults: UserDefaults = .standard) -> Bool {
        defaults.data(forKey: key) != nil
    }

    static func loadActiveID(defaults: UserDefaults = .standard) -> UUID? {
        guard let text = defaults.string(forKey: activeKey) else { return nil }
        return UUID(uuidString: text)
    }

    static func saveActiveID(_ id: UUID?, defaults: UserDefaults = .standard) {
        if let id {
            defaults.set(id.uuidString, forKey: activeKey)
        } else {
            defaults.removeObject(forKey: activeKey)
        }
    }
}
