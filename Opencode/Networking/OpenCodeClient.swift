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
            if code == 401 {
                return "El servidor pide contraseña o sesión (401): escríbela en Ajustes o genera un enlace de conexión nuevo con «make v2-pair» y pégalo en la app."
            }
            if code == 404 {
                return "El servidor no reconoce esa dirección (404). Revisa que la URL sea la raíz del servidor; con Tailscale, genera un enlace de conexión nuevo con «make v2-pair», con su código, y pégalo en la app."
            }
            if code == 500 {
                return "El servidor falló al atender la petición (500). Si es al abrir una terminal, el servidor no pudo crear el proceso PTY."
            }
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

/// OpenCode v2 API client. All of the app's requests go through here: tabs
/// never store secrets or talk to the server on their own.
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

    // MARK: - Requests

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

    // MARK: - Server

    func serverInfo() async throws -> JSONValue {
        guard let request = makeRequest("GET", path: "/api/info") else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let data = try await send(request)
        if let value = JSONValue.parse(data), value.objectValue != nil {
            return value
        }

        // New servers have no /api/info: they answer 200 with the server's
        // web page, which is not JSON. /api/health does exist and confirms
        // the server is reachable.
        return try await health()
    }

    /// Minimal server status, present also in versions that no longer
    /// publish /api/info.
    func health() async throws -> JSONValue {
        guard let request = makeRequest("GET", path: "/api/health") else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        return try decodeJSON(try await send(request))
    }

    /// The server's own working folder, the default location.
    func defaultDirectory() async throws -> String? {
        guard let request = makeRequest("GET", path: "/api/location") else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let directory = json["directory"]?.stringValue
            ?? json["data"]?["directory"]?.stringValue
        return directory?.isEmpty == false ? directory : nil
    }

    // MARK: - Sessions

    /// Creates a session. `agent` and `model` are the session's selection from
    /// its first turn: `POST /api/session` takes them, so a new session starts
    /// with what was last used instead of the server's defaults. Without them
    /// the session has no selection and the server picks both.
    func createSession(
        title: String?,
        directory: String,
        agent: String? = nil,
        model: ModelRef? = nil,
        metadata: [String: Any]? = nil
    ) async throws -> ServerSession {
        var body: [String: Any] = [:]
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedTitle.isEmpty {
            body["title"] = trimmedTitle
        }

        let name = agent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty {
            body["agent"] = name
        }

        if let model {
            body["model"] = model.payload
        }

        let dir = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dir.isEmpty {
            body["location"] = ["directory": dir]
        }

        if let metadata, !metadata.isEmpty {
            body["metadata"] = metadata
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

    /// Sessions that already exist on the server, to reopen them from the app.
    func sessions() async throws -> [ServerSession] {
        guard let request = makeRequest("GET", path: "/api/session") else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let values = json["data"]?.arrayValue ?? json.arrayValue ?? []
        return values.compactMap { ServerSession.parse($0) }
    }

    /// Deletes a server session (and its child sessions).
    func deleteSession(id: String) async throws {
        let path = "/api/session/\(escaped(id))"
        guard let request = makeRequest("DELETE", path: path) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    /// Changes a session's title on the server. Servers that do not know the
    /// route answer 404/405: the tab still keeps the name the user chose.
    func renameSession(id: String, title: String) async throws {
        let path = "/api/session/\(escaped(id))"
        let data = try JSONValue.data(from: ["title": title])
        guard let request = makeRequest("PATCH", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    func messages(sessionID: String) async throws -> [JSONValue] {
        let path = "/api/session/\(escaped(sessionID))/message"
        // El hilo se pide de lo más nuevo a lo más viejo y con un tope: con
        // `order=asc` el tope se queda con los primeros mensajes y, en una
        // conversación larga, los nuevos no llegaban nunca. El parser los
        // ordena después como pasaron.
        let query = [
            URLQueryItem(name: "limit", value: "200"),
            URLQueryItem(name: "order", value: "desc")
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
        // The server expects `decision` (`once`, `always` or `reject`); with
        // `reply` it answered 400 and the permission card never closed.
        let data = try JSONValue.data(from: ["decision": reply])
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    // MARK: - Server catalogue

    /// Chat models available at the location.
    func models(directory: String) async throws -> [ModelInfo] {
        guard let request = makeRequest("GET", path: "/api/model", query: locationItems(directory)) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let values = json["data"]?.arrayValue ?? json.arrayValue ?? []
        return values.compactMap(ModelInfo.parse)
    }

    /// Agents registered at a location.
    ///
    /// `GET /api/agent` loads the catalogue of the folder it is asked for: the
    /// server reads the project's `.opencode/agent` (or `agents`) folder, the
    /// global one and its plugins, and answers with every agent it registered
    /// there —subagents and the hidden maintenance ones included—, leaving the
    /// one a session with no selection would use first. It never filters.
    func agents(directory: String) async throws -> [AgentInfo] {
        try await agents(location: locationItems(directory))
    }

    /// Agents registered at the server's own location, without asking for a
    /// folder. It is the list to merge with the one of the app's folder: a
    /// server only loads a project's agents for that project, so a folder the
    /// app has not opened can leave its agents out of the first list.
    func agents() async throws -> [AgentInfo] {
        try await agents(location: [])
    }

    private func agents(location: [URLQueryItem]) async throws -> [AgentInfo] {
        guard let request = makeRequest("GET", path: "/api/agent", query: location) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        return Self.agentList(json)
    }

    /// The agents of a `/api/agent` answer. They come in `data`; the servers
    /// that wrap them elsewhere (`agents`, or the array itself) are read too,
    /// so an answer in another shape does not leave the menu empty.
    static func agentList(_ json: JSONValue) -> [AgentInfo] {
        let values = json["data"]?.arrayValue
            ?? json["agents"]?.arrayValue
            ?? json["data"]?["agents"]?.arrayValue
            ?? json.arrayValue
            ?? []
        return values.compactMap(AgentInfo.parse)
    }

    /// Slash commands registered at the location, with their description.
    func commands(directory: String) async throws -> [SlashCommand] {
        guard let request = makeRequest("GET", path: "/api/command", query: locationItems(directory)) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let values = json["data"]?.arrayValue ?? json.arrayValue ?? []
        return values.compactMap(SlashCommand.parse)
    }

    /// Changes the model (and its power level) for the session's next turns.
    func switchModel(sessionID: String, model: ModelRef) async throws {
        let path = "/api/session/\(escaped(sessionID))/model"
        let data = try JSONValue.data(from: ["model": model.payload])
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    /// Changes the agent for the session's next turns.
    func switchAgent(sessionID: String, agent: String) async throws {
        let path = "/api/session/\(escaped(sessionID))/agent"
        let data = try JSONValue.data(from: ["agent": agent])
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    /// Compacts the session's conversation. It is an OpenCode command that
    /// does not appear in `/api/command`: it has its own endpoint.
    func compactSession(sessionID: String) async throws {
        let path = "/api/session/\(escaped(sessionID))/compact"
        let data = try JSONValue.data(from: Self.compactPayload())
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    /// Body of `POST /api/session/{id}/compact`. The schema only allows `id`
    /// and `delivery` (`additionalProperties: false`): with a boolean `steer`,
    /// which is what the app used to send, the server answered 400 and
    /// `/compact` never went through. `steer` summarizes before the agent's
    /// next step, which is what is expected when asking for it by hand.
    static func compactPayload() -> [String: Any] {
        ["delivery": "steer"]
    }

    /// Runs a server slash command. `text` is the full line the user typed,
    /// with its arguments.
    func runCommand(sessionID: String, name: String, text: String) async throws {
        let path = "/api/session/\(escaped(sessionID))/command"
        let data = try JSONValue.data(from: ["name": name, "text": text])
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    // MARK: - Terminals

    func listPTYs(directory: String) async throws -> [PtyInfo] {
        let trimmed = directory.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            return try await listPTYsRequest(directory: trimmed)
        } catch {
            // A folder the server cannot open makes it answer 500.
            guard !trimmed.isEmpty, let clientError = error as? OpenCodeClientError,
                  case .http(let code, _) = clientError, code >= 400
            else {
                throw error
            }
            return try await listPTYsRequest(directory: "")
        }
    }

    private func listPTYsRequest(directory: String) async throws -> [PtyInfo] {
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
        let trimmed = directory.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            return try await createPTYRequest(directory: trimmed, title: title)
        } catch {
            // The server answers 500 when the location's folder does not
            // exist on its machine (for example, a path saved on another
            // computer). It is retried without a location: the terminal opens
            // in the server's directory and the tab uses the `cwd` it returns.
            guard !trimmed.isEmpty, let clientError = error as? OpenCodeClientError,
                  case .http(let code, _) = clientError, code >= 400
            else {
                throw error
            }
            return try await createPTYRequest(directory: "", title: title)
        }
    }

    private func createPTYRequest(directory: String, title: String) async throws -> PtyInfo {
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

    // MARK: - Files

    /// Direct children of a location's directory. An empty `path` lists the
    /// location's root (the session's directory).
    func listFiles(path: String, directory: String) async throws -> [FileEntry] {
        var query = locationItems(directory)
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            query.append(URLQueryItem(name: "path", value: trimmed))
        }

        guard let request = makeRequest("GET", path: "/api/fs/list", query: query) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let values = json["data"]?.arrayValue ?? json.arrayValue ?? []
        return values.compactMap(FileEntry.parse)
    }

    /// Content of a file relative to the location.
    func readFile(path: String, directory: String) async throws -> String {
        let encoded = escapedPath(path)
        guard let request = makeRequest(
            "GET",
            path: "/api/fs/read/" + encoded,
            query: locationItems(directory)
        ) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let data = try await send(request)
        guard let text = String(data: data, encoding: .utf8) else {
            throw OpenCodeClientError.malformed("el fichero no es texto UTF-8")
        }
        return text
    }

    /// Encodes each path segment without touching the slashes.
    private func escapedPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trimmed
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { segment in
                String(segment).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(segment)
            }
            .joined(separator: "/")
    }

    /// Single-use ticket to open the PTY WebSocket. New servers require it
    /// (403 without it); old ones lack the route and `nil` is returned to
    /// connect without a ticket.
    func ptyConnectTicket(id: String, directory: String) async -> String? {
        let path = "/api/pty/\(escaped(id))/connect-token"
        guard var request = makeRequest("POST", path: path, query: locationItems(directory)) else {
            return nil
        }

        // The server requires this header to tell the app's request from a
        // browser's; without it it answers 403 and the connection goes
        // without a ticket, which new versions do not accept.
        request.setValue("1", forHTTPHeaderField: "x-opencode-ticket")

        do {
            let json = try decodeJSON(try await send(request))
            return json["data"]?["ticket"]?.stringValue
        } catch {
            return nil
        }
    }

    func ptySocketRequest(id: String, directory: String, cursor: Int?, ticket: String? = nil) -> URLRequest? {
        var query = locationItems(directory)
        if let cursor {
            query.append(URLQueryItem(name: "cursor", value: String(cursor)))
        }
        if let ticket, !ticket.isEmpty {
            query.append(URLQueryItem(name: "ticket", value: ticket))
        }

        return webSocketRequest(path: "/api/pty/\(escaped(id))/connect", query: query)
    }

    // MARK: - Persistent terminals

    /// OpenCode 2.2's interactive terminal: it lives on the server inside a
    /// session and is opened over its own WebSocket. It is the one that works
    /// when `POST /api/pty` answers 500 (the classic PTY is broken in 2.2).
    func createPersistentPTY(
        sessionID: String,
        directory: String,
        title: String,
        cols: Int,
        rows: Int
    ) async throws -> PtyInfo {
        var body: [String: Any] = [
            "title": title,
            "command": "/usr/bin/bash",
            "args": ["-l"],
            "env": ["TERM": "xterm-256color", "COLORTERM": "truecolor"],
            "size": ["cols": max(1, cols), "rows": max(1, rows)]
        ]

        let dir = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dir.isEmpty {
            body["cwd"] = dir
        }

        let data = try JSONValue.data(from: body)
        let path = "/api/experimental/session/\(escaped(sessionID))/terminal"
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        guard let info = json["data"], let pty = PtyInfo.parse(info) else {
            throw OpenCodeClientError.malformed("crear la terminal no devolvió una terminal")
        }
        return pty
    }

    /// Persistent terminals still alive in a server session.
    func persistentPTYs(sessionID: String) async throws -> [PtyInfo] {
        let path = "/api/experimental/session/\(escaped(sessionID))/terminal"
        guard let request = makeRequest("GET", path: path) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let values = json["data"]?.arrayValue ?? json.arrayValue ?? []
        return values.compactMap { PtyInfo.parse($0) }
    }

    func persistentPTY(id: String) async throws -> PtyInfo {
        let path = "/api/experimental/persistent-pty/\(escaped(id))"
        guard let request = makeRequest("GET", path: path) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        guard let info = json["data"], let pty = PtyInfo.parse(info) else {
            throw OpenCodeClientError.malformed("la terminal no existe")
        }
        return pty
    }

    func deletePersistentPTY(id: String) async throws {
        let path = "/api/experimental/persistent-pty/\(escaped(id))"
        guard let request = makeRequest("DELETE", path: path) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    func resizePersistentPTY(id: String, cols: Int, rows: Int) async throws {
        let path = "/api/experimental/persistent-pty/\(escaped(id))"
        let data = try JSONValue.data(from: ["size": ["cols": cols, "rows": rows]])
        guard let request = makeRequest("PUT", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    /// Single-use ticket for the persistent WebSocket. The server requires the
    /// `x-opencode-ticket` header; without it it answers 403.
    func persistentPTYTicket(id: String) async -> String? {
        let path = "/api/experimental/persistent-pty/\(escaped(id))/connect-token"
        guard var request = makeRequest("POST", path: path) else { return nil }
        request.setValue("1", forHTTPHeaderField: "x-opencode-ticket")

        do {
            let json = try decodeJSON(try await send(request))
            return json["data"]?["ticket"]?.stringValue
        } catch {
            return nil
        }
    }

    func persistentPTYSocketRequest(
        id: String,
        cursor: Int?,
        ticket: String? = nil
    ) -> URLRequest? {
        var query: [URLQueryItem] = []
        if let cursor {
            query.append(URLQueryItem(name: "cursor", value: String(cursor)))
        }
        if let ticket, !ticket.isEmpty {
            query.append(URLQueryItem(name: "ticket", value: ticket))
        }

        return webSocketRequest(
            path: "/api/experimental/persistent-pty/\(escaped(id))/connect",
            query: query
        )
    }

    /// `ws(s)://` URL of a server endpoint, with its basic authentication.
    private func webSocketRequest(path: String, query: [URLQueryItem]) -> URLRequest? {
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

    // MARK: - Events

    /// The event stream filtered to `types`. The server only accepts the event
    /// names it knows (an invented one answers 400 and the app was left without
    /// events), and `types` goes repeated —not as a list or `types[]`—.
    func eventStreamRequest(types: [String]) -> URLRequest? {
        var query: [URLQueryItem] = []
        for type in types {
            query.append(URLQueryItem(name: "types", value: type))
        }
        return eventStreamRequest(query: query)
    }

    /// The event stream without a filter: everything the server sends, which
    /// the app already sorts out as it arrives. It is what is used when a
    /// server does not accept the list of `types` (it answers 400).
    func eventStreamRequest() -> URLRequest? {
        eventStreamRequest(query: [])
    }

    private func eventStreamRequest(query: [URLQueryItem]) -> URLRequest? {
        guard var request = makeRequest("GET", path: "/api/event", query: query) else {
            return nil
        }
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 60 * 60
        return request
    }

    // MARK: - Utilities

    private func escaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
}
