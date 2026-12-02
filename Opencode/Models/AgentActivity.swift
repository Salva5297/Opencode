import Foundation

// MARK: - Estado del turno

/// Lo que el agente está haciendo en este instante. Sale de los eventos del
/// servidor (`/api/event`), no del hilo: `/message` llega por sondeo y siempre
/// va por detrás. Es lógica pura —sin SwiftUI ni red— y se prueba con fixtures
/// grabados del servidor.
struct AgentActivity: Equatable {
    enum Phase: Equatable {
        case idle
        case starting
        case thinking
        case writing
        case preparingTool(String)
        case runningTool(String)
        case waitingPermission(String)
        case waitingForm
        case compacting
        case retrying(attempt: Int, at: Date, message: String)
        case finishing
        case failed(String)
        case interrupted(String)
    }

    var agent: String?
    var model: ModelRef?
    var messageID: String?
    var startedAt: Date?
    var lastEventAt: Date?
    var detail: String = ""
    var progress: String?
    var tokens: Int?
    var filesChanged: [String] = []

    /// Lo que el turno ha hecho hasta ahora, en marcas. La fase se deduce de
    /// ellas: así nunca quedan dos estados contradictorios.
    var signals = Signals()
    /// Último `ordinal` visto en cada flujo (texto, razonamiento), para
    /// descartar los trozos que llegan tarde o repetidos.
    var ordinals: [String: Int] = [:]

    var phase: Phase { signals.phase }

    /// El turno sigue trabajando. Con esto falso no hay barra ni paso en curso.
    var isActive: Bool { phase.isActive }

    /// Marcas internas del turno. La precedencia la fija `phase`.
    struct Signals: Equatable {
        var starting = false
        var thinking = false
        var writing = false
        var preparingTool: String?
        var runningTool: String?
        var permission: String?
        var form = false
        var compacting = false
        var retrying: Retry?
        var finishing = false
        var failure: Failure?

        struct Retry: Equatable {
            var attempt: Int
            var at: Date
            var message: String
        }

        enum Failure: Equatable {
            case failed(String)
            case interrupted(String)
        }

        /// Precedencia: permiso o formulario, error, compactación, reintento,
        /// herramienta en curso, herramienta preparándose, respuesta,
        /// razonamiento, arranque.
        var phase: AgentActivity.Phase {
            if let permission { return .waitingPermission(permission) }
            if form { return .waitingForm }
            if let failure {
                switch failure {
                case .failed(let message): return .failed(message)
                case .interrupted(let message): return .interrupted(message)
                }
            }
            if compacting { return .compacting }
            if let retrying {
                return .retrying(
                    attempt: retrying.attempt,
                    at: retrying.at,
                    message: retrying.message
                )
            }
            if let runningTool { return .runningTool(runningTool) }
            if let preparingTool { return .preparingTool(preparingTool) }
            if writing { return .writing }
            if thinking { return .thinking }
            if finishing { return .finishing }
            if starting { return .starting }
            return .idle
        }
    }
}

extension AgentActivity.Phase {
    /// Estados en los que el turno sigue vivo. Un fallo o un corte se quedan
    /// fuera: la barra los enseña un momento y se recoge.
    var isActive: Bool {
        switch self {
        case .idle, .failed, .interrupted:
            return false
        default:
            return true
        }
    }

    /// Herramienta que se está preparando o ejecutando, si la hay.
    var toolName: String? {
        switch self {
        case .preparingTool(let name), .runningTool(let name):
            return name
        default:
            return nil
        }
    }

    var isWaitingPermission: Bool {
        if case .waitingPermission = self { return true }
        return false
    }

    var isWaitingForm: Bool {
        if case .waitingForm = self { return true }
        return false
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }

    var isInterrupted: Bool {
        if case .interrupted = self { return true }
        return false
    }

    /// Tono con el que la barra pinta la fase.
    var tone: Tone {
        switch self {
        case .waitingPermission, .waitingForm, .retrying, .compacting:
            return .warning
        case .failed:
            return .error
        case .interrupted:
            return .muted
        case .finishing:
            return .success
        default:
            return .neutral
        }
    }

    enum Tone {
        case neutral
        case success
        case warning
        case error
        case muted
    }

    /// Símbolo de SF Symbols de la fase.
    var symbol: String {
        switch self {
        case .idle:
            return "circle"
        case .starting:
            return "bolt.horizontal"
        case .thinking:
            return "brain"
        case .writing:
            return "pencil.line"
        case .preparingTool:
            return "terminal"
        case .runningTool:
            return "terminal.fill"
        case .waitingPermission:
            return "lock"
        case .waitingForm:
            return "list.bullet.rectangle"
        case .compacting:
            return "rectangle.compress.vertical"
        case .retrying:
            return "arrow.clockwise"
        case .finishing:
            return "checkmark"
        case .failed:
            return "exclamationmark.triangle.fill"
        case .interrupted:
            return "stop.fill"
        }
    }
}

// MARK: - Texto de la fase

extension AgentActivity {
    /// Lo que la cabecera, la barra y la pestaña dicen del turno, en el idioma
    /// de la app: la fase, no solo «running».
    var title: String {
        switch phase {
        case .idle:
            return L("En espera", "Idle")
        case .starting:
            return L("Preparando", "Starting")
        case .thinking:
            return L("Razonando", "Thinking")
        case .writing:
            return L("Escribiendo respuesta", "Writing")
        case .preparingTool(let name):
            return L("Preparando \(name)", "Preparing \(name)")
        case .runningTool(let name):
            return L("\(name) en curso", "\(name) running")
        case .waitingPermission:
            return L("Esperando permiso", "Waiting for permission")
        case .waitingForm:
            return L("Esperando formulario", "Waiting for a form")
        case .compacting:
            return L("Compactando contexto", "Compacting context")
        case .retrying(let attempt, _, _):
            return L("Reintento \(attempt)", "Retry \(attempt)")
        case .finishing:
            return L("Cerrando turno", "Finishing")
        case .failed:
            return L("Error", "Error")
        case .interrupted:
            return L("Detenido", "Interrupted")
        }
    }
}

// MARK: - Paso en curso

/// Un paso que está llegando por el flujo de eventos y que el hilo todavía no
/// trae. Se pinta encima del mensaje del servidor mientras el turno corre.
struct LivePart: Identifiable, Equatable {
    enum Kind: Equatable {
        case text
        case reasoning
        case tool
    }

    let id: String
    var kind: Kind
    var title: String?
    var text: String
    var status: ChatBlock.Status
    var startedAt: Date?
    var updatedAt: Date?
    /// El flujo ya cerró la parte; lo que falte lo pondrá el hilo.
    var isFinal: Bool = false

    init(
        id: String,
        kind: Kind,
        title: String? = nil,
        text: String = "",
        status: ChatBlock.Status = .running,
        startedAt: Date? = nil,
        updatedAt: Date? = nil,
        isFinal: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.text = text
        self.status = status
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.isFinal = isFinal
    }

    var blockKind: ChatBlock.Kind {
        switch kind {
        case .text: return .text
        case .reasoning: return .reasoning
        case .tool: return .tool
        }
    }

    var block: ChatBlock {
        ChatBlock(
            id: id,
            kind: blockKind,
            title: title ?? (kind == .reasoning ? "reasoning" : "text"),
            body: text,
            status: status,
            startedAt: startedAt,
            updatedAt: updatedAt,
            isStreaming: !isFinal
        )
    }
}

// MARK: - Cómo se enseña cada herramienta

/// Lo que se ve de una herramienta en una línea: el comando, la ruta o el
/// patrón. Hay un mapa para las conocidas y un respaldo genérico.
enum ToolPresentation {
    private static let preferred: [String: [String]] = [
        "bash": ["command"],
        "shell": ["command"],
        "read": ["filePath", "path"],
        "write": ["filePath", "path"],
        "edit": ["filePath", "path"],
        "patch": ["filePath", "path", "diff"],
        "grep": ["pattern"],
        "glob": ["pattern"],
        "webfetch": ["url"],
        "fetch": ["url"],
        "websearch": ["query"],
        "task": ["description", "prompt"],
        "todowrite": ["todos"]
    ]

    private static let generic = [
        "command", "filePath", "path", "pattern", "query", "url", "description", "prompt"
    ]

    /// El detalle de la llamada: `$ ls`, la ruta, el patrón o la URL. Si la
    /// entrada llega a medias (JSON incompleto), se enseña tal cual.
    static func detail(tool: String, input: JSONValue?) -> String {
        guard let input else { return "" }

        if let text = input.stringValue {
            return collapsed(text)
        }

        guard let object = input.objectValue else { return "" }

        let keys = (preferred[tool.lowercased()] ?? []) + generic
        for key in keys {
            guard let value = object[key], value != .null else { continue }

            if let text = value.stringValue, !text.isEmpty {
                let line = collapsed(text)
                return key == "command" ? "$ " + line : line
            }

            if let values = value.arrayValue, !values.isEmpty {
                return "\(values.count)"
            }
        }

        return ""
    }

    /// Una entrada a medias puede traer saltos de línea; en la barra se ve una
    /// sola línea.
    static func collapsed(_ text: String) -> String {
        text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// El progreso que publica la herramienta: líneas leídas, porcentaje o un
    /// mensaje suelto.
    static func progress(_ value: JSONValue?) -> String? {
        guard let value else { return nil }
        if let text = value.stringValue {
            let line = collapsed(text)
            return line.isEmpty ? nil : line
        }
        guard let object = value.objectValue else { return nil }

        for key in ["message", "status", "detail", "step", "lines", "percent", "progress"] {
            guard let inner = object[key] else { continue }
            if let text = inner.stringValue, !text.isEmpty { return collapsed(text) }
            if let number = inner.doubleValue {
                return key == "percent" ? "\(Int(number)) %" : "\(Int(number))"
            }
        }
        return nil
    }

    /// La salida de una herramienta, sin dejarla crecer sin freno: el texto
    /// entero está en el hilo que llega por sondeo.
    static func output(_ value: JSONValue?, limit: Int = 2_000) -> String {
        var text = value?.stringValue
            ?? value?["content"]?.stringValue
            ?? value?["text"]?.stringValue
            ?? ""

        if text.isEmpty, let object = value?.objectValue {
            text = object["content"]?.stringValue ?? object["text"]?.stringValue ?? ""
        }

        return text.count > limit ? String(text.suffix(limit)) : text
    }

    /// Las últimas líneas de la salida: lo que se ve mientras el comando corre.
    static func tail(_ text: String, lines: Int = 12) -> String {
        guard lines > 0 else { return "" }
        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard all.count > lines else { return text }
        return all.suffix(lines).joined(separator: "\n")
    }
}

// MARK: - Mezcla con el hilo

/// Pone los pasos del flujo encima del mensaje del agente que todavía está
/// abierto en el servidor. El hilo manda: si ya está cerrado, el flujo se tira.
enum ChatOverlay {
    static func merge(
        _ messages: [ChatMessage],
        live: [LivePart],
        active: Bool,
        messageID: String? = nil
    ) -> [ChatMessage] {
        guard active, !live.isEmpty else { return messages }

        if let index = messages.lastIndex(where: { $0.role == .assistant && !$0.isFinished }) {
            var message = messages[index]
            message.blocks = mergeBlocks(message.blocks, live)
            message.isFinished = false

            var result = messages
            result[index] = message
            return result
        }

        // El hilo todavía no trae el mensaje del turno. Se pinta lo que ya
        // llegó por el flujo con el id del servidor, para que al aparecer el
        // mensaje de verdad lo sustituya en su sitio y no se duplique.
        guard let messageID, !messageID.isEmpty,
              !messages.contains(where: { $0.id == messageID }),
              live.contains(where: { !$0.text.isEmpty || $0.kind == .tool })
        else {
            return messages
        }

        var result = messages
        result.append(
            ChatMessage(
                id: messageID,
                role: .assistant,
                text: live
                    .filter { $0.kind == .text }
                    .map(\.text)
                    .joined(separator: "\n\n"),
                timestamp: live.first?.startedAt,
                blocks: live.map(\.block),
                isFinished: false
            )
        )
        return result
    }

    /// El mensaje del agente ya está cerrado: el flujo sobra.
    static func isSettled(_ messages: [ChatMessage]) -> Bool {
        guard let last = messages.last(where: { $0.role == .assistant }) else { return false }
        return last.isFinished
    }

    static func mergeBlocks(_ blocks: [ChatBlock], _ live: [LivePart]) -> [ChatBlock] {
        var result = blocks
        var seenText = 0
        var seenReasoning = 0

        for part in live {
            switch part.kind {
            case .text, .reasoning:
                let ordinal = part.kind == .text ? seenText : seenReasoning
                if part.kind == .text { seenText += 1 } else { seenReasoning += 1 }

                if let index = result.firstIndex(where: { $0.id == part.id }) {
                    result[index] = combine(result[index], with: part)
                    continue
                }

                // El hilo y el flujo numeran las partes igual: la n-ésima del
                // flujo es la n-ésima del mensaje.
                let kind: ChatBlock.Kind = part.kind == .text ? .text : .reasoning
                if let index = position(of: kind, n: ordinal, in: result) {
                    result[index] = combine(result[index], with: part)
                } else if !part.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    result.append(part.block)
                }

            case .tool:
                if let index = result.lastIndex(where: { $0.id == part.id }) {
                    result[index] = combine(result[index], with: part)
                } else if let index = result.lastIndex(where: {
                    $0.kind == .tool && $0.title == part.title && $0.isRunning
                }) {
                    result[index] = combine(result[index], with: part)
                } else if !part.text.isEmpty || !part.isFinal {
                    result.append(part.block)
                }
            }
        }

        return result
    }

    /// El bloque del servidor con lo que sabe el flujo. Gana el cuerpo más
    /// largo: el servidor puede llevar más texto y el flujo más herramienta.
    private static func combine(_ block: ChatBlock, with part: LivePart) -> ChatBlock {
        var block = block
        if part.text.count > block.body.count {
            block.body = part.text
        }
        if block.body.isEmpty, !part.text.isEmpty {
            block.body = part.text
        }
        block.status = part.status
        if let title = part.title, !title.isEmpty {
            block.title = title
        }
        if block.startedAt == nil { block.startedAt = part.startedAt }
        block.updatedAt = part.updatedAt
        block.isStreaming = !part.isFinal
        return block
    }

    private static func position(of kind: ChatBlock.Kind, n: Int, in blocks: [ChatBlock]) -> Int? {
        var seen = 0
        for (index, block) in blocks.enumerated() where block.kind == kind {
            if seen == n { return index }
            seen += 1
        }
        return nil
    }
}

// MARK: - Reductor

/// Convierte los eventos del servidor en el estado del turno y en los pasos que
/// están llegando. Tolera campos que falten, eventos repetidos y eventos viejos.
enum AgentActivityReducer {
    static func apply(
        _ event: ServerEvent,
        to activity: inout AgentActivity,
        parts: inout [LivePart],
        now: Date = Date()
    ) {
        let sources = self.sources(event)
        activity.lastEventAt = now

        switch event.type {
        case "session.execution.started":
            var fresh = AgentActivity()
            fresh.agent = string(sources, ["agent", "agentID", "agentName"])
            fresh.model = ModelRef.parse(first(sources, ["model"]))
            fresh.startedAt = now
            fresh.lastEventAt = now
            fresh.signals.starting = true
            activity = fresh
            parts.removeAll()

        case "session.step.started":
            if activity.startedAt == nil { activity.startedAt = now }
            activity.agent = string(sources, ["agent", "agentID", "agentName"]) ?? activity.agent
            activity.model = ModelRef.parse(first(sources, ["model"])) ?? activity.model
            activity.messageID = string(sources, ["messageID", "messageId"]) ?? activity.messageID
            begin(thinking: true, in: &activity)

        case "session.step.first-token":
            activity.signals.starting = false

        case "session.text.started", "session.text.delta", "session.text.ended":
            stream(
                event.type,
                sources: sources,
                kind: .text,
                in: &activity,
                parts: &parts,
                now: now
            )

        case "session.reasoning.started", "session.reasoning.delta", "session.reasoning.ended":
            stream(
                event.type,
                sources: sources,
                kind: .reasoning,
                in: &activity,
                parts: &parts,
                now: now
            )

        case "session.tool.input.started":
            prepareTool(sources, in: &activity, parts: &parts, now: now)

        case "session.tool.input.delta", "session.tool.input.ended":
            growToolInput(event.type, sources: sources, in: &activity, parts: &parts, now: now)

        case "session.tool.called":
            callTool(sources, in: &activity, parts: &parts, now: now)

        case "session.tool.progress":
            if let progress = ToolPresentation.progress(
                first(sources, ["metadata", "progress", "message", "detail"])
            ) {
                activity.progress = progress
            }

        case "session.tool.success":
            finishTool(sources, failure: nil, in: &activity, parts: &parts, now: now)

        case "session.tool.failed":
            finishTool(
                sources,
                failure: message(first(sources, ["error", "message"])),
                in: &activity,
                parts: &parts,
                now: now
            )

        case "session.step.ended":
            if let tokens = tokenTotal(first(sources, ["tokens", "usage"])) {
                activity.tokens = tokens
            }
            if let files = first(sources, ["files", "changedFiles"])?.arrayValue {
                activity.filesChanged = files.compactMap { $0.stringValue ?? $0["path"]?.stringValue }
            }
            activity.signals.writing = false
            activity.signals.thinking = false
            activity.signals.preparingTool = nil
            activity.signals.runningTool = nil
            activity.signals.retrying = nil
            activity.signals.finishing = true
            activity.progress = nil

        case "session.step.failed":
            activity.signals.failure = .failed(message(first(sources, ["error", "message"])))
            activity.signals.writing = false
            activity.signals.thinking = false
            activity.signals.finishing = false

        case "session.retry.scheduled":
            let attempt = number(sources, ["attempt", "retry", "count"]) ?? 1
            let text = message(first(sources, ["error", "message", "reason"]))
            activity.signals.retrying = AgentActivity.Signals.Retry(
                attempt: attempt,
                at: retryDate(sources, now: now),
                message: text
            )
            if !text.isEmpty { activity.detail = text }

        case "permission.asked":
            let action = string(sources, ["action", "permission", "title"]) ?? "acción"
            activity.signals.permission = action
            if let detail = permissionDetail(sources) {
                activity.detail = detail
            }

        case "permission.replied":
            activity.signals.permission = nil

        case "form.created":
            activity.signals.form = true
            let question = message(first(sources, ["title", "question", "prompt", "message"]))
            if !question.isEmpty { activity.detail = question }

        case "form.replied", "form.cancelled":
            activity.signals.form = false

        case "session.compaction.started":
            activity.signals.compacting = true
            activity.progress = nil

        case "session.compaction.delta":
            let chunk = rawString(sources, ["text", "delta", "summary"]) ?? ""
            activity.progress = merge(activity.progress ?? "", chunk)

        case "session.compaction.ended", "session.compaction.failed":
            activity.signals.compacting = false
            activity.progress = nil

        case "session.execution.succeeded":
            activity.signals = AgentActivity.Signals(finishing: true)
            activity.progress = nil
            for index in parts.indices where parts[index].status == .running {
                parts[index].status = .done
                parts[index].isFinal = true
                parts[index].updatedAt = now
            }

        case "session.execution.failed":
            let text = message(first(sources, ["error", "message", "reason"]))
            activity.signals = AgentActivity.Signals(failure: .failed(text))
            if !text.isEmpty { activity.detail = text }

        case "session.execution.interrupted":
            let text = message(first(sources, ["error", "message", "reason"]))
            activity.signals = AgentActivity.Signals(failure: .interrupted(text))
            if !text.isEmpty { activity.detail = text }

        case "session.idle":
            activity.signals = AgentActivity.Signals()

        case "session.status":
            // Respaldo, no fuente principal: solo sirve para levantar o bajar
            // el turno cuando el resto de avisos no llega.
            switch statusValue(event.payload) {
            case "running":
                if activity.signals == AgentActivity.Signals() {
                    activity.signals.starting = true
                }
            case "idle":
                activity.signals = AgentActivity.Signals()
            default:
                break
            }

        default:
            break
        }
    }

    // MARK: Pasos del flujo

    private static func begin(thinking: Bool, in activity: inout AgentActivity) {
        activity.signals.starting = false
        activity.signals.thinking = thinking
        activity.signals.writing = false
        activity.signals.preparingTool = nil
        activity.signals.runningTool = nil
        activity.signals.retrying = nil
        activity.signals.finishing = false
        activity.signals.failure = nil
    }

    private static func stream(
        _ type: String,
        sources: [JSONValue],
        kind: LivePart.Kind,
        in activity: inout AgentActivity,
        parts: inout [LivePart],
        now: Date
    ) {
        let ended = type.hasSuffix(".ended")
        let label = kind == .text ? "text" : "reasoning"
        let messageID = string(sources, ["messageID", "messageId"]) ?? activity.messageID ?? "live"
        let key = "\(messageID)-\(label)"

        let ordinal = number(sources, ["ordinal", "index"])
        if let ordinal {
            if let previous = activity.ordinals[key], ordinal < previous { return }
            activity.ordinals[key] = max(activity.ordinals[key] ?? ordinal, ordinal)
        }

        let id = string(sources, ["partID", "partId"])
            ?? "\(key)-\(ordinal ?? 0)"
        let chunk = rawString(sources, ["text", "delta", "value"]) ?? ""

        if let index = parts.firstIndex(where: { $0.id == id }) {
            parts[index].text = ended && !chunk.isEmpty
                ? chunk
                : merge(parts[index].text, chunk)
            parts[index].status = ended ? .done : .running
            parts[index].isFinal = ended
            parts[index].updatedAt = now
        } else if !chunk.isEmpty || !ended {
            parts.append(
                LivePart(
                    id: id,
                    kind: kind,
                    text: chunk,
                    status: ended ? .done : .running,
                    startedAt: now,
                    updatedAt: now,
                    isFinal: ended
                )
            )
        }

        activity.signals.starting = false
        if kind == .text {
            activity.signals.writing = !ended
            activity.signals.thinking = false
            activity.signals.preparingTool = nil
        } else {
            activity.signals.thinking = !ended
            activity.signals.writing = false
        }
    }

    private static func prepareTool(
        _ sources: [JSONValue],
        in activity: inout AgentActivity,
        parts: inout [LivePart],
        now: Date
    ) {
        let name = string(sources, ["tool", "toolName", "name"]) ?? "tool"
        let id = toolID(sources, fallback: "tool-\(parts.count)")

        activity.signals.starting = false
        activity.signals.thinking = false
        activity.signals.writing = false
        activity.signals.preparingTool = name
        activity.signals.runningTool = nil
        activity.detail = name

        if let index = parts.firstIndex(where: { $0.id == id }) {
            parts[index].title = name
            parts[index].status = .running
            parts[index].isFinal = false
            parts[index].updatedAt = now
        } else {
            parts.append(
                LivePart(
                    id: id,
                    kind: .tool,
                    title: name,
                    startedAt: now,
                    updatedAt: now
                )
            )
        }
    }

    private static func growToolInput(
        _ type: String,
        sources: [JSONValue],
        in activity: inout AgentActivity,
        parts: inout [LivePart],
        now: Date
    ) {
        let id = toolID(sources, fallback: "")
        let chunk = rawString(sources, ["text", "delta", "input", "value"]) ?? ""

        // Sin paso abierto, el nombre y la entrada llegarán con `.called`.
        guard let index = openTool(parts, id: id.isEmpty ? nil : id) else { return }

        parts[index].text = merge(parts[index].text, chunk)
        parts[index].status = .running
        parts[index].updatedAt = now
        if type.hasSuffix(".ended") {
            parts[index].isFinal = true
        }

        activity.signals.preparingTool = parts[index].title
        activity.detail = ToolPresentation.collapsed(parts[index].text)
    }

    private static func callTool(
        _ sources: [JSONValue],
        in activity: inout AgentActivity,
        parts: inout [LivePart],
        now: Date
    ) {
        let name = string(sources, ["tool", "toolName", "name"]) ?? "tool"
        let input = first(sources, ["input", "args", "arguments"])
        let detail = ToolPresentation.detail(tool: name, input: input)
        let id = toolID(sources, fallback: "tool-\(parts.count)")

        if let index = openTool(parts, id: id) {
            parts[index].title = name
            parts[index].status = .running
            parts[index].isFinal = false
            parts[index].updatedAt = now
            if !detail.isEmpty {
                parts[index].text = detail
            }
        } else {
            parts.append(
                LivePart(
                    id: id,
                    kind: .tool,
                    title: name,
                    text: detail,
                    status: .running,
                    startedAt: now,
                    updatedAt: now
                )
            )
        }

        activity.signals.starting = false
        activity.signals.thinking = false
        activity.signals.writing = false
        activity.signals.runningTool = name
        activity.signals.preparingTool = nil
        activity.progress = nil
        if !detail.isEmpty { activity.detail = detail }
    }

    private static func finishTool(
        _ sources: [JSONValue],
        failure: String?,
        in activity: inout AgentActivity,
        parts: inout [LivePart],
        now: Date
    ) {
        let id = toolID(sources, fallback: "")
        let output = ToolPresentation.output(
            first(sources, ["output", "result", "content", "text"])
        )

        if let index = openTool(parts, id: id.isEmpty ? nil : id) {
            if let failure {
                parts[index].status = .failed(failure)
                parts[index].text = parts[index].text.isEmpty
                    ? failure
                    : parts[index].text + "\n" + failure
            } else {
                parts[index].status = .done
                if !output.isEmpty {
                    parts[index].text = parts[index].text.isEmpty
                        ? output
                        : parts[index].text + "\n" + output
                }
            }
            parts[index].isFinal = true
            parts[index].updatedAt = now
        }

        activity.signals.runningTool = nil
        activity.signals.preparingTool = nil
        activity.progress = nil
        if let failure, !failure.isEmpty {
            activity.detail = failure
        }
    }

    // MARK: Ayudas de lectura

    private static func sources(_ event: ServerEvent) -> [JSONValue] {
        var list: [JSONValue] = []
        if let data = event.payload["data"], data.objectValue != nil {
            list.append(data)
            for key in ["info", "session", "part", "message"] {
                if let inner = data[key], inner.objectValue != nil {
                    list.append(inner)
                }
            }
        }
        list.append(event.payload)
        return list
    }

    private static func first(_ sources: [JSONValue], _ keys: [String]) -> JSONValue? {
        for key in keys {
            for source in sources {
                if let value = source[key], value != .null {
                    return value
                }
            }
        }
        return nil
    }

    private static func rawString(_ sources: [JSONValue], _ keys: [String]) -> String? {
        guard let value = first(sources, keys) else { return nil }
        if let text = value.stringValue { return text }
        if let number = value.doubleValue { return "\(number)" }
        return nil
    }

    private static func string(_ sources: [JSONValue], _ keys: [String]) -> String? {
        guard let text = rawString(sources, keys) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? text : trimmed
    }

    private static func number(_ sources: [JSONValue], _ keys: [String]) -> Int? {
        first(sources, keys)?.intValue
    }

    /// El texto de un error, venga como cadena o dentro de un objeto.
    private static func message(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        if let text = value.stringValue { return text }
        if let text = value["message"]?.stringValue { return text }
        if let text = value["error"]?.stringValue { return text }
        return ""
    }

    private static func permissionDetail(_ sources: [JSONValue]) -> String? {
        if let resources = first(sources, ["resources", "paths", "patterns"])?.arrayValue {
            let names = resources.compactMap { $0.stringValue ?? $0["path"]?.stringValue }
            if !names.isEmpty { return names.joined(separator: " · ") }
        }
        let text = message(first(sources, ["message"]))
        return text.isEmpty ? nil : text
    }

    private static func statusValue(_ payload: JSONValue) -> String? {
        let data = payload["data"] ?? payload
        for value in [data["status"], data["type"], data] {
            if let text = value?.stringValue { return text }
            if let text = value?["type"]?.stringValue { return text }
            if let text = value?["status"]?.stringValue { return text }
        }
        return nil
    }

    private static func retryDate(_ sources: [JSONValue], now: Date) -> Date {
        guard let value = first(sources, ["at", "time", "scheduledAt", "next", "delay", "delayMs"])
        else {
            return now.addingTimeInterval(3)
        }

        if let number = value.doubleValue {
            if number > 1_000_000_000_000 { return Date(timeIntervalSince1970: number / 1000) }
            if number > 1_000_000_000 { return Date(timeIntervalSince1970: number) }
            return now.addingTimeInterval(number > 1_000 ? number / 1000 : number)
        }

        if let text = value.stringValue, let parsed = ISO8601DateFormatter().date(from: text) {
            return parsed
        }

        return now.addingTimeInterval(3)
    }

    private static func tokenTotal(_ value: JSONValue?) -> Int? {
        guard let object = value?.objectValue else { return nil }
        let input = object["input"]?.intValue ?? 0
        let output = object["output"]?.intValue ?? 0
        let cached = object["cache"]?["read"]?.intValue ?? 0
        let total = input + output + cached
        return total > 0 ? total : nil
    }

    /// Identificador de la llamada: el mismo en `input.*`, `called` y el
    /// resultado, para que el paso se actualice en vez de duplicarse.
    private static func toolID(_ sources: [JSONValue], fallback: String) -> String {
        if let id = string(
            sources,
            ["callID", "callId", "toolCallID", "toolCallId", "toolID", "toolId", "partID", "partId", "id"]
        ), !id.isEmpty {
            return id
        }
        return fallback
    }

    private static func openTool(_ parts: [LivePart], id: String?) -> Int? {
        if let id, !id.isEmpty, let index = parts.lastIndex(where: { $0.id == id }) {
            return index
        }
        return parts.lastIndex(where: { $0.kind == .tool && !$0.isFinal })
    }

    /// Añade un trozo al texto. El servidor puede mandar incrementos o el texto
    /// entero en cada evento, y puede repetir el mismo trozo.
    static func merge(_ existing: String, _ chunk: String) -> String {
        guard !chunk.isEmpty else { return existing }
        guard !existing.isEmpty else { return chunk }
        if chunk.hasPrefix(existing) { return chunk }
        if existing.hasSuffix(chunk) { return existing }
        return existing + chunk
    }
}
