import Foundation

struct ServerSession: Hashable {
    var id: String
    var title: String?
    var updated: Double
    /// Agente y modelo que la sesión tiene elegidos en el servidor.
    var selection: SessionSelection = SessionSelection()
    /// Sesión que la app creó solo para que vivan dentro sus terminales
    /// persistentes. No es un chat y no se ofrece en «Sesiones del servidor».
    var isTerminalHost: Bool = false

    static func parse(_ value: JSONValue) -> ServerSession? {
        guard let id = value["id"]?.stringValue else { return nil }
        let metadata = value["metadata"]?.objectValue
        return ServerSession(
            id: id,
            title: value["title"]?.stringValue,
            updated: value["time"]?["updated"]?.doubleValue ?? 0,
            selection: SessionSelection.parse(value),
            isTerminalHost: metadata?["kind"]?.stringValue == "terminal"
        )
    }
}

struct PermissionRequest: Identifiable, Hashable {
    var id: String
    var sessionID: String
    var action: String
    var resources: [String]
    var message: String?

    static func parse(_ value: JSONValue, sessionID: String) -> PermissionRequest? {
        guard let id = value["id"]?.stringValue ?? value["requestID"]?.stringValue else { return nil }
        return PermissionRequest(
            id: id,
            sessionID: value["sessionID"]?.stringValue ?? sessionID,
            action: value["action"]?.stringValue ?? "acción",
            resources: value["resources"]?.arrayValue?.compactMap { $0.stringValue } ?? [],
            message: value["message"]?.stringValue
        )
    }
}

struct ChatMessage: Identifiable, Hashable {
    enum Role: String {
        case user
        case assistant
        case tool
        case system
    }

    var id: String
    var role: Role
    var text: String
    var timestamp: Date?
}

enum ChatStatus: Equatable {
    case unknown
    case idle
    case running
    case awaitingPermission
    case failed(String)

    var label: String {
        switch self {
        case .unknown:
            return "Sin estado"
        case .idle:
            return "En espera"
        case .running:
            return "Ejecutando"
        case .awaitingPermission:
            return "Pide permiso"
        case .failed(let message):
            return "Error: \(message)"
        }
    }

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var isAwaitingPermission: Bool {
        if case .awaitingPermission = self { return true }
        return false
    }
}

/// Convierte los mensajes proyectados por el servidor en algo que se pueda
/// mostrar sin saber todas las variantes del esquema.
enum ChatMessageParser {
    static func messages(from values: [JSONValue]) -> [ChatMessage] {
        values.compactMap { message(from: $0) }
    }

    static func messages(from data: Data) -> [ChatMessage] {
        guard let value = JSONValue.parse(data) else { return [] }
        return messages(from: value["data"]?.arrayValue ?? value.arrayValue ?? [])
    }

    static func message(from value: JSONValue) -> ChatMessage? {
        guard let id = value["id"]?.stringValue,
              let type = value["type"]?.stringValue
        else {
            return nil
        }

        let time = date(from: value)

        switch type {
        case "user", "synthetic":
            guard let text = value["text"]?.stringValue, !text.isEmpty else { return nil }
            return ChatMessage(id: id, role: .user, text: text, timestamp: time)

        case "assistant":
            let text = assistantText(value["content"])
            guard !text.isEmpty else { return nil }
            return ChatMessage(id: id, role: .assistant, text: text, timestamp: time)

        case "system":
            guard let text = value["text"]?.stringValue, !text.isEmpty else { return nil }
            return ChatMessage(id: id, role: .system, text: text, timestamp: time)

        case "shell":
            let command = value["command"]?.stringValue ?? ""
            let output = value["output"]?["content"]?.stringValue
                ?? value["output"]?.stringValue
                ?? ""
            let text = [command, output].filter { !$0.isEmpty }.joined(separator: "\n")
            guard !text.isEmpty else { return nil }
            return ChatMessage(id: id, role: .tool, text: text, timestamp: time)

        case "compaction":
            guard let summary = value["summary"]?.stringValue, !summary.isEmpty else { return nil }
            return ChatMessage(id: id, role: .system, text: "Compactación: \(summary)", timestamp: time)

        default:
            // idle, agent-switched, model-switched, location-switched y demás
            // mensajes de control no aportan nada al hilo visible.
            return nil
        }
    }

    static func assistantText(_ content: JSONValue?) -> String {
        guard let content else { return "" }

        if let object = content.objectValue {
            return partText(object)
        }

        if let array = content.arrayValue {
            return array
                .compactMap { partText($0.objectValue ?? [:]) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
        }

        return ""
    }

    private static func partText(_ part: [String: JSONValue]) -> String {
        switch part["type"]?.stringValue ?? "" {
        case "text":
            return part["text"]?.stringValue ?? ""

        case "reasoning":
            let text = part["text"]?.stringValue ?? ""
            return text.isEmpty ? "" : "Razonamiento: \(text)"

        case "tool":
            let name = part["name"]?.stringValue ?? "herramienta"
            let state = part["state"]

            if state?["status"]?.stringValue == "error" {
                let message = state?["error"]?["message"]?.stringValue ?? ""
                return "Herramienta \(name) falló\(message.isEmpty ? "" : ": \(message)")"
            }

            if let input = state?["input"]?.objectValue,
               let command = input["command"]?.stringValue {
                return "Herramienta \(name): \(command)"
            }

            return "Herramienta \(name)"

        default:
            return part["text"]?.stringValue ?? ""
        }
    }

    private static func date(from value: JSONValue) -> Date? {
        let ms = value["time"]?["created"]?.doubleValue
            ?? value["time"]?["completed"]?.doubleValue
        guard let ms, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }
}
