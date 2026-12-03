import Foundation

/// Chat model offered by the server. `variants` are the power levels it can
/// be used with (for example `low`, `high` or `max`); the server may offer
/// none.
struct ModelInfo: Identifiable, Hashable {
    var id: String
    var modelID: String
    var providerID: String
    var name: String
    var variants: [String]
    var status: String
    var enabled: Bool
    /// Tokens that fit in the model's context. The server does not always
    /// publish it: without it, the chat header shows the used tokens alone.
    var contextLimit: Int?

    var isAvailable: Bool {
        enabled && status != "deprecated"
    }

    static func parse(_ value: JSONValue) -> ModelInfo? {
        guard let id = value["id"]?.stringValue ?? value["modelID"]?.stringValue else {
            return nil
        }

        let variants = value["variants"]?.arrayValue?.compactMap { variant -> String? in
            let name = variant["id"]?.stringValue ?? variant.stringValue
            let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        } ?? []

        let contextLimit = value["limit"]?["context"]?.intValue

        return ModelInfo(
            id: id,
            modelID: value["modelID"]?.stringValue ?? id,
            providerID: value["providerID"]?.stringValue ?? "",
            name: value["name"]?.stringValue ?? id,
            variants: variants,
            status: value["status"]?.stringValue ?? "active",
            enabled: value["enabled"]?.boolValue ?? true,
            contextLimit: contextLimit.map { $0 > 0 ? $0 : nil } ?? nil
        )
    }
}

/// Reference to a specific model, which is what the server session stores.
struct ModelRef: Hashable, Codable {
    var id: String
    var providerID: String
    var variant: String?

    init(id: String, providerID: String, variant: String? = nil) {
        self.id = id
        self.providerID = providerID
        self.variant = variant
    }

    init?(model: ModelInfo, variant: String?) {
        guard !model.id.isEmpty else { return nil }
        self.id = model.id
        self.providerID = model.providerID
        self.variant = variant
    }

    var payload: [String: Any] {
        var value: [String: Any] = ["id": id, "providerID": providerID]
        if let variant, !variant.isEmpty {
            value["variant"] = variant
        }
        return value
    }

    static func parse(_ value: JSONValue?) -> ModelRef? {
        guard let value, let id = value["id"]?.stringValue, !id.isEmpty else { return nil }
        return ModelRef(
            id: id,
            providerID: value["providerID"]?.stringValue ?? "",
            variant: value["variant"]?.stringValue
        )
    }
}

/// Server agent: `build`, `plan` and any the user adds.
struct AgentInfo: Identifiable, Hashable {
    var id: String
    var name: String
    var description: String?
    var mode: String
    var hidden: Bool

    /// Subagents are not chosen for a session: the agent itself runs them,
    /// with its `task` tool. The server publishes them next to the rest, so
    /// the menu keeps them in a section of their own instead of dropping
    /// them: an installed agent that the app never lists looks missing.
    var isSubagent: Bool {
        mode == "subagent"
    }

    /// What the menus list: everything the server publishes, except its
    /// maintenance agents (`title`, `summary`, `compaction`), which are
    /// `hidden` and are never chosen by hand.
    var isVisible: Bool {
        !hidden
    }

    /// An agent that can be chosen as the session's agent. Subagents are
    /// listed (see `isSubagent`) but they are not one.
    var isSelectable: Bool {
        isVisible && !isSubagent
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? id : trimmed
    }

    static func parse(_ value: JSONValue) -> AgentInfo? {
        guard let id = value["id"]?.stringValue, !id.isEmpty else { return nil }
        return AgentInfo(
            id: id,
            name: value["name"]?.stringValue ?? id,
            description: value["description"]?.stringValue,
            mode: value["mode"]?.stringValue ?? "primary",
            hidden: value["hidden"]?.boolValue ?? false
        )
    }
}

/// Slash command published by the server (`/init`, `/compact`, the project's
/// own…). The app shows them in a dropdown and runs them with
/// `POST /api/session/{id}/command`.
struct SlashCommand: Identifiable, Hashable {
    var name: String
    var description: String?

    var id: String { name }

    var displayName: String {
        name.hasPrefix("/") ? name : "/" + name
    }

    static func parse(_ value: JSONValue) -> SlashCommand? {
        guard var name = value["name"]?.stringValue else { return nil }
        name = name.hasPrefix("/") ? String(name.dropFirst()) : name
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let description = value["description"]?.stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return SlashCommand(
            name: trimmed,
            description: description?.isEmpty == true ? nil : description
        )
    }

    /// The command the composer text starts with (`/init …`), if any.
    static func match(draft: String, commands: [SlashCommand]) -> SlashCommand? {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }

        let body = trimmed.dropFirst()
        let token = body.prefix { !$0.isWhitespace }
        guard !token.isEmpty else { return nil }

        let name = String(token).lowercased()
        return commands.first { $0.name.lowercased() == name }
    }
}

/// What a session has selected right now on the server.
struct SessionSelection: Hashable {
    var agent: String?
    var model: ModelRef?

    static func parse(_ value: JSONValue) -> SessionSelection {
        SessionSelection(
            agent: value["agent"]?.stringValue,
            model: ModelRef.parse(value["model"])
        )
    }
}
