import Foundation

/// Un servidor OpenCode v2 descrito por un código QR o por el formulario
/// manual. El QR puede ser la propia dirección, un enlace
/// `opencode://pair?url=…` o un objeto JSON con la dirección y la contraseña;
/// también se acepta el texto que imprime `opencode serve` al arrancar.
struct ServerPairing: Equatable {
    var baseURL: String
    var username: String
    var password: String
    var directory: String
    var name: String
    /// Enlace completo `/auth/connect/<código>` cuando el QR es el de conexión
    /// de OpenCode. El código dura cinco minutos y se canjea al añadirlo.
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

    /// `host:puerto`, sin esquema, para listas y avisos.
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

    /// El QR es el enlace de conexión de OpenCode, con su código.
    var hasConnectCode: Bool {
        !connectURL.isEmpty
    }

    /// Enlace para compartir este servidor con otro dispositivo: se puede
    /// convertir en QR con la cámara o pegar en la hoja de emparejamiento.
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
        // El enlace de conexión es de un solo uso: no se comparte en el QR.
        components.queryItems = items

        return components.url?.absoluteString ?? baseURL
    }
}

// MARK: - Lectura del código

extension ServerPairing {
    /// Acepta un QR de OpenCode en cualquiera de sus formas habituales. Devuelve
    /// `nil` cuando el texto no contiene una dirección utilizable.
    static func parse(_ raw: String) -> ServerPairing? {
        let text = cleaned(raw)
        guard !text.isEmpty else { return nil }

        // El enlace de conexión de OpenCode lleva el código: hay que conservarlo
        // entero. La dirección base sola responde 404.
        if let connect = connectTarget(in: text) {
            return ServerPairing(
                baseURL: connect.base,
                name: URL(string: connect.link)?.host ?? "",
                connectURL: connect.link
            )
        }

        // Un enlace de conexión sin el código no se puede canjear: mejor
        // rechazarlo que guardar la dirección base y recibir un 404.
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

    /// Construye un emparejamiento desde el formulario manual.
    static func manual(
        url: String,
        username: String,
        password: String,
        directory: String,
        name: String = ""
    ) -> ServerPairing? {
        // Pegar el enlace de conexión completo en el campo de dirección también
        // vale: se conserva el código y se usa su host como servidor.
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

    /// Dirección normalizada: esquema http/https, host obligatorio, sin barra
    /// final ni parámetros de consulta.
    static func normalizedBaseURL(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(" ") else { return nil }

        // Un QR con `ftp://…` no es un servidor de OpenCode.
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

    // MARK: Piezas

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

        // Algunos clientes envuelven los datos en `server` o `connection`.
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

        // `opencode://192.168.1.10:4096` sin parámetros.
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
        // El QR puede llevar el aviso completo de `opencode serve`.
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

    /// Dirección base y enlace completo de un `https://…/auth/connect/<código>`.
    /// El código se conserva porque la dirección base sola devuelve 404.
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

    /// `/auth/connect/<código>`: sin el último segmento el servidor da 404.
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

    /// Enlace de conexión al que le falta el código (`…/auth/connect`, con o
    /// sin barra final). Se rechaza al pegarlo en vez de guardar una dirección
    /// que responde 404.
    static func isCodeLessConnectLink(_ text: String) -> Bool {
        let lowered = text.lowercased()
        guard lowered.contains("/auth/connect") else { return false }

        guard let range = rangeOfURL(in: text),
              let url = URL(string: String(text[range])),
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.path
        else {
            // Sin una URL completa solo queda mirar la forma del texto.
            return !lowered.contains("/auth/connect/") || lowered.hasSuffix("/auth/connect/")
        }

        let segments = path.lowercased().split(separator: "/").filter { !$0.isEmpty }
        guard let index = segments.firstIndex(of: "auth"),
              segments.count > index + 1,
              segments[index + 1] == "connect"
        else {
            return false
        }

        // Con código hay un segmento más después de «connect».
        return segments.count == index + 2
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Servidores guardados

/// Un servidor ya emparejado. La contraseña no se guarda aquí: vive en el
/// Llavero bajo `keychainAccount`.
struct ServerBookmark: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var baseURL: String
    var username: String
    var defaultDirectory: String
    var lastUsed: Date?
    var serverVersion: String?
    /// Raíz del árbol de archivos de este servidor (ver `ConnectionSettings`).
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

    /// Los servidores guardados antes de existir el árbol configurable no
    /// tienen `filesDirectory`: se lee como vacío en vez de fallar.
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

    /// Si alguna vez se guardó la lista de servidores (aunque esté vacía). Sirve
    /// para no volver a convertir la configuración antigua.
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
