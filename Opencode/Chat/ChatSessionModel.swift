import Foundation

/// Estado de una pestaña de chat. El hilo real vive en el servidor; aquí solo
/// se guarda lo que la pestaña muestra y su progreso.
@MainActor
final class ChatSessionModel: ObservableObject {
    let sessionID: String

    @Published var title: String
    @Published var messages: [ChatMessage] = []
    @Published var status: ChatStatus = .unknown
    @Published var unreadCount: Int = 0
    @Published var permissions: [PermissionRequest] = []
    @Published var draft: String = ""
    @Published var isSending = false
    @Published var lastError: String?
    @Published var loaded = false

    /// Agente y modelo que la sesión usa en el servidor. Se leen del propio
    /// servidor y se cambian con `POST /api/session/{id}/agent|model`.
    @Published var agentID: String?
    @Published var model: ModelRef?
    @Published var isSwitching = false

    var onTitleChange: ((String) -> Void)?

    init(sessionID: String, title: String? = nil) {
        self.sessionID = sessionID
        self.title = title ?? "Sesión"
    }

    func refresh(client: OpenCodeClient) async {
        do {
            let values = try await client.messages(sessionID: sessionID)
            messages = ChatMessageParser.messages(from: values)
            loaded = true
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func refreshInfo(client: OpenCodeClient) async {
        guard let info = try? await client.session(id: sessionID) else { return }
        if let value = info.title, !value.isEmpty {
            title = value
            onTitleChange?(value)
        }

        agentID = info.selection.agent
        model = info.selection.model
    }

    func load(client: OpenCodeClient) async {
        await refreshInfo(client: client)
        guard !loaded else { return }
        await refresh(client: client)
        await refreshPermissions(client: client)
    }

    /// Cambia el modelo y su potencia (variante) en el servidor.
    func switchModel(_ ref: ModelRef, client: OpenCodeClient) async {
        isSwitching = true
        lastError = nil
        do {
            try await client.switchModel(sessionID: sessionID, model: ref)
            model = ref
        } catch {
            lastError = error.localizedDescription
        }
        isSwitching = false
    }

    /// Cambia el agente en el servidor.
    func switchAgent(_ id: String, client: OpenCodeClient) async {
        isSwitching = true
        lastError = nil
        do {
            try await client.switchAgent(sessionID: sessionID, agent: id)
            agentID = id
        } catch {
            lastError = error.localizedDescription
        }
        isSwitching = false
    }

    /// Ejecuta un comando de barra del servidor (`/init`, `/compact`, los del
    /// proyecto…). El texto va entero, con sus argumentos.
    func run(command: SlashCommand, client: OpenCodeClient) async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return }

        isSending = true
        lastError = nil

        do {
            try await client.runCommand(sessionID: sessionID, name: command.name, text: text)
            draft = ""
            await refresh(client: client)
        } catch {
            lastError = error.localizedDescription
        }

        isSending = false
    }

    func send(client: OpenCodeClient) async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return }

        isSending = true
        lastError = nil

        do {
            try await client.sendPrompt(sessionID: sessionID, text: text)
            draft = ""
            status = .running
            await refresh(client: client)
        } catch {
            lastError = error.localizedDescription
        }

        isSending = false
    }

    func reply(permission: PermissionRequest, reply value: String, client: OpenCodeClient) async {
        do {
            try await client.replyPermission(
                sessionID: sessionID,
                requestID: permission.id,
                reply: value
            )
            permissions.removeAll { $0.id == permission.id }
            if permissions.isEmpty {
                status = .running
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func refreshPermissions(client: OpenCodeClient) async {
        guard let values = try? await client.pendingPermissions(sessionID: sessionID) else {
            return
        }
        permissions = values
        if !values.isEmpty {
            status = .awaitingPermission
        }
    }

    func addPermission(_ permission: PermissionRequest) {
        guard !permissions.contains(where: { $0.id == permission.id }) else { return }
        permissions.append(permission)
        status = .awaitingPermission
    }

    func removePermission(id: String) {
        permissions.removeAll { $0.id == id }
        if permissions.isEmpty, status.isAwaitingPermission {
            status = .running
        }
    }

    func markRunning() {
        status = .running
        lastError = nil
    }

    func markIdle() {
        if permissions.isEmpty {
            status = .idle
        }
    }
}
