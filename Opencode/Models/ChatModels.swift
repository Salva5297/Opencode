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

/// Un paso de un mensaje: lo que el agente piensa, la herramienta que llama y
/// el texto que contesta. La vista los pinta por separado para que el proceso
/// se pueda plegar y la respuesta quede siempre a la vista.
struct ChatBlock: Identifiable, Hashable {
    enum Kind: String, Hashable {
        /// Texto de la respuesta.
        case text
        /// Razonamiento del agente.
        case reasoning
        /// Llamada a una herramienta con su entrada y su salida.
        case tool
        /// Comando de shell del servidor.
        case shell
        /// Aviso del sistema o compactación.
        case note
    }

    enum Status: Hashable {
        case running
        case done
        case failed(String)
    }

    var id: String
    var kind: Kind
    var title: String
    var body: String
    var status: Status = .done
    /// Cuándo empezó el paso y cuándo llegó su último cambio, cuando el
    /// servidor los publica.
    var startedAt: Date?
    var updatedAt: Date?
    /// Lo que la herramienta dice de su avance: líneas leídas, porcentaje, un
    /// mensaje suelto.
    var progress: String?
    /// El servidor todavía está escribiendo esta parte (`state.status` vale
    /// `streaming`): se pinta como en curso aunque falte su entrada completa.
    var isStreaming: Bool = false

    var isRunning: Bool {
        if case .running = status { return true }
        return false
    }

    var isFailed: Bool {
        if case .failed = status { return true }
        return false
    }

    /// El paso ya no trabaja: la vista lo pliega sola. Mientras trabaja se
    /// queda desplegado.
    var isFinished: Bool { !isRunning }
}

struct ChatMessage: Identifiable, Hashable {
    enum Role: String {
        case user
        case assistant
        case tool
        case system
    }

    /// Cómo va una compactación de la conversación (`type: "compaction"`). El
    /// servidor la escribe en el hilo con su propio estado, así que se puede
    /// enseñar el resumen en marcha y decir por qué falló.
    enum Compaction: Hashable {
        case running
        case completed
        case failed(String)

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }
    }

    var id: String
    var role: Role
    var text: String
    var timestamp: Date?
    /// El mensaje partido en pasos. Vacío en los que no se dividen.
    var blocks: [ChatBlock] = []
    /// El servidor ya cerró el mensaje (`time.completed`).
    var isFinished: Bool = true
    /// Solo en las compactaciones: su estado en el servidor.
    var compaction: Compaction?

    /// La respuesta: solo el texto, sin el proceso que lo produjo.
    var answer: String {
        blocks
            .filter { $0.kind == .text }
            .map(\.body)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }

    /// El proceso: razonamiento, herramientas y shell, en su orden.
    var steps: [ChatBlock] {
        blocks.filter { $0.kind != .text }
    }

    /// Hay algún paso trabajando ahora mismo.
    var hasRunningStep: Bool {
        blocks.contains(where: \.isRunning)
    }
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

/// Lo que el propio hilo dice del trabajo del agente, sin depender de los
/// avisos del servidor.
enum ChatRunState {
    /// El turno terminó: el último mensaje no es del usuario y el del agente
    /// está cerrado, sin ningún paso en marcha. Una compactación en marcha
    /// también cuenta como trabajo del agente: el turno sigue vivo.
    static func isFinished(_ messages: [ChatMessage]) -> Bool {
        guard let last = messages.last, last.role != .user else { return false }
        if last.hasRunningStep { return false }
        guard let assistant = messages.last(where: { $0.role == .assistant }) else {
            return false
        }
        return assistant.isFinished && !assistant.hasRunningStep
    }
}

/// Cuánto contexto lleva la conversación: lo que el último turno del agente
/// metió en el modelo y lo que cabe en él.
struct ChatContextUsage: Equatable {
    var used: Int
    var limit: Int?

    /// Lo que queda por usar, cuando el servidor publica el tope.
    var remaining: Int? {
        guard let limit else { return nil }
        return max(0, limit - used)
    }

    /// Proporción usada, de 0 a 1.
    var fraction: Double? {
        guard let limit, limit > 0 else { return nil }
        return min(1, Double(used) / Double(limit))
    }

    var percent: Int? {
        fraction.map { Int(($0 * 100).rounded()) }
    }

    /// Número corto para la cabecera: `816`, `24,3k` o `200k`.
    static func short(_ tokens: Int) -> String {
        guard tokens >= 1000 else { return "\(max(0, tokens))" }
        let thousands = Double(tokens) / 1000
        guard thousands < 100 else { return String(format: "%.0fk", thousands) }

        let number = String(format: "%.1f", thousands)
        let text = AppLanguage.current.isEnglish
            ? number
            : number.replacingOccurrences(of: ".", with: ",")
        return text + "k"
    }
}

enum ChatContextReader {
    /// Tokens que ocupa el contexto: la entrada que el agente mandó al modelo
    /// más lo que escribió. La caché leída ya era contexto y la escrita va
    /// dentro de la entrada, así que no se cuentan aparte.
    ///
    /// Se cuenta desde la última compactación, que reinicia el contexto: justo
    /// después de una, lo que queda es su resumen y se estima con sus
    /// caracteres (unas cuatro letras por token).
    static func usedTokens(from values: [JSONValue]) -> Int? {
        func time(_ value: JSONValue) -> Double {
            value["time"]?["created"]?.doubleValue ?? 0
        }

        let compaction = values
            .filter { $0["type"]?.stringValue == "compaction" }
            .max { time($0) < time($1) }
        let cutoff = compaction.map(time) ?? 0

        let assistant = values
            .filter { $0["type"]?.stringValue == "assistant" }
            .filter { time($0) >= cutoff }
            .max { time($0) < time($1) }

        if let tokens = assistant?["tokens"] {
            let input = tokens["input"]?.intValue ?? 0
            let cached = tokens["cache"]?["read"]?.intValue ?? 0
            let output = tokens["output"]?.intValue ?? 0
            let used = input + cached + output
            if used > 0 { return used }
        }

        if let summary = compaction?["summary"]?.stringValue, !summary.isEmpty {
            return max(1, summary.count / 4)
        }

        return nil
    }
}

/// Convierte los mensajes proyectados por el servidor en algo que se pueda
/// mostrar sin saber todas las variantes del esquema.
enum ChatMessageParser {
    static func messages(from values: [JSONValue]) -> [ChatMessage] {
        let parsed: [(index: Int, message: ChatMessage)] = values.enumerated().compactMap { offset, value in
            guard let message = message(from: value) else { return nil }
            return (offset, message)
        }
        return ordered(parsed)
    }

    static func messages(from data: Data) -> [ChatMessage] {
        guard let value = JSONValue.parse(data) else { return [] }
        return messages(from: value["data"]?.arrayValue ?? value.arrayValue ?? [])
    }

    /// El hilo siempre se lee de arriba abajo como ocurrió: primero el prompt y
    /// después el trabajo del agente. El servidor no siempre respeta
    /// `order=asc`, así que se ordena aquí por hora de creación y, cuando dos
    /// mensajes comparten hora, el del usuario va antes que la respuesta.
    private static func ordered(
        _ parsed: [(index: Int, message: ChatMessage)]
    ) -> [ChatMessage] {
        guard parsed.count > 1 else { return parsed.map { $0.message } }

        // Los mensajes sin hora heredan la del anterior para no romper el hilo
        // cuando el servidor omite `time`.
        var keys: [Date] = []
        var last = Date(timeIntervalSince1970: 0)
        for item in parsed {
            let key = item.message.timestamp ?? last
            keys.append(key)
            last = key
        }

        let keyed = parsed.enumerated().map { position, item in
            (
                key: keys[position],
                rank: rank(item.message.role),
                position: item.index,
                message: item.message
            )
        }

        return keyed.sorted { lhs, rhs in
            if lhs.key != rhs.key { return lhs.key < rhs.key }
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.position < rhs.position
        }.map { $0.message }
    }

    /// Solo separa al usuario del agente: ante la misma hora, el prompt va
    /// antes que la respuesta. Los demás mensajes conservan su orden.
    private static func rank(_ role: ChatMessage.Role) -> Int {
        switch role {
        case .user:
            return 0
        case .assistant:
            return 1
        case .tool, .system:
            return 2
        }
    }

    static func message(from value: JSONValue) -> ChatMessage? {
        guard let id = value["id"]?.stringValue,
              let type = value["type"]?.stringValue
        else {
            return nil
        }

        let time = date(from: value)
        let finished = (value["time"]?["completed"]?.doubleValue ?? 0) > 0

        switch type {
        case "user", "synthetic":
            guard let text = value["text"]?.stringValue, !text.isEmpty else { return nil }
            return ChatMessage(id: id, role: .user, text: text, timestamp: time)

        case "assistant":
            let blocks = assistantBlocks(value["content"], messageID: id, finished: finished)
            guard !blocks.isEmpty else { return nil }
            return ChatMessage(
                id: id,
                role: .assistant,
                text: assistantText(value["content"]),
                timestamp: time,
                blocks: blocks,
                isFinished: finished
            )

        case "system":
            guard let text = value["text"]?.stringValue, !text.isEmpty else { return nil }
            return ChatMessage(
                id: id,
                role: .system,
                text: text,
                timestamp: time,
                blocks: [ChatBlock(id: "\(id)-0", kind: .note, title: "system", body: text)]
            )

        case "shell":
            let command = value["command"]?.stringValue ?? ""
            let output = value["output"]?["content"]?.stringValue
                ?? value["output"]?.stringValue
                ?? ""
            let text = [command, output].filter { !$0.isEmpty }.joined(separator: "\n")
            guard !text.isEmpty else { return nil }
            return ChatMessage(
                id: id,
                role: .tool,
                text: text,
                timestamp: time,
                blocks: [ChatBlock(id: "\(id)-0", kind: .shell, title: "shell", body: text)]
            )

        case "compaction":
            // La compactación se queda en el hilo también mientras resume y
            // cuando falla: antes se descartaba si no traía ya el resumen, así
            // que `/compact` parecía no enviarse.
            let summary = value["summary"]?.stringValue ?? ""
            let failure = value["error"]?["message"]?.stringValue
            let status = value["status"]?.stringValue ?? "completed"

            let state: ChatMessage.Compaction
            let blockStatus: ChatBlock.Status
            let text: String

            switch status {
            case "running":
                state = .running
                blockStatus = .running
                text = summary.isEmpty
                    ? "Compactando la conversación…"
                    : "Compactación: \(summary)"
            case "failed":
                state = .failed(failure ?? "")
                blockStatus = .failed(failure ?? "")
                text = failure?.isEmpty == false
                    ? "La compactación falló: \(failure ?? "")"
                    : "La compactación falló"
            default:
                state = .completed
                blockStatus = .done
                text = summary.isEmpty
                    ? "Conversación compactada"
                    : "Compactación: \(summary)"
            }

            // El bloque lleva el resumen; en una compactación fallada o sin
            // resumen, lleva lo que dice el mensaje, para que al desplegarlo se
            // lea qué pasó y no un bloque vacío.
            let body = summary.isEmpty && !state.isRunning ? text : summary

            return ChatMessage(
                id: id,
                role: .system,
                text: text,
                timestamp: time,
                blocks: [
                    ChatBlock(
                        id: "\(id)-0",
                        kind: .note,
                        title: "compaction",
                        body: body,
                        status: blockStatus
                    )
                ],
                isFinished: !state.isRunning,
                compaction: state
            )

        default:
            // idle, agent-switched, model-switched, location-switched y demás
            // mensajes de control no aportan nada al hilo visible.
            return nil
        }
    }

    /// Parte el contenido del mensaje del agente en pasos: razonamiento,
    /// herramientas y texto.
    static func assistantBlocks(
        _ content: JSONValue?,
        messageID: String,
        finished: Bool
    ) -> [ChatBlock] {
        guard let content else { return [] }

        let parts: [[String: JSONValue]]
        if let object = content.objectValue {
            parts = [object]
        } else if let array = content.arrayValue {
            parts = array.compactMap { $0.objectValue }
        } else {
            parts = []
        }

        var blocks: [ChatBlock] = []

        for (index, part) in parts.enumerated() {
            let id = part["id"]?.stringValue ?? "\(messageID)-\(index)"
            let text = part["text"]?.stringValue ?? ""

            switch part["type"]?.stringValue ?? "" {
            case "tool":
                blocks.append(toolBlock(part, id: id, finished: finished))

            case "reasoning":
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                blocks.append(ChatBlock(id: id, kind: .reasoning, title: "reasoning", body: text))

            default:
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                blocks.append(ChatBlock(id: id, kind: .text, title: "text", body: text))
            }
        }

        // Mientras el mensaje siga abierto, el último paso escrito es el que se
        // está componiendo: muestra el símbolo de carga. Un tool en curso ya se
        // pinta solo, por su estado.
        if !finished, let last = blocks.indices.last,
           blocks[last].kind == .text || blocks[last].kind == .reasoning {
            blocks[last].status = .running
        }

        return blocks
    }

    private static func toolBlock(
        _ part: [String: JSONValue],
        id: String,
        finished: Bool
    ) -> ChatBlock {
        let name = part["tool"]?.stringValue
            ?? part["name"]?.stringValue
            ?? "herramienta"
        let state = part["state"]

        var lines = inputLines(state?["input"])
        if let progress = ToolPresentation.progress(state?["metadata"]) {
            lines.append(progress)
        }
        if let output = outputText(state?["output"]) {
            lines.append(output)
        }

        // El estado que manda el servidor mientras escribe una llamada es
        // `streaming`: el paso está en curso, no terminado. Antes caía en el
        // caso por defecto y se pintaba con su marca de terminado y plegado.
        let raw = (state?["status"]?.stringValue ?? "").lowercased()
        let status: ChatBlock.Status
        var isStreaming = false

        switch raw {
        case "error", "failed", "failure":
            status = .failed(state?["error"]?["message"]?.stringValue ?? "")
        case "pending", "queued", "running", "started", "streaming", "in_progress":
            status = .running
            isStreaming = raw == "streaming"
        case "completed", "complete", "success", "done", "finished":
            status = .done
        default:
            // Sin estado conocido: si el mensaje sigue abierto, el paso es el
            // que se está componiendo; si ya se cerró, quedó terminado.
            status = finished ? .done : .running
        }

        let started = milliseconds(state?["time"]?["start"] ?? state?["time"]?["created"])
        let updated = milliseconds(state?["time"]?["end"] ?? state?["time"]?["updated"])

        return ChatBlock(
            id: id,
            kind: .tool,
            title: name,
            body: lines.joined(separator: "\n"),
            status: status,
            startedAt: started,
            updatedAt: updated,
            progress: ToolPresentation.progress(state?["metadata"]),
            isStreaming: isStreaming
        )
    }

    private static func milliseconds(_ value: JSONValue?) -> Date? {
        guard let value = value?.doubleValue, value > 0 else { return nil }
        return Date(timeIntervalSince1970: value / 1000)
    }

    /// Lo que la herramienta recibió, en una línea: el comando o la ruta. Si la
    /// entrada llega a medias —`state.input` es el JSON que se está
    /// escribiendo—, se enseña tal cual y no se intenta leer.
    private static func inputLines(_ input: JSONValue?) -> [String] {
        guard let input else { return [] }

        if let text = input.stringValue {
            let collapsed = ToolPresentation.collapsed(text)
            return collapsed.isEmpty ? [] : [collapsed]
        }

        guard let object = input.objectValue else { return [] }

        let preferred = [
            "command", "filePath", "path", "pattern", "query", "url", "description", "prompt"
        ]

        for key in preferred {
            if let value = object[key]?.stringValue, !value.isEmpty {
                return [key == "command" ? "$ \(value)" : "\(key): \(value)"]
            }
        }

        for key in object.keys.sorted() {
            if let value = object[key]?.stringValue, !value.isEmpty {
                return ["\(key): \(value)"]
            }
        }

        return []
    }

    private static func outputText(_ value: JSONValue?) -> String? {
        guard let value else { return nil }
        if let text = value.stringValue, !text.isEmpty { return text }
        if let text = value["content"]?.stringValue, !text.isEmpty { return text }
        if let text = value["text"]?.stringValue, !text.isEmpty { return text }
        return nil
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
            let name = part["tool"]?.stringValue
                ?? part["name"]?.stringValue
                ?? "herramienta"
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
