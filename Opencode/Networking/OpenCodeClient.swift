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

        let data = try await send(request)
        if let value = JSONValue.parse(data), value.objectValue != nil {
            return value
        }

        // Los servidores nuevos no tienen /api/info: responden 200 con la web
        // del servidor, que no es JSON. /api/health sí existe y confirma que se
        // llega al servidor.
        return try await health()
    }

    /// Estado mínimo del servidor, presente también en las versiones que ya no
    /// publican /api/info.
    func health() async throws -> JSONValue {
        guard let request = makeRequest("GET", path: "/api/health") else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        return try decodeJSON(try await send(request))
    }

    /// Carpeta de trabajo del propio servidor, la ubicación por defecto.
    func defaultDirectory() async throws -> String? {
        guard let request = makeRequest("GET", path: "/api/location") else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let directory = json["directory"]?.stringValue
            ?? json["data"]?["directory"]?.stringValue
        return directory?.isEmpty == false ? directory : nil
    }

    // MARK: - Sesiones

    func createSession(
        title: String?,
        directory: String,
        metadata: [String: Any]? = nil
    ) async throws -> ServerSession {
        var body: [String: Any] = [:]
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedTitle.isEmpty {
            body["title"] = trimmedTitle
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

    /// Sesiones que ya existen en el servidor, para reabrirlas desde la app.
    func sessions() async throws -> [ServerSession] {
        guard let request = makeRequest("GET", path: "/api/session") else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let values = json["data"]?.arrayValue ?? json.arrayValue ?? []
        return values.compactMap { ServerSession.parse($0) }
    }

    /// Borra una sesión del servidor (y sus sesiones hijas).
    func deleteSession(id: String) async throws {
        let path = "/api/session/\(escaped(id))"
        guard let request = makeRequest("DELETE", path: path) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    /// Cambia el título de una sesión en el servidor. Los servidores que no
    /// conocen la ruta responden 404/405: la pestaña conserva igualmente el
    /// nombre que eligió el usuario.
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
        // El servidor espera `decision` (`once`, `always` o `reject`); con
        // `reply` respondía 400 y la tarjeta de permiso no se cerraba nunca.
        let data = try JSONValue.data(from: ["decision": reply])
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    // MARK: - Catálogo del servidor

    /// Modelos de chat disponibles en la ubicación.
    func models(directory: String) async throws -> [ModelInfo] {
        guard let request = makeRequest("GET", path: "/api/model", query: locationItems(directory)) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let values = json["data"]?.arrayValue ?? json.arrayValue ?? []
        return values.compactMap(ModelInfo.parse)
    }

    /// Agentes que se pueden elegir para una sesión.
    func agents(directory: String) async throws -> [AgentInfo] {
        guard let request = makeRequest("GET", path: "/api/agent", query: locationItems(directory)) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let values = json["data"]?.arrayValue ?? json.arrayValue ?? []
        return values.compactMap(AgentInfo.parse)
    }

    /// Comandos de barra registrados en la ubicación, con su descripción.
    func commands(directory: String) async throws -> [SlashCommand] {
        guard let request = makeRequest("GET", path: "/api/command", query: locationItems(directory)) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }

        let json = try decodeJSON(try await send(request))
        let values = json["data"]?.arrayValue ?? json.arrayValue ?? []
        return values.compactMap(SlashCommand.parse)
    }

    /// Cambia el modelo (y su potencia) de los siguientes turnos de la sesión.
    func switchModel(sessionID: String, model: ModelRef) async throws {
        let path = "/api/session/\(escaped(sessionID))/model"
        let data = try JSONValue.data(from: ["model": model.payload])
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    /// Cambia el agente de los siguientes turnos de la sesión.
    func switchAgent(sessionID: String, agent: String) async throws {
        let path = "/api/session/\(escaped(sessionID))/agent"
        let data = try JSONValue.data(from: ["agent": agent])
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    /// Compacta la conversación de la sesión. Es un comando de OpenCode que no
    /// aparece en `/api/command`: tiene su propio endpoint.
    func compactSession(sessionID: String) async throws {
        let path = "/api/session/\(escaped(sessionID))/compact"
        let data = try JSONValue.data(from: Self.compactPayload())
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    /// Cuerpo de `POST /api/session/{id}/compact`. El esquema solo admite `id`
    /// y `delivery` (`additionalProperties: false`): con un `steer` booleano,
    /// que era lo que mandaba la app, el servidor respondía 400 y `/compact` no
    /// llegaba nunca. `steer` resume antes del siguiente paso del agente, que es
    /// lo que se espera al pedirlo a mano.
    static func compactPayload() -> [String: Any] {
        ["delivery": "steer"]
    }

    /// Ejecuta un comando de barra del servidor. `text` es la línea completa
    /// que escribió el usuario, con sus argumentos.
    func runCommand(sessionID: String, name: String, text: String) async throws {
        let path = "/api/session/\(escaped(sessionID))/command"
        let data = try JSONValue.data(from: ["name": name, "text": text])
        guard let request = makeRequest("POST", path: path, body: data) else {
            throw OpenCodeClientError.invalidConfiguration("La URL del servidor no es válida.")
        }
        _ = try await send(request)
    }

    // MARK: - Terminales

    func listPTYs(directory: String) async throws -> [PtyInfo] {
        let trimmed = directory.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            return try await listPTYsRequest(directory: trimmed)
        } catch {
            // Una carpeta que el servidor no puede abrir hace que responda 500.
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
            // El servidor responde 500 cuando la carpeta de la ubicación no
            // existe en su máquina (por ejemplo, una ruta guardada en otro
            // ordenador). Se reintenta sin ubicación: la terminal se abre en el
            // directorio del servidor y la pestaña usa el `cwd` que devuelve.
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

    // MARK: - Archivos

    /// Hijos directos de un directorio de la ubicación. `path` vacío lista la
    /// raíz de la ubicación (el directorio de la sesión).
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

    /// Contenido de un fichero relativo a la ubicación.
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

    /// Codifica cada segmento de la ruta sin tocar las barras.
    private func escapedPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trimmed
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { segment in
                String(segment).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(segment)
            }
            .joined(separator: "/")
    }

    /// Ticket de un solo uso para abrir el WebSocket del PTY. Los servidores
    /// nuevos lo exigen (403 sin él); los antiguos no tienen la ruta y se
    /// devuelve `nil` para conectar sin ticket.
    func ptyConnectTicket(id: String, directory: String) async -> String? {
        let path = "/api/pty/\(escaped(id))/connect-token"
        guard var request = makeRequest("POST", path: path, query: locationItems(directory)) else {
            return nil
        }

        // El servidor exige esta cabecera para distinguir la petición de la app
        // de la de un navegador; sin ella responde 403 y la conexión va sin
        // ticket, algo que las versiones nuevas no aceptan.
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

    // MARK: - Terminales persistentes

    /// Terminal interactiva de OpenCode 2.2: vive en el servidor dentro de una
    /// sesión y se abre por su propio WebSocket. Es la que funciona cuando
    /// `POST /api/pty` responde 500 (el PTY clásico está roto en 2.2).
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

    /// Terminales persistentes que siguen vivas en una sesión del servidor.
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

    /// Ticket de un solo uso para el WebSocket persistente. El servidor exige
    /// la cabecera `x-opencode-ticket`; sin ella responde 403.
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

    /// URL `ws(s)://` de un endpoint del servidor, con su autenticación básica.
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
