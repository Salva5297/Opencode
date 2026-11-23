import Foundation

enum OpenCodeClientError: LocalizedError {
    case invalidConfiguration(String)
    case http(Int, String)
    case transport(String)
    case malformed(String)

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let message):
            return message
        case .http(let code, let body):
            let detail = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.isEmpty {
                return "El servidor respondió \(code)."
            }
            return "El servidor respondió \(code). \(detail)"
        case .transport(let message):
            return message
        case .malformed(let message):
            return "Respuesta inesperada: \(message)"
        }
    }
}

/// Cliente de la API v2 de OpenCode. Todas las peticiones de la app pasan por
/// aquí: las pestañas nunca guardan secretos ni hablan con el servidor por su
/// cuenta.
struct OpenCodeClient {
    let baseURL: URL
    let username: String
    let password: String

    init?(settings: ConnectionSettings, password: String) {
        guard let url = settings.normalizedBaseURL else { return nil }
        self.baseURL = url
        let user = settings.username.trimmingCharacters(in: .whitespacesAndNewlines)
        self.username = user.isEmpty ? "opencode" : user
        self.password = password
    }

    // MARK: - Peticiones

    private func makeURL(path: String, query: [URLQueryItem] = []) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let prefix = components.path.hasSuffix("/")
            ? String(components.path.dropLast())
            : components.path
        components.path = prefix + path
        components.queryItems = query.isEmpty ? nil : query

        return components.url
    }

    private func makeRequest(
        _ method: String,
        path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil
    ) -> URLRequest? {
        guard let url = makeURL(path: path, query: query) else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 30

        if !password.isEmpty {
            let raw = "\(username):\(password)"
            if let data = raw.data(using: .utf8) {
                request.setValue(
                    "Basic \(data.base64EncodedString())",
                    forHTTPHeaderField: "Authorization"
                )
            }
        }

        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let http = response as? HTTPURLResponse else {
                throw OpenCodeClientError.transport("Sin respuesta HTTP del servidor.")
            }

            guard (200..<300).contains(http.statusCode) else {
                let text = String(data: data.prefix(600), encoding: .utf8) ?? ""
                throw OpenCodeClientError.http(http.statusCode, text)
            }

            return data
        } catch let error as OpenCodeClientError {
            throw error
        } catch {
            if (error as? URLError)?.code == .cancelled {
                throw error
            }
            throw OpenCodeClientError.transport(error.localizedDescription)
        }
    }

    private func decodeJSON(_ data: Data) throws -> JSONValue {
        guard let value = JSONValue.parse(data) else {
            throw OpenCodeClientError.malformed("no es JSON válido")
        }
        return value
    }

    private func locationItems(_ directory: String) -> [URLQueryItem] {
        let value = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return [] }
        return [URLQueryItem(name: "location[directory]", value: value)]
    }

    // MARK: - Servidor

    func serverInfo() async throws -> JSONValue {
        guard let request = makeRequest("GET", path: "/api/info") else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        return try decodeJSON(try await send(request))
    }

    // MARK: - Sesiones

    func createSession(title: String?, directory: String) async throws -> ServerSession {
        var body: [String: Any] = [:]
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedTitle.isEmpty {
            body["title"] = trimmedTitle
        }

        let dir = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dir.isEmpty {
            body["location"] = ["directory": dir]
        }

        let data = try JSONValue.data(from: body)
        guard let request = makeRequest("POST", path: "/api/session", body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        guard let info = json["data"], let session = ServerSession.parse(info) else {
            throw OpenCodeClientError.malformed("crear sesión no devolvió una sesión")
        }
        return session
    }

    func session(id: String) async throws -> ServerSession {
        let path = "/api/session/\(escaped(id))"
        guard let request = makeRequest("GET", path: path) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        guard let info = json["data"], let session = ServerSession.parse(info) else {
            throw OpenCodeClientError.malformed("la sesión no existe")
        }
        return session
    }

    /// Sesiones que ya existen en el servidor, para reabrirlas desde la app.
    func sessions() async throws -> [ServerSession] {
        guard let request = makeRequest("GET", path: "/api/session") else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let values = json["data"]?.arrayValue ?? json.arrayValue ?? []
        return values.compactMap { ServerSession.parse($0) }
    }

    func messages(sessionID: String) async throws -> [JSONValue] {
        let path = "/api/session/\(escaped(sessionID))/message"
        let query = [
            URLQueryItem(name: "limit", value: "200"),
            URLQueryItem(name: "order", value: "asc")
        ]
        guard let request = makeRequest("GET", path: path, query: query) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        return json["data"]?.arrayValue ?? json.arrayValue ?? []
    }

    func sendPrompt(sessionID: String, text: String) async throws {
        let path = "/api/session/\(escaped(sessionID))/prompt"
        let data = try JSONValue.data(from: ["text": text])
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    func interrupt(sessionID: String) async throws {
        let path = "/api/session/\(escaped(sessionID))/interrupt"
        guard let request = makeRequest("POST", path: path) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    func pendingPermissions(sessionID: String) async throws -> [PermissionRequest] {
        let path = "/api/session/\(escaped(sessionID))/permission"
        guard let request = makeRequest("GET", path: path) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let values = json["data"]?.arrayValue ?? json.arrayValue ?? []
        return values.compactMap { PermissionRequest.parse($0, sessionID: sessionID) }
    }

    func replyPermission(sessionID: String, requestID: String, reply: String) async throws {
        let path = "/api/session/\(escaped(sessionID))/permission/\(escaped(requestID))/reply"
        let data = try JSONValue.data(from: ["reply": reply])
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    // MARK: - Terminales

    func listPTYs(directory: String) async throws -> [PtyInfo] {
        guard let request = makeRequest("GET", path: "/api/pty", query: locationItems(directory)) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        return PtyInfo.parseList(try decodeJSON(try await send(request)))
    }

    func pty(id: String, directory: String) async throws -> PtyInfo {
        let path = "/api/pty/\(escaped(id))"
        guard let request = makeRequest("GET", path: path, query: locationItems(directory)) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        guard let info = json["data"], let pty = PtyInfo.parse(info) else {
            throw OpenCodeClientError.malformed("la terminal no existe")
        }
        return pty
    }

    func createPTY(directory: String, title: String) async throws -> PtyInfo {
        var body: [String: Any] = ["title": title]
        let dir = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dir.isEmpty {
            body["cwd"] = dir
        }

        let data = try JSONValue.data(from: body)
        guard let request = makeRequest(
            "POST",
            path: "/api/pty",
            query: locationItems(directory),
            body: data
        ) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        guard let info = json["data"], let pty = PtyInfo.parse(info) else {
            throw OpenCodeClientError.malformed("crear la terminal no devolvió una terminal")
        }
        return pty
    }

    func deletePTY(id: String, directory: String) async throws {
        let path = "/api/pty/\(escaped(id))"
        guard let request = makeRequest("DELETE", path: path, query: locationItems(directory)) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    func resizePTY(id: String, directory: String, cols: Int, rows: Int) async throws {
        let path = "/api/pty/\(escaped(id))"
        let data = try JSONValue.data(from: ["size": ["cols": cols, "rows": rows]])
        guard let request = makeRequest(
            "PUT",
            path: path,
            query: locationItems(directory),
            body: data
        ) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    func ptySocketRequest(id: String, directory: String, cursor: Int?) -> URLRequest? {
        var query = locationItems(directory)
        if let cursor {
            query.append(URLQueryItem(name: "cursor", value: String(cursor)))
        }

        let path = "/api/pty/\(escaped(id))/connect"
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let prefix = components.path.hasSuffix("/")
            ? String(components.path.dropLast())
            : components.path
        components.path = prefix + path
        components.queryItems = query.isEmpty ? nil : query
        components.scheme = baseURL.scheme?.lowercased() == "https" ? "wss" : "ws"

        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 30

        if !password.isEmpty {
            let raw = "\(username):\(password)"
            if let data = raw.data(using: .utf8) {
                request.setValue(
                    "Basic \(data.base64EncodedString())",
                    forHTTPHeaderField: "Authorization"
                )
            }
        }

        return request
    }

    // MARK: - Eventos

    func eventStreamRequest(types: [String]) -> URLRequest? {
        var query: [URLQueryItem] = []
        for type in types {
            query.append(URLQueryItem(name: "types", value: type))
        }

        guard var request = makeRequest("GET", path: "/api/event", query: query) else {
            return nil
        }
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 60 * 60
        return request
    }

    // MARK: - Utilidades

    private func escaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
}
