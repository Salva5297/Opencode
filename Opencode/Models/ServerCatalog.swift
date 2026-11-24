import Foundation

/// Modelo de chat que ofrece el servidor. `variants` son las potencias con las
/// que se puede usar (por ejemplo `low`, `high` o `max`); el servidor puede no
/// ofrecer ninguna.
struct ModelInfo: Identifiable, Hashable {
    var id: String
    var modelID: String
    var providerID: String
    var name: String
    var variants: [String]
    var status: String
    var enabled: Bool
    /// Tokens que caben en el contexto del modelo. El servidor no siempre lo
    /// publica: sin él, la cabecera del chat enseña los tokens usados solos.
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

/// Referencia a un modelo concreto, que es lo que guarda la sesión del servidor.
struct ModelRef: Hashable {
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

/// Agente del servidor: `build`, `plan` y los que añada el usuario.
struct AgentInfo: Identifiable, Hashable {
    var id: String
    var name: String
    var description: String?
    var mode: String
    var hidden: Bool

    /// Los subagentes no se pueden elegir para una sesión desde la app.
    var isSelectable: Bool {
        !hidden && mode != "subagent"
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

/// Comando de barra que publica el servidor (`/init`, `/compact`, los del
/// proyecto…). La app los enseña en un desplegable y los ejecuta con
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

    /// El comando que empieza el texto del compositor (`/init …`), si lo hay.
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

/// Lo que una sesión tiene elegido ahora mismo en el servidor.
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
