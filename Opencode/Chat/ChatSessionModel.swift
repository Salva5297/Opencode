import Foundation

/// State of a chat tab. The real thread lives on the server; only what the tab
/// shows and its progress are kept here.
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

    /// Tokens the conversation's context occupies. The limit comes from the
    /// chosen model and is set by the view, from the server catalogue.
    @Published var contextUsed: Int?

    /// Compaction asked for from the app and not finished yet. While it lasts
    /// the session keeps running even if the thread's last message is the
    /// previous one: so the thread keeps being polled and the summary in
    /// progress is seen.
    @Published var isCompacting = false
    /// Compaction that was already in the thread when the new one was asked
    /// for. The new one is recognised by carrying another id.
    private var compactionBaseline: String?

    /// Agent and model the session uses on the server. They are read from the
    /// server itself and changed with `POST /api/session/{id}/agent|model`.
    @Published var agentID: String?
    @Published var model: ModelRef?
    @Published var isSwitching = false

    /// What the agent is doing right now, reduced from the server events. It
    /// is the activity bar and what the tab says.
    @Published private(set) var activity = AgentActivity()
    /// The steps arriving through the stream that the thread does not carry
    /// yet.
    @Published private(set) var liveParts: [LivePart] = []

    /// Authoritative state of the turn. It is published as a copy, at most
    /// every 50 ms, so a token does not invalidate the view even once.
    private var activityState = AgentActivity()
    private var partsState: [LivePart] = []
    private var flushTask: Task<Void, Never>?
    /// A reading from the server is already in flight. The poll, the end of the
    /// turn, the reconnection and the pull-to-refresh may find each other, and
    /// two readings at once left the thread jumping back and forth.
    private var isRefreshing = false
    /// Number of the turn: it goes up in `markTurnStarted` and every end
    /// notice refers to its own, so the notice of a finished turn never
    /// closes the next one.
    private(set) var turnToken = 0
    /// When the turn started and whether its answer is already in the thread:
    /// while it is not, the thread is read even if no notice arrives.
    private var turnStartedAt: Date?
    private var turnSettled = false
    /// The end of the turn being waited for, so its notice arriving twice
    /// does not wait for it twice.
    private var settlingToken: Int?

    var onTitleChange: ((String) -> Void)?
    /// El turno acaba de terminar, con lo que pasó: la app lo avisa con una
    /// notificación cuando no lo está mirando.
    var onTurnEnd: ((TurnOutcome) -> Void)?

    init(sessionID: String, title: String? = nil) {
        self.sessionID = sessionID
        self.title = title ?? "Sesión"
    }

    /// The thread with the stream's steps on top. `messages` is still the
    /// server's truth; this only fills in what has not arrived yet.
    var transcript: [ChatMessage] {
        ChatOverlay.merge(
            messages,
            live: liveParts,
            active: activity.isActive,
            messageID: activity.messageID
        )
    }

    /// A server event: reduced into the turn's state. Duplicates and late ones
    /// are discarded by the reducer itself.
    func apply(event: ServerEvent) {
        AgentActivityReducer.apply(event, to: &activityState, parts: &partsState)
        schedulePublish()
    }

    /// Publishes what the reducer has gathered, without an update per token.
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
        syncLiveActivity()
    }

    /// The Dynamic Island and the Lock Screen follow the turn: started when the
    /// agent begins, kept in step while it runs and closed, saying how it went,
    /// when it stops. An idle chat has never started one, so nothing is done.
    private func syncLiveActivity() {
        let turn = activityState

        if turn.isActive {
            TurnLiveActivity.shared.report(
                sessionID: sessionID,
                chatTitle: title,
                turn: turn,
                waiting: !permissions.isEmpty
            )
            return
        }

        // The end of a turn normally comes through `markIdle`; a failure or an
        // interruption does not, and its card must say how it went.
        switch turn.phase {
        case .failed(let message):
            TurnLiveActivity.shared.finish(sessionID: sessionID, outcome: .failed(message))
        case .interrupted(let message):
            TurnLiveActivity.shared.finish(sessionID: sessionID, outcome: .interrupted(message))
        case .idle, .starting, .thinking, .writing, .preparingTool, .runningTool,
             .waitingPermission, .waitingForm, .compacting, .retrying, .finishing:
            break
        }
    }

    /// Drops the stream's steps: the thread rules.
    func clearLive() {
        flushTask?.cancel()
        flushTask = nil
        activityState = AgentActivity()
        partsState = []
        publishActivity()
    }

    func refresh(client: OpenCodeClient) async {
        guard !isRefreshing else { return }

        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let values = try await client.messages(sessionID: sessionID)
            let parsed = ChatMessageParser.messages(from: values)

            // Publishing an unchanged value invalidates the whole thread anyway,
            // and the thread is read again every 1.5 s while the turn runs: a
            // long conversation was rebuilt on every reading.
            if parsed != messages { messages = parsed }

            let used = ChatContextReader.usedTokens(from: values)
            if used != contextUsed { contextUsed = used }

            if !loaded { loaded = true }
            if lastError != nil { lastError = nil }

            settleCompaction()
            reconcileLive()
            reconcileStatus()

            // El hilo ya trae la respuesta del turno: no se sigue leyendo
            // solo, y el aviso de fin ya no tiene nada que esperar.
            if ChatRunState.isFinished(messages) {
                turnSettled = true
                turnStartedAt = nil
            }
        } catch {
            let message = error.localizedDescription
            if message != lastError { lastError = message }
        }
    }

    /// The thread already closed the turn's message: the stream is superfluous
    /// and is dropped. It is compared with the current message's id so the new
    /// turn is not released just because the previous one is closed.
    private func reconcileLive() {
        guard !partsState.isEmpty else { return }

        // El hilo ya cerró el mensaje del turno: el flujo sobra y se tira. Con
        // el id del mensaje se compara con el del turno; sin él —el servidor no
        // siempre lo manda—, vale el último mensaje del agente ya cerrado, que
        // si no dejaba el flujo encima del resultado para siempre.
        if let messageID = activityState.messageID {
            if messages.contains(where: { $0.id == messageID && $0.isFinished }) {
                clearLive()
            }
            return
        }

        if let index = messages.lastIndex(where: { $0.role == .assistant }),
           messages[index].isFinished,
           !messages[(index + 1)...].contains(where: { $0.role == .user }) {
            clearLive()
        }
    }

    /// The thread rules over the status: if the agent already closed its
    /// message and no step is working, the session is not running even if the
    /// end notice never arrived or was lost.
    func reconcileStatus() {
        guard status.isRunning, !isCompacting, ChatRunState.isFinished(messages) else { return }
        markIdle()
    }

    /// Stops waiting for the requested compaction once the new one is in the
    /// thread and has finished (or failed and says so).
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

        // The title is announced only when it really changed: it is written in
        // the tab, and writing it again on every reading (every 1.5 s while the
        // turn runs) redrew the tab strip and the whole window.
        if let value = info.title, !value.isEmpty, value != title {
            title = value
            onTitleChange?(value)
        }

        // Mientras la app cambia la selección, el servidor aún devuelve la
        // anterior: se deja la de la app, que es la que se está aplicando.
        if !isSwitching {
            if agentID != info.selection.agent { agentID = info.selection.agent }
            if model != info.selection.model { model = info.selection.model }
        }
    }

    func load(client: OpenCodeClient) async {
        await refreshInfo(client: client)
        guard !loaded else { return }
        await refresh(client: client)
        await refreshPermissions(client: client)
    }

    /// Changes the model and its power level (variant) on the server.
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

    /// Changes the agent on the server.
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

    /// Runs a server slash command (`/init`, `/compact`, the project's own…).
    /// The text goes whole, with its arguments.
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
            // The turn has just started: the server may take a while to
            // publish the agent's message, so the tab is marked as running
            // when the thread is read, not before (so reading it does not
            // leave it at "ready").
            status = .running
            markTurnStarted()
        } catch {
            lastError = error.localizedDescription
        }

        isSending = false
    }

    /// Compacts the conversation (`/compact`). The server queues the summary
    /// and runs it itself: the tab goes into running to show the process and,
    /// as soon as the summary appears in the thread, stops waiting.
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

        // The same list is not published again: with the poll every 1.5 s the
        // chat was invalidated for nothing.
        if values != permissions { permissions = values }
        if !values.isEmpty, status != .awaitingPermission {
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

    /// The turn starts in the app before the server announces it: the bar says
    /// "Preparing" from the first instant, with no empty gap.
    func markTurnStarted() {
        // Un turno nuevo deja atrás el flujo y el aviso del anterior: si el
        // aviso seguía «terminando» —o un settle del turno previo aún andaba—
        // el turno nuevo no empezaba y se quedaba sin resultado.
        turnToken += 1
        turnStartedAt = Date()
        turnSettled = false
        settlingToken = nil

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
        // Lo que pasó en el turno que acaba de terminar: la tarjeta lo cuenta
        // y la app avisa de ello con una notificación.
        let wasRunning = status.isRunning || activityState.isActive
        let outcome: TurnOutcome

        switch activityState.phase {
        case .failed(let message):
            outcome = .failed(message)
        case .interrupted(let message):
            outcome = .interrupted(message)
        default:
            outcome = .finished
        }

        if permissions.isEmpty {
            status = .idle
        }
        // The turn ended: if the compaction was never seen, stop waiting for
        // it so the loading symbol does not stay forever.
        isCompacting = false
        compactionBaseline = nil

        if ChatRunState.hasResult(messages) {
            turnSettled = true
            turnStartedAt = nil
            clearLive()
        } else {
            // La respuesta que llegó por el flujo se queda: el servidor aún no
            // la tiene en el hilo, y borrarla aquí dejaba el chat sin el
            // resultado justo cuando decía que había terminado.
            flushTask?.cancel()
            flushTask = nil
            activityState = AgentActivity()
            publishActivity()
        }

        // Si el turno ni siquiera había empezado no hay nada que contar.
        guard wasRunning else { return }

        // La tarjeta dice cómo fue y se queda hasta que el usuario la pulse o
        // abra la app; la notificación llega si no está mirando el chat.
        TurnLiveActivity.shared.finish(sessionID: sessionID, outcome: outcome)
        onTurnEnd?(outcome)
    }

    /// El servidor avisa de que el turno ha terminado —o la app lo deduce del
    /// hilo—: antes de soltarlo se sigue leyendo hasta que el hilo trae la
    /// respuesta, porque el mensaje final llega a veces después del aviso y el
    /// chat se quedaba «en espera» sin nada que enseñar.
    ///
    /// La respuesta que ya había llegado por el flujo se queda aunque el
    /// servidor no la mande: nunca se pierde lo que se estaba viendo.
    func settle(client: OpenCodeClient, token: Int) async {
        // El aviso es del turno `token`: si ya ha empezado otro, este es del
        // anterior y no puede cerrar el nuevo, que era lo que dejaba un turno
        // sí y otro sin resultado.
        guard token == turnToken else { return }
        guard settlingToken != token else { return }
        settlingToken = token
        defer { if settlingToken == token { settlingToken = nil } }

        // Un turno que ha fallado o se ha detenido ya tiene su resultado (el
        // error o el aviso): no hay que esperar a un mensaje que no va a venir.
        var stopped = false
        switch activityState.phase {
        case .failed, .interrupted:
            stopped = true
        default:
            break
        }

        // La barra dice que está terminando mientras llega la respuesta.
        if !ChatRunState.hasResult(messages) {
            var finishing = activityState
            finishing.signals.finishing = true
            activityState = finishing
            publishActivity()
        }

        await refresh(client: client)

        // The final message may come a little after the end notice: it is read
        // a few more times, a little apart, before giving up.
        let deadline = Date().addingTimeInterval(20)
        while token == turnToken, !stopped, !ChatRunState.hasResult(messages),
              Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard token == turnToken else { return }
            await refresh(client: client)

            switch activityState.phase {
            case .failed, .interrupted:
                stopped = true
            default:
                break
            }
        }

        // El turno siguiente ya empezó: este aviso no puede cerrarlo.
        guard token == turnToken else { return }

        // Si el servidor no la mandó, al menos se dice, en vez de dejar el
        // chat en «en espera» como si no hubiera nada que esperar.
        if !ChatRunState.hasResult(messages), lastError == nil {
            lastError = L(
                "El servidor no ha enviado la respuesta de este turno.",
                "The server has not sent this turn's answer."
            )
        }

        markIdle()
    }

    /// El turno empezó y aún no tiene su respuesta en el hilo: se sigue
    /// leyendo aunque el aviso de fin no llegue, para que el resultado salga
    /// siempre sin tener que mandar otro prompt.
    var isAwaitingResult: Bool {
        guard !turnSettled, let startedAt = turnStartedAt else { return false }
        return Date().timeIntervalSince(startedAt) < 120
    }
}
