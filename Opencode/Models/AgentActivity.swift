import Foundation

// MARK: - Turn state

/// What the agent is doing right now. It comes from the server events
/// (`/api/event`), not from the thread: `/message` arrives by polling and is
/// always behind. It is pure logic —no SwiftUI and no network— and it is
/// tested with fixtures recorded from the server.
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

    /// What the turn has done so far, as flags. The phase is deduced from
    /// them, so two contradictory states never coexist.
    var signals = Signals()
    /// Last `ordinal` seen on each stream (text, reasoning), to discard the
    /// chunks that arrive late or repeated.
    var ordinals: [String: Int] = [:]

    var phase: Phase { signals.phase }

    /// The turn is still working. When false there is no bar and no current
    /// step.
    var isActive: Bool { phase.isActive }

    /// Internal flags of the turn. `phase` fixes the precedence.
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

        /// Precedence: permission or form, error, compaction, retry, running
        /// tool, tool being prepared, answer, reasoning, start-up.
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
    /// States in which the turn is still alive. A failure or an interruption
    /// stay out: the bar shows them for a moment and withdraws.
    var isActive: Bool {
        switch self {
        case .idle, .failed, .interrupted:
            return false
        default:
            return true
        }
    }

    /// Tool being prepared or run, if any.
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

    /// Tone with which the bar paints the phase.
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

    /// SF Symbols name for the phase.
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

// MARK: - Phase text

extension AgentActivity {
    /// What the header, the bar and the tab say about the turn, in the app's
    /// language: the phase, not just "running".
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

// MARK: - Step in progress

/// A step arriving through the event stream that the thread does not carry
/// yet. It is drawn over the server message while the turn runs.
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
    /// The stream already closed the part; the thread will fill in the rest.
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

    /// El paso del flujo ha fallado.
    var isFailed: Bool {
        if case .failed = status { return true }
        return false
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

// MARK: - How each tool is shown

/// What is seen of a tool on one line: the command, the path or the pattern.
/// There is a map for the known ones and a generic fallback.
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

    /// The call's detail: `$ ls`, the path, the pattern or the URL. If the
    /// input arrives half-written (incomplete JSON), it is shown as is.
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

    /// A half-written input may bring line breaks; the bar shows a single
    /// line.
    static func collapsed(_ text: String) -> String {
        text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// The progress the tool publishes: lines read, a percentage or a loose
    /// message.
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

    /// A tool's output, without letting it grow unchecked: the whole text is
    /// in the thread that arrives by polling.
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

    /// The last lines of the output: what is seen while the command runs.
    static func tail(_ text: String, lines: Int = 12) -> String {
        guard lines > 0 else { return "" }
        // Only the end is shown: a log of thousands of lines was split whole
        // on every frame just to keep the last dozen.
        let window = text.count > 20_000 ? String(text.suffix(20_000)) : text
        let all = window.split(separator: "\n", omittingEmptySubsequences: false)
        guard all.count > lines else { return window }
        return all.suffix(lines).joined(separator: "\n")
    }

    /// The beginning of a half-written input, for the bar. Only its first
    /// characters are taken: the input grows with every chunk and it used to be
    /// split whole on each one. A line break becomes ` · ` (4 bytes), so the
    /// result never goes past `limit` bytes.
    static func collapsedHead(_ text: String, limit: Int = 600) -> String {
        // `utf8.count` is free where counting characters is not: a tool's
        // input can reach hundreds of kilobytes.
        guard text.utf8.count > limit else { return collapsed(text) }

        let head = text.prefix(max(1, limit / 4))
        return collapsed(String(head))
    }
}

// MARK: - Mixing with the thread

/// Puts the stream's steps over the agent message that is still open on the
/// server. The thread rules: if it is already closed, the stream is dropped.
enum ChatOverlay {
    static func merge(
        _ messages: [ChatMessage],
        live: [LivePart],
        active: Bool,
        messageID: String? = nil
    ) -> [ChatMessage] {
        // El cierre del mensaje manda: si el hilo ya lo ha cerrado, el flujo
        // sobra. Solo rellena un mensaje abierto; si no, un paso que el
        // servidor tenía terminado volvía a «en curso» y el resultado se
        // quedaba debajo de un «execute» que no acababa nunca.
        if let index = messages.lastIndex(where: { $0.role == .assistant }),
           messages[index].isFinished,
           !messages[index].hasRunningStep,
           !messages[(index + 1)...].contains(where: { $0.role == .user }) {
            return messages
        }

        // Lo que llegó por el flujo se queda hasta que el servidor lo tenga en
        // `/message`, aunque el turno ya haya acabado: al terminar se tiraba y
        // el chat se quedaba sin el resultado que estaba enseñando.
        guard active || !ChatRunState.hasResult(messages), !live.isEmpty else {
            return messages
        }

        if let index = messages.lastIndex(where: { $0.role == .assistant && !$0.isFinished }) {
            var message = messages[index]
            message.blocks = mergeBlocks(message.blocks, live)
            message.isFinished = false

            var result = messages
            result[index] = message
            return result
        }

        // The thread does not carry the turn's message yet. What already
        // arrived through the stream is drawn with the server's id, so when
        // the real message appears it replaces it in place and is not
        // duplicated.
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

    /// The agent message is already closed: the stream is superfluous.
    static func isSettled(_ messages: [ChatMessage]) -> Bool {
        guard let last = messages.last(where: { $0.role == .assistant }) else { return false }
        return last.isFinished
    }

    static func mergeBlocks(_ blocks: [ChatBlock], _ live: [LivePart]) -> [ChatBlock] {
        var result = blocks
        var seenText = 0
        var seenReasoning = 0
        var seenTools: [String: Int] = [:]

        for part in live {
            switch part.kind {
            case .text, .reasoning:
                let ordinal = part.kind == .text ? seenText : seenReasoning
                if part.kind == .text { seenText += 1 } else { seenReasoning += 1 }

                if let index = result.firstIndex(where: { $0.id == part.id }) {
                    result[index] = combine(result[index], with: part)
                    continue
                }

                // The thread and the stream number the parts the same way: the
                // stream's n-th is the message's n-th.
                let kind: ChatBlock.Kind = part.kind == .text ? .text : .reasoning
                if let index = position(of: kind, n: ordinal, in: result) {
                    result[index] = combine(result[index], with: part)
                } else if !part.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    result.append(part.block)
                }

            case .tool:
                // El flujo numera los pasos de un comando igual que el hilo:
                // su n-ésimo es el n-ésimo. Un paso que el hilo ya tiene
                // terminado no se vuelve a añadir detrás como si siguiera en
                // curso, que era lo último que se veía del turno.
                let title = part.title ?? ""
                let ordinal = seenTools[title, default: 0]
                seenTools[title] = ordinal + 1

                if let index = result.firstIndex(where: { $0.id == part.id }) {
                    result[index] = combine(result[index], with: part)
                } else if let index = toolPosition(title, n: ordinal, in: blocks) {
                    if let position = result.firstIndex(where: { $0.id == blocks[index].id }) {
                        result[position] = combine(result[position], with: part)
                    }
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

    /// Position in the message of its n-th step of a command.
    private static func toolPosition(
        _ title: String,
        n: Int,
        in blocks: [ChatBlock]
    ) -> Int? {
        var seen = 0
        for (index, block) in blocks.enumerated()
        where block.kind == .tool && (block.title ?? "") == title {
            if seen == n { return index }
            seen += 1
        }
        return nil
    }

    /// The server block with what the stream knows. The longer body wins: the
    /// server may carry more text and the stream more tool.
    private static func combine(_ block: ChatBlock, with part: LivePart) -> ChatBlock {
        var block = block

        // El cuerpo del hilo manda cuando ya está cerrado: el flujo puede traer
        // otra salida del mismo paso y no la cambia.
        if !block.isFinished || block.body.isEmpty {
            if part.text.count > block.body.count {
                block.body = part.text
            }
            if block.body.isEmpty, !part.text.isEmpty {
                block.body = part.text
            }
        }

        // El estado del hilo manda cuando ya está cerrado: un paso que el
        // servidor ha terminado no vuelve a «en curso» porque el flujo no
        // recibiera su aviso de fin.
        if !block.isFinished || part.isFailed {
            block.status = part.status
        }
        if let title = part.title, !title.isEmpty {
            block.title = title
        }
        if block.startedAt == nil { block.startedAt = part.startedAt }
        block.updatedAt = part.updatedAt
        block.isStreaming = block.isFinished ? false : !part.isFinal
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

// MARK: - Reducer

/// Turns the server events into the turn's state and into the steps that are
/// arriving. It tolerates missing fields, repeated events and old events.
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
            // A fallback, not the main source: it only raises or lowers the
            // turn when the rest of the notices do not arrive.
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

    // MARK: Stream steps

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
            if ended && !chunk.isEmpty {
                parts[index].text = chunk
            } else {
                append(chunk, to: &parts[index].text)
            }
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

        // With no open step, the name and the input will arrive with `.called`.
        guard let index = openTool(parts, id: id.isEmpty ? nil : id) else { return }

        append(chunk, to: &parts[index].text)
        parts[index].status = .running
        parts[index].updatedAt = now
        if type.hasSuffix(".ended") {
            parts[index].isFinal = true
        }

        activity.signals.preparingTool = parts[index].title
        activity.detail = ToolPresentation.collapsedHead(parts[index].text)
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

    // MARK: Reading helpers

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

    /// An error's text, whether it comes as a string or inside an object.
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

    /// The call's identifier: the same in `input.*`, `called` and the result,
    /// so the step is updated instead of duplicated.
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

    /// Adds a chunk to the text. The server may send increments or the whole
    /// text in every event, and it may repeat the same chunk.
    static func merge(_ existing: String, _ chunk: String) -> String {
        guard !chunk.isEmpty else { return existing }
        guard !existing.isEmpty else { return chunk }
        if chunk.hasPrefix(existing) { return chunk }
        if existing.hasSuffix(chunk) { return existing }
        return existing + chunk
    }

    /// The same rule as `merge`, adding the chunk in place. An answer arrives
    /// in thousands of deltas and `existing + chunk` copied the whole text on
    /// every one of them, which grew quadratically with its length.
    static func append(_ chunk: String, to text: inout String) {
        guard !chunk.isEmpty else { return }
        guard !text.isEmpty else {
            text = chunk
            return
        }
        if chunk.hasPrefix(text) {
            text = chunk
            return
        }
        if text.hasSuffix(chunk) { return }
        text.append(contentsOf: chunk)
    }
}
