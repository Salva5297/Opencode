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

    var onTitleChange: ((String) -> Void)?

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
        } catch {
            let message = error.localizedDescription
            if message != lastError { lastError = message }
        }
    }

    /// The thread already closed the turn's message: the stream is superfluous
    /// and is dropped. It is compared with the current message's id so the new
    /// turn is not released just because the previous one is closed.
    private func reconcileLive() {
        guard !partsState.isEmpty, let messageID = activityState.messageID else { return }
        if messages.contains(where: { $0.id == messageID && $0.isFinished }) {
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

        if agentID != info.selection.agent { agentID = info.selection.agent }
        if model != info.selection.model { model = info.selection.model }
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
        // The turn ended: if the compaction was never seen, stop waiting for
        // it so the loading symbol does not stay forever.
        isCompacting = false
        compactionBaseline = nil
        clearLive()
    }
}
