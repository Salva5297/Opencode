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

    /// Tokens que ocupa el contexto de la conversación. El tope lo pone el
    /// modelo elegido y lo pone la vista, con el catálogo del servidor.
    @Published var contextUsed: Int?

    /// Compactación pedida desde la app y todavía sin terminar. Mientras dura
    /// la sesión sigue ejecutando, aunque el último mensaje del hilo sea el de
    /// antes: así el hilo se sigue sondeando y se ve el resumen en marcha.
    @Published var isCompacting = false
    /// Compactación que ya estaba en el hilo al pedir la nueva. La nueva se
    /// reconoce porque trae otro id.
    private var compactionBaseline: String?

    /// Agente y modelo que la sesión usa en el servidor. Se leen del propio
    /// servidor y se cambian con `POST /api/session/{id}/agent|model`.
    @Published var agentID: String?
    @Published var model: ModelRef?
    @Published var isSwitching = false

    /// Lo que el agente está haciendo ahora mismo, reducido de los eventos del
    /// servidor. Es la barra de actividad y lo que dice la pestaña.
    @Published private(set) var activity = AgentActivity()
    /// Los pasos que están llegando por el flujo y que el hilo todavía no trae.
    @Published private(set) var liveParts: [LivePart] = []

    /// Estado autoritativo del turno. Se publica copiado, como mucho cada 50 ms,
    /// para que un token no invalide la vista ni una vez.
    private var activityState = AgentActivity()
    private var partsState: [LivePart] = []
    private var flushTask: Task<Void, Never>?

    var onTitleChange: ((String) -> Void)?

    init(sessionID: String, title: String? = nil) {
        self.sessionID = sessionID
        self.title = title ?? "Sesión"
    }

    /// El hilo con los pasos del flujo encima. `messages` sigue siendo la
    /// verdad del servidor; esto solo rellena lo que aún no ha llegado.
    var transcript: [ChatMessage] {
        ChatOverlay.merge(
            messages,
            live: liveParts,
            active: activity.isActive,
            messageID: activity.messageID
        )
    }

    /// Un evento del servidor: se reduce al estado del turno. Los duplicados y
    /// los que llegan tarde los descarta el propio reductor.
    func apply(event: ServerEvent) {
        AgentActivityReducer.apply(event, to: &activityState, parts: &partsState)
        schedulePublish()
    }

    /// Publica lo que el reductor ha juntado, sin una actualización por token.
    private func schedulePublish() {
        guard flushTask == nil else { return }

        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 50_000_000)
            guard let self, !Task.isCancelled else { return }
            self.flushTask = nil
            self.publishActivity()
        }
    }

    private func publishActivity() {
        if activity != activityState { activity = activityState }
        if liveParts != partsState { liveParts = partsState }
    }

    /// Suelta los pasos del flujo: manda el hilo.
    func clearLive() {
        flushTask?.cancel()
        flushTask = nil
        activityState = AgentActivity()
        partsState = []
        publishActivity()
    }

    func refresh(client: OpenCodeClient) async {
        do {
            let values = try await client.messages(sessionID: sessionID)
            messages = ChatMessageParser.messages(from: values)
            contextUsed = ChatContextReader.usedTokens(from: values)
            loaded = true
            lastError = nil
            settleCompaction()
            reconcileLive()
            reconcileStatus()
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// El hilo ya cerró el mensaje del turno: el flujo sobra y se tira. Se
    /// compara con el id del mensaje en curso para no soltar el turno nuevo
    /// porque el anterior esté cerrado.
    private func reconcileLive() {
        guard !partsState.isEmpty, let messageID = activityState.messageID else { return }
        if messages.contains(where: { $0.id == messageID && $0.isFinished }) {
            clearLive()
        }
    }

    /// El hilo manda sobre el estado: si el agente ya cerró su mensaje y no
    /// queda ningún paso trabajando, la sesión no está ejecutando aunque el
    /// aviso de fin no haya llegado o se haya perdido.
    func reconcileStatus() {
        guard status.isRunning, !isCompacting, ChatRunState.isFinished(messages) else { return }
        markIdle()
    }

    /// Deja de esperar la compactación pedida cuando la nueva ya está en el
    /// hilo y ha terminado (o ha fallado y lo dice).
    private func settleCompaction() {
        guard isCompacting else { return }
        guard let compaction = messages.last(where: { $0.compaction != nil }) else { return }
        guard compaction.id != compactionBaseline else { return }
        if compaction.compaction?.isRunning == false {
            isCompacting = false
            compactionBaseline = nil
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
            await refresh(client: client)
            // El turno acaba de empezar: el servidor puede tardar en publicar
            // el mensaje del agente, así que se marca en marcha al leer el
            // hilo, no antes (así la lectura no lo deja en «ready»).
            status = .running
            markTurnStarted()
        } catch {
            lastError = error.localizedDescription
        }

        isSending = false
    }

    /// Compacta la conversación (`/compact`). El servidor encola el resumen y
    /// lo ejecuta él: la pestaña se pone en marcha para enseñar el proceso y,
    /// en cuanto el resumen aparece en el hilo, deja de esperar.
    func compact(client: OpenCodeClient) async {
        guard !isSending else { return }

        isSending = true
        lastError = nil

        do {
            try await client.compactSession(sessionID: sessionID)
            draft = ""
            compactionBaseline = messages.last(where: { $0.compaction != nil })?.id
            isCompacting = true
            status = .running
            markTurnStarted()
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

    /// El turno arranca en la app antes de que el servidor lo anuncie: la barra
    /// dice «Preparando» desde el primer instante, sin hueco vacío.
    func markTurnStarted() {
        guard !activityState.isActive else { return }

        var fresh = AgentActivity()
        fresh.startedAt = Date()
        fresh.lastEventAt = Date()
        fresh.agent = agentID
        fresh.model = model
        fresh.signals.starting = true
        activityState = fresh
        partsState = []
        publishActivity()
    }

    func markIdle() {
        if permissions.isEmpty {
            status = .idle
        }
        // El turno terminó: si la compactación no llegó a verse, se deja de
        // esperar para que no quede el símbolo de carga para siempre.
        isCompacting = false
        compactionBaseline = nil
        clearLive()
    }
}
