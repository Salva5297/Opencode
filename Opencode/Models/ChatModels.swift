import Foundation

struct ServerSession: Hashable {
    var id: String
    var title: String?
    var updated: Double
    /// Agent and model the session has selected on the server.
    var selection: SessionSelection = SessionSelection()
    /// Session the app created only to host its persistent terminals. It is
    /// not a chat and is not offered in "Server sessions".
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

/// A step of a message: what the agent thinks, the tool it calls and the
/// text it answers. The view draws them separately so the process can be
/// folded and the answer always stays in view.
struct ChatBlock: Identifiable, Hashable {
    enum Kind: String, Hashable {
        /// Text of the answer.
        case text
        /// The agent's reasoning.
        case reasoning
        /// Call to a tool with its input and its output.
        case tool
        /// Server shell command.
        case shell
        /// System notice or compaction.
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
    /// When the step started and when its last change arrived, when the
    /// server publishes them.
    var startedAt: Date?
    var updatedAt: Date?
    /// What the tool says about its progress: lines read, a percentage, a
    /// loose message.
    var progress: String?
    /// The server is still writing this part (`state.status` is `streaming`):
    /// it is drawn as in progress even if its full input is missing.
    var isStreaming: Bool = false

    var isRunning: Bool {
        if case .running = status { return true }
        return false
    }

    var isFailed: Bool {
        if case .failed = status { return true }
        return false
    }

    /// The step is no longer working: the view folds it on its own. While it
    /// works it stays expanded.
    var isFinished: Bool { !isRunning }
}

struct ChatMessage: Identifiable, Hashable {
    enum Role: String {
        case user
        case assistant
        case tool
        case system
    }

    /// State of a conversation compaction (`type: "compaction"`). The server
    /// writes it into the thread with its own status, so the summary can be
    /// shown in progress and say why it failed.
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
    /// The message split into steps. Empty for those that are not split.
    var blocks: [ChatBlock] = []
    /// The server already closed the message (`time.completed`).
    var isFinished: Bool = true
    /// Only on compactions: their state on the server.
    var compaction: Compaction?

    /// The answer: only the text, without the process that produced it.
    var answer: String {
        blocks
            .filter { $0.kind == .text }
            .map(\.body)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }

    /// The process: reasoning, tools and shell, in order.
    var steps: [ChatBlock] {
        blocks.filter { $0.kind != .text }
    }

    /// Some step is working right now.
    var hasRunningStep: Bool {
        blocks.contains(where: \.isRunning)
    }
}

/// How a turn ended, so the notification and the card can say it.
enum TurnOutcome: Equatable {
    case finished
    case failed(String)
    case interrupted(String)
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

/// What the thread itself says about the agent's work, without depending on
/// the server's notices.
enum ChatRunState {
    /// The turn ended: the last message is not the user's and the agent's is
    /// closed, with no step in progress. A compaction in progress also counts
    /// as agent work: the turn is still alive.
    ///
    /// It also has to carry a result (`hasResult`): a message that has arrived
    /// without anything written yet does not close the turn, because its text
    /// may still be coming and the chat was left «en espera» with no answer.
    static func isFinished(_ messages: [ChatMessage]) -> Bool {
        guard let last = messages.last, last.role != .user else { return false }
        if last.hasRunningStep { return false }
        guard let assistant = messages.last(where: { $0.role == .assistant }) else {
            return false
        }
        return assistant.isFinished && !assistant.hasRunningStep && hasResult(messages)
    }

    /// The thread already carries what the turn answers: the answer's text or a
    /// step (a tool, a command) to show. An agent message that has arrived
    /// with nothing in it is not a result yet.
    static func hasResult(_ messages: [ChatMessage]) -> Bool {
        guard let assistant = messages.last(where: { $0.role == .assistant }) else {
            return false
        }

        let answer = assistant.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !answer.isEmpty { return true }

        return assistant.blocks.contains { block in
            block.kind != .text && block.kind != .reasoning
        }
    }
}

/// How much context the conversation carries: what the agent's last turn put
/// into the model and what fits in it.
struct ChatContextUsage: Equatable {
    var used: Int
    var limit: Int?

    /// What is left to use, when the server publishes the limit.
    var remaining: Int? {
        guard let limit else { return nil }
        return max(0, limit - used)
    }

    /// Fraction used, from 0 to 1.
    var fraction: Double? {
        guard let limit, limit > 0 else { return nil }
        return min(1, Double(used) / Double(limit))
    }

    var percent: Int? {
        fraction.map { Int(($0 * 100).rounded()) }
    }

    /// Short number for the header: `816`, `24.3k` or `200k`.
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
    /// Tokens the context occupies: the input the agent sent to the model
    /// plus what it wrote. Cache reads were already context and cache writes
    /// are part of the input, so they are not counted separately.
    ///
    /// It is counted since the last compaction, which resets the context:
    /// right after one, what remains is its summary, estimated from its
    /// characters (about four letters per token).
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

/// Turns the messages projected by the server into something that can be
/// shown without knowing every schema variant.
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

    /// The thread is always read top to bottom as it happened: first the
    /// prompt and then the agent's work. The server does not always honour
    /// `order=asc`, so it is sorted here by creation time and, when two
    /// messages share a time, the user's goes before the answer.
    private static func ordered(
        _ parsed: [(index: Int, message: ChatMessage)]
    ) -> [ChatMessage] {
        guard parsed.count > 1 else { return parsed.map { $0.message } }

        // Messages without a time inherit the previous one's so the thread is
        // not broken when the server omits `time`.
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

    /// Only separates the user from the agent: at the same time, the prompt
    /// goes before the answer. Other messages keep their order.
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
            // The compaction stays in the thread while it summarizes and when
            // it fails: it used to be dropped if it did not already carry the
            // summary, so `/compact` seemed not to be sent.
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

            // The block carries the summary; in a failed or summary-less
            // compaction, it carries what the message says, so that expanding
            // it shows what happened and not an empty block.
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
            // idle, agent-switched, model-switched, location-switched and other
            // control messages add nothing to the visible thread.
            return nil
        }
    }

    /// Splits the agent message's content into steps: reasoning, tools and
    /// text.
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

        // While the message is still open, the last written step is the one
        // being composed: it shows the loading symbol. A running tool already
        // draws itself, by its state.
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

        // The state the server sends while it writes a call is `streaming`:
        // the step is in progress, not finished. It used to fall into the
        // default case and be drawn with its finished mark, folded.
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
            // No known status: if the message is still open, the step is the
            // one being composed; if it already closed, it ended.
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

    /// What the tool received, on one line: the command or the path. If the
    /// input arrives half-written (`state.input` is the JSON being typed), it
    /// is shown as is and not parsed.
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
