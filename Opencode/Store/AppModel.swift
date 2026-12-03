import Foundation
import SwiftUI

enum ConnectionState: Equatable {
    case unknown
    case connecting
    case connected
    case failed(String)

    var summary: String {
        switch self {
        case .unknown:
            return "Sin conectar"
        case .connecting:
            return "Conectando…"
        case .connected:
            return "Conectado"
        case .failed(let message):
            return message
        }
    }

    var tint: Color {
        switch self {
        case .connected:
            return .green
        case .connecting:
            return .orange
        case .failed:
            return .red
        case .unknown:
            return .secondary
        }
    }
}

enum TabIndicator {
    case running
    case idle
    case permission
    case live
    case offline
    case exited
    case none

    var color: Color {
        switch self {
        case .running:
            return .orange
        case .idle:
            return .green
        case .permission:
            return .purple
        case .live:
            return .green
        case .offline:
            return .orange
        case .exited:
            return .secondary
        case .none:
            return .clear
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var settings: ConnectionSettings
    @Published var password: String

    @Published var tabs: [TabItem] = []
    @Published var activeTabID: UUID?
    @Published var splitTabID: UUID?
    @Published var bottomTabID: UUID?

    @Published var chats: [String: ChatSessionModel] = [:]
    @Published var terminals: [String: TerminalSession] = [:]
    @Published var browsers: [UUID: BrowserModel] = [:]
    @Published var files: [UUID: FileDocument] = [:]

    @Published var connection: ConnectionState = .unknown
    @Published var eventsConnected = false
    @Published var lastError: String?
    @Published var serverVersion: String?
    @Published var isBootstrapped = false
    @Published var servers: [ServerBookmark] = []
    @Published var activeServerID: UUID?

    /// Active server's catalogue: models, agents and slash commands. It is the
    /// same for every tab and is reloaded on connect.
    @Published var models: [ModelInfo] = []
    @Published var agents: [AgentInfo] = []
    @Published var commands: [SlashCommand] = []
    @Published var isCatalogLoading = false
    /// When the catalogue was last read. Opening a chat reads it again only
    /// after a while, so the menus pick up an agent installed meanwhile
    /// without asking the server for every tab.
    private var lastCatalogLoad: Date?
    /// Second reading scheduled after connecting: an OpenCode server loads the
    /// project's agents (and its plugins) for a folder the first time it is
    /// asked for it, so the first answer can carry only the built-ins.
    private var catalogRefreshTask: Task<Void, Never>?

    /// Visible section of the app. It lives here so opening a file from Files
    /// leads straight to the code tab.
    @Published var activeSection: RootSection = .work

    /// Language chosen in Settings. Changing it restarts the views.
    @Published var language: AppLanguage = AppLanguage.stored()

    /// Whether the agent's permissions are announced with notifications, so
    /// they can be answered with the app closed or in the background. On
    /// unless turned off in Settings.
    @Published var notifiesPermissions: Bool = PermissionAlerts.isEnabled()

    /// Whether the end of a turn is announced with a notification when the app
    /// is not showing that chat. On unless turned off in Settings.
    @Published var notifiesTurns: Bool = TurnNotifier.isEnabled()

    /// Último agente elegido por el usuario: al abrir una sesión nueva (o una
    /// que el servidor no ha configurado) se aplica de nuevo, para que no
    /// haya que elegirlo cada vez.
    var lastAgentID: String? {
        get { UserDefaults.standard.string(forKey: Self.lastAgentIDKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.lastAgentIDKey) }
    }

    /// Último modelo y esfuerzo (variante) elegidos por el usuario.
    var lastModel: ModelRef? {
        get {
            guard let data = UserDefaults.standard.data(forKey: Self.lastModelKey),
                  let value = try? JSONDecoder().decode(ModelRef.self, from: data)
            else { return nil }
            return value
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.lastModelKey) }
    }

    private static let lastAgentIDKey = "opencode.lastAgent.v1"
    private static let lastModelKey = "opencode.lastModel.v1"

    private var eventStream: EventStream?
    private var refreshTasks: [String: Task<Void, Never>] = [:]
    private var hasLoadedWorkspace = false
    private var pendingReconnect = false
    private var isConnecting = false
    private var serverDirectoryCache: String?
    private var knownDirectories: [String: Bool] = [:]

    /// OpenCode 2.2 brings persistent terminals, which live inside a server
    /// session. `POST /api/pty` (the classic PTY) answers 500 in that
    /// version, so what `capabilities` announces is used.
    private(set) var supportsPersistentPTY = false

    /// Server session that hosts the app's persistent terminals.
    private var terminalHostSessionID: String?

    init() {
        var bookmarks = ServerBookmarksStorage.load()
        var activeID = ServerBookmarksStorage.loadActiveID()

        AppLanguage.current = AppLanguage.stored()

        // Earlier versions stored a single server: it becomes the first
        // bookmark, keeping its password and its tabs.
        if !ServerBookmarksStorage.hasStored(), let legacy = SettingsStorage.load() {
            let bookmark = ServerBookmark(
                baseURL: legacy.baseURL,
                username: legacy.username,
                defaultDirectory: legacy.defaultDirectory
            )
            Keychain.save(Keychain.load(), account: bookmark.keychainAccount)
            if let state = WorkspaceStorage.load() {
                WorkspaceStorage.save(state, for: bookmark.id)
            }
            bookmarks = [bookmark]
            activeID = bookmark.id
            ServerBookmarksStorage.save(bookmarks)
            ServerBookmarksStorage.saveActiveID(activeID)
        }

        if !bookmarks.contains(where: { $0.id == activeID }) {
            activeID = bookmarks.first?.id
        }
        let active = bookmarks.first { $0.id == activeID }

        self.servers = bookmarks
        self.activeServerID = activeID
        self.settings = active?.connectionSettings ?? ConnectionSettings()
        self.password = active.map { Keychain.load(account: $0.keychainAccount) } ?? ""

        PermissionNotifier.shared.configure(serverName: active?.displayName)

        // Una notificación de un turno terminado que se pulsa abre su chat.
        NotificationCenter.default.addObserver(
            forName: .turnNotificationOpened,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let sessionID = note.object as? String else { return }
            Task { await self?.openSession(sessionID) }
        }
    }

    /// Changes the app's language and saves it for the next launch.
    func setLanguage(_ value: AppLanguage) {
        language = value
        value.save()
    }

    /// Text in the app's language.
    func t(_ spanish: String, _ english: String) -> String {
        language.isEnglish ? english : spanish
    }

    var client: OpenCodeClient? {
        guard activeServerID != nil else { return nil }
        return OpenCodeClient(settings: settings, password: password)
    }

    var activeBookmark: ServerBookmark? {
        servers.first { $0.id == activeServerID }
    }

    /// What is needed to pair another device with the active server.
    var activePairing: ServerPairing? {
        guard let bookmark = activeBookmark,
              let base = ServerPairing.normalizedBaseURL(settings.baseURL)
        else {
            return nil
        }

        return ServerPairing(
            baseURL: base,
            username: settings.username,
            password: password,
            directory: settings.defaultDirectory,
            name: bookmark.name
        )
    }

    /// Starting directory for the file tree: the active terminal's or, if
    /// none, the sessions' default folder. The tree itself shows the whole
    /// system from `/`.
    var filesDirectory: String {
        if let item = activeTab, case .terminal(_, let cwd) = item.tab, !cwd.isEmpty {
            return cwd
        }

        let configured = settings.defaultDirectory
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return configured
    }

    /// File tree root, configurable per server in Settings.
    var filesRootDirectory: String {
        settings.normalizedFilesDirectory
    }

    /// Changes only the tree's root, without reconnecting or touching tabs.
    func setFilesRoot(_ path: String) {
        let value = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value != settings.filesDirectory else { return }

        settings.filesDirectory = value
        SettingsStorage.save(settings)
        updateActiveBookmark { $0.filesDirectory = value }
    }

    /// Opens a server file in its own tab, or focuses the one that already
    /// has it open, and leads to the sessions section to see it.
    func openFile(path: String, directory: String) {
        activeSection = .work

        if let existing = tabs.first(where: {
            guard case .file(let existingPath, let existingDirectory) = $0.tab else {
                return false
            }
            return existingPath == path && existingDirectory == directory
        }) {
            selectTab(existing.id)
            return
        }

        let item = TabItem(tab: .file(path: path, directory: directory))
        files[item.id] = FileDocument(path: path, directory: directory)
        addsTab(item)
    }

    var activeTab: TabItem? {
        guard let activeTabID else { return nil }
        return tab(activeTabID)
    }

    var splitCompanion: TabItem? {
        guard let splitTabID else { return nil }
        return tab(splitTabID)
    }

    var bottomCompanion: TabItem? {
        guard let bottomTabID else { return nil }
        return tab(bottomTabID)
    }

    // MARK: - Lifecycle

    func bootstrap() async {
        guard !hasLoadedWorkspace else { return }
        hasLoadedWorkspace = true

        loadWorkspace()
        await connect()
        isBootstrapped = true

        PermissionNotifier.shared.configure(serverName: activeBookmark?.displayName)
        PermissionNotifier.shared.setForeground(true, visibleSessionID: activeTab?.tab.chatSessionID)
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            let visible = activeTab?.tab.chatSessionID
            PermissionNotifier.shared.setForeground(true, visibleSessionID: visible)
            TurnNotifier.shared.setForeground(true, visibleSessionID: visible)
            TurnNotifier.shared.prepare()

            // El usuario abre la app: las tarjetas de los turnos que ya han
            // terminado se retiran. No se van solas, pero al abrir la app sí.
            TurnLiveActivity.shared.dismissFinished()

            // A permission may have been answered from a notification while
            // the app was away: the chat cards are brought in line again.
            Task { await refreshChatPermissions() }
            if pendingReconnect || !eventsConnected {
                pendingReconnect = false
                Task { await connect() }
            }
            // The poll of the thread is a task that can be suspended with the
            // app: it is started again for the chats that are still running,
            // so a turn does not stay frozen until the next event.
            for (sessionID, chat) in chats
            where chat.status.isRunning || chat.isAwaitingResult {
                scheduleRefresh(sessionID: sessionID)
            }
            // Los agentes, modelos y comandos pueden haberse instalado o
            // cambiado mientras la app estaba fuera: se vuelve a leer el
            // catálogo del servidor para que aparezcan sin reiniciar, con una
            // segunda lectura por si el servidor aún no los había registrado.
            Task { await loadCatalog(force: true) }
            scheduleCatalogRefresh()
        case .background, .inactive:
            // On the way out, one last look before iOS suspends the app, and
            // the background refresh is queued so Permissions are not missed.
            PermissionNotifier.shared.setForeground(false, visibleSessionID: nil)
            TurnNotifier.shared.setForeground(false, visibleSessionID: nil)
            BackgroundPermissionCheck.schedule()
            Task { await PermissionNotifier.shared.pollServer() }
        @unknown default:
            break
        }
    }

    func connect() async {
        // Connecting twice at once (the start, a return to the foreground and
        // the reconnect button) opened two event streams and two polls for the
        // same server, and the app was reading everything twice.
        guard !isConnecting else { return }

        guard activeServerID != nil, let client else {
            connection = activeServerID == nil
                ? .unknown
                : .failed("La dirección del servidor no es válida. Revísala en Ajustes.")
            return
        }

        isConnecting = true
        defer { isConnecting = false }

        connection = .connecting

        do {
            let info = try await client.serverInfo()
            apply(serverInfo: info)
            connection = .connected
            lastError = nil
        } catch {
            // The server may have stopped asking for a password (for example,
            // when started without OPENCODE_SERVER_PASSWORD). If the saved one
            // gives 401, it is retried without it and, if that works, it is
            // forgotten for this server.
            if await retryWithoutPasswordIfUnauthorized(error) {
                return
            }
            connection = .failed(error.localizedDescription)
            return
        }

        startEvents(client)
        await loadCatalog(force: true)
        await refreshAll()
        scheduleCatalogRefresh()
    }

    /// Reads the catalogue again a moment after connecting, because a server
    /// registers the project's agents and the plugins' when it resolves the
    /// folder: reading it at once can find the built-ins alone.
    private func scheduleCatalogRefresh(after seconds: Double = 1.5) {
        catalogRefreshTask?.cancel()
        catalogRefreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            await self.loadCatalog(force: true)
        }
    }

    /// Loads the server's models, agents and commands. A failure here does not
    /// break the app: the chat menus keep whatever they had.
    ///
    /// The agents are read for the folder the app works in and for the
    /// server's own, and both lists are merged: the catalogue is loaded per
    /// location, so a folder the app has not opened leaves its agents out of
    /// the answer and the menu used to show only the built-ins.
    func loadCatalog(force: Bool = false) async {
        guard let client, !isCatalogLoading else { return }
        if !force, let last = lastCatalogLoad, Date().timeIntervalSince(last) < 8 {
            return
        }

        isCatalogLoading = true
        defer { isCatalogLoading = false }

        let directory = await resolveDirectory(settings.defaultDirectory)

        if let values = try? await client.models(directory: directory) {
            models = values
        }

        var lists: [[AgentInfo]] = []
        if !directory.isEmpty, let values = try? await client.agents(directory: directory) {
            lists.append(values)
        }
        if let values = try? await client.agents() {
            lists.append(values)
        }

        if !lists.isEmpty {
            var merged: [AgentInfo] = []
            var seen: Set<String> = []
            for list in lists {
                for agent in list where seen.insert(agent.id).inserted {
                    merged.append(agent)
                }
            }
            if merged != agents { agents = merged }
        }

        if let values = try? await client.commands(directory: directory) {
            commands = values
        }

        if !lists.isEmpty {
            lastCatalogLoad = Date()
        }
    }

    private func retryWithoutPasswordIfUnauthorized(_ error: Error) async -> Bool {
        guard let clientError = error as? OpenCodeClientError,
              case .http(401, _) = clientError,
              !password.isEmpty,
              let open = OpenCodeClient(settings: settings, password: "")
        else {
            return false
        }

        do {
            let info = try await open.serverInfo()
            if let bookmark = activeBookmark {
                Keychain.delete(account: bookmark.keychainAccount)
            }
            password = ""
            apply(serverInfo: info)
            connection = .connected
            lastError = nil
            startEvents(open)
            await refreshAll()
            return true
        } catch {
            return false
        }
    }

    /// Saves the version and what the server can do, which decides how
    /// terminals are opened.
    private func apply(serverInfo info: JSONValue) {
        serverVersion = info["version"]?.stringValue
        let version = serverVersion
        updateActiveBookmark { $0.serverVersion = version }

        let persistent = info["capabilities"]?["persistentPty"]?.boolValue ?? false
        supportsPersistentPTY = persistent
    }

    func apply(settings newSettings: ConnectionSettings, password newPassword: String) async {
        // Pasting the connect link into the address field: the code is
        // redeemed and only the server is saved, not the path with the code.
        if let pairing = ServerPairing.manual(
            url: newSettings.baseURL,
            username: newSettings.username,
            password: newPassword,
            directory: newSettings.defaultDirectory
        ), pairing.hasConnectCode {
            await addServer(pairing)
            return
        }

        let changed = newSettings != settings || newPassword != password

        settings = newSettings
        password = newPassword
        SettingsStorage.save(newSettings)

        // With no saved server, the form creates the first one.
        guard activeServerID != nil else {
            guard let pairing = ServerPairing.manual(
                url: newSettings.baseURL,
                username: newSettings.username,
                password: newPassword,
                directory: newSettings.defaultDirectory
            ) else {
                connection = .failed("La dirección del servidor no es válida.")
                return
            }
            await addServer(pairing)
            return
        }

        let normalized = ServerPairing.normalizedBaseURL(newSettings.baseURL) ?? newSettings.baseURL
        updateActiveBookmark { bookmark in
            bookmark.baseURL = normalized
            bookmark.username = newSettings.username
            bookmark.defaultDirectory = newSettings.defaultDirectory
            bookmark.filesDirectory = newSettings.filesDirectory
        }
        if let bookmark = activeBookmark {
            Keychain.save(newPassword, account: bookmark.keychainAccount)
        }

        guard changed else { return }

        eventStream?.stop()
        eventsConnected = false
        stopRefreshes()

        for chat in chats.values {
            chat.loaded = false
        }

        await connect()
    }

    // MARK: - Events

    /// The events the app asks for. Every name has to be one the server knows:
    /// `GET /api/event` only accepts its list of types and, with any other
    /// (the old `location.reload`, for example), it answers 400 and no event
    /// arrives at all.
    private static let subscribedEvents = [
        "session.created",
        "session.idle",
        "session.status",
        "session.execution.started",
        "session.execution.succeeded",
        "session.execution.failed",
        "session.execution.interrupted",
        "session.step.started",
        "session.step.first-token",
        "session.step.ended",
        "session.step.failed",
        "session.text.started",
        "session.text.delta",
        "session.text.ended",
        "session.reasoning.started",
        "session.reasoning.delta",
        "session.reasoning.ended",
        "session.tool.input.started",
        "session.tool.input.delta",
        "session.tool.input.ended",
        "session.tool.called",
        "session.tool.progress",
        "session.tool.success",
        "session.tool.failed",
        "session.retry.scheduled",
        "session.compaction.started",
        "session.compaction.delta",
        "session.compaction.ended",
        "session.compaction.failed",
        "session.renamed",
        "session.agent.selected",
        "session.model.selected",
        "agent.updated",
        "model.updated",
        "provider.updated",
        "config.updated",
        "models-dev.refreshed",
        "plugin.updated",
        "command.updated",
        "skill.updated",
        "location.shutdown",
        "permission.asked",
        "permission.replied",
        "form.created",
        "form.replied",
        "form.cancelled",
        "pty.created",
        "pty.updated",
        "pty.exited",
        "pty.deleted"
    ]

    private static let runningEvents: Set<String> = [
        "session.execution.started",
        "session.step.started",
        "session.step.first-token",
        "session.step.failed",
        "session.text.started",
        "session.text.delta",
        "session.text.ended",
        "session.reasoning.started",
        "session.reasoning.delta",
        "session.reasoning.ended",
        "session.tool.input.started",
        "session.tool.input.delta",
        "session.tool.input.ended",
        "session.tool.called",
        "session.tool.progress",
        "session.tool.success",
        "session.tool.failed",
        "session.retry.scheduled",
        "session.compaction.started",
        "session.compaction.delta"
    ]

    private static let idleEvents: Set<String> = [
        "session.execution.succeeded",
        "session.execution.failed",
        "session.execution.interrupted"
    ]

    /// The server's catalogue changed: an agent, a model, a provider or a
    /// location's configuration was installed, removed or edited, also from
    /// another client. They have no session: read at once, so the menus show
    /// them with the app open.
    private static let catalogEvents: Set<String> = [
        "agent.updated",
        "model.updated",
        "provider.updated",
        "config.updated",
        "models-dev.refreshed",
        "plugin.updated",
        "command.updated",
        "skill.updated",
        "location.shutdown"
    ]

    private func startEvents(_ client: OpenCodeClient) {
        eventStream?.stop()

        guard let request = client.eventStreamRequest(types: Self.subscribedEvents) else {
            return
        }

        let stream = EventStream()
        eventStream = stream

        stream.start(
            request: request,
            fallback: client.eventStreamRequest(),
            onEvent: { [weak self] event in
                self?.handle(event: event)
            },
            onState: { [weak self] connected, message in
                guard let self else { return }

                let wasConnected = self.eventsConnected
                self.eventsConnected = connected

                if connected && !wasConnected {
                    Task { await self.resyncChats() }
                }

                if !connected, let message {
                    self.lastError = message
                }
            }
        )
    }

    /// A session's status inside an event, whether it comes as text
    /// (`"idle"`) or inside an object (`{"type": "idle"}`).
    private static func statusString(_ value: JSONValue?) -> String? {
        guard let value else { return nil }
        return value.stringValue
            ?? value["type"]?.stringValue
            ?? value["status"]?.stringValue
    }

    private func handle(event: ServerEvent) {
        if event.type.hasPrefix("pty.") {
            handlePtyEvent(event)
            return
        }

        // El catálogo cambió en el servidor (un agente, un modelo, un
        // proveedor o la configuración de la carpeta): se vuelve a leer para
        // que los menús lo muestren sin reiniciar la app.
        if Self.catalogEvents.contains(event.type) {
            Task { await loadCatalog(force: true) }
            return
        }

        guard let sessionID = event.sessionID, let chat = chats[sessionID] else {
            return
        }

        // La selección del chat cambió (desde aquí o desde otro cliente): los
        // menús se ponen al día sin volver a leer el hilo.
        if applySelection(event, to: chat) {
            return
        }

        // The pure reducer keeps the whole payload: it decides the turn's
        // phase and the step in progress. The notices below only start or
        // stop the thread's polling.
        chat.apply(event: event)

        if event.type == "permission.asked" {
            handlePermissionAsked(event, chat: chat)
            return
        }

        if event.type == "permission.replied" {
            if let id = event.payload["data"]?["id"]?.stringValue
                ?? event.payload["data"]?["requestID"]?.stringValue {
                chat.removePermission(id: id)
                PermissionNotifier.shared.clear(id: id)
            }
            return
        }

        if event.type == "session.status" {
            let data = event.payload["data"]
            // The server does not always put the status in the same place: it
            // can come as text, as an object or hanging from `status`.
            let status = Self.statusString(data?["status"])
                ?? Self.statusString(data?["type"])
                ?? Self.statusString(data)

            if status == "idle" {
                finishChatRun(chat)
            } else if status == "running" {
                chat.markRunning()
                scheduleRefresh(sessionID: sessionID)
            }
            return
        }

        if Self.runningEvents.contains(event.type) {
            chat.markRunning()
            scheduleRefresh(sessionID: sessionID)
            return
        }

        if Self.idleEvents.contains(event.type) || event.type == "session.idle" {
            finishChatRun(chat)
            return
        }

        // The compaction ended (or failed): the thread is re-read to show its
        // summary, without declaring the turn finished, because the agent may
        // carry on with what it had in hand.
        if event.type == "session.compaction.ended" || event.type == "session.compaction.failed" {
            scheduleRefresh(sessionID: sessionID)
            return
        }

        if event.type == "session.renamed" {
            let title = event.payload["data"]?["title"]?.stringValue
                ?? event.payload["data"]?["info"]?["title"]?.stringValue
            if let title, !title.isEmpty {
                chat.title = title
            }
            return
        }
    }

    /// Puts a chat's menus in line with a selection notice, the one this app
    /// sends and the one another client sends. It is not the thread: the turn
    /// is not read again.
    private func applySelection(_ event: ServerEvent, to chat: ChatSessionModel) -> Bool {
        let data = event.payload["data"] ?? event.payload

        if event.type == "session.agent.selected" || event.type == "agent.selected" {
            let agent = data["agent"]?.stringValue
                ?? data["agentID"]?.stringValue
                ?? data["info"]?["agent"]?.stringValue
            if let agent, !agent.isEmpty, agent != chat.agentID {
                chat.agentID = agent
            }
            return true
        }

        if event.type == "session.model.selected" || event.type == "model.selected" {
            let model = ModelRef.parse(data["model"] ?? data["info"]?["model"])
            if let model, model != chat.model {
                chat.model = model
            }
            return true
        }

        return false
    }

    private func finishChatRun(_ chat: ChatSessionModel) {
        Task {
            // El aviso de fin llega a veces antes que el mensaje final: el
            // hilo se sigue leyendo hasta que trae la respuesta y solo
            // entonces se suelta el turno. Antes se soltaba con una sola
            // lectura, y el chat se quedaba «en espera» sin resultado.
            guard let client else {
                chat.markIdle()
                return
            }

            let sessionID = chat.sessionID
            let token = chat.turnToken
            await chat.settle(client: client, token: token)
            await chat.refreshPermissions(client: client)

            // La pestaña que no se está mirando cuenta el turno acabado.
            if !isActiveChat(sessionID) {
                chat.unreadCount += 1
            }
        }
    }

    private func handlePermissionAsked(_ event: ServerEvent, chat: ChatSessionModel) {
        let data = event.payload["data"]
        var value = data ?? .null
        if value.objectValue == nil {
            value = event.payload
        }

        guard let permission = PermissionRequest.parse(value, sessionID: chat.sessionID) else { return }
        chat.addPermission(permission)

        // A notification so it can be answered with the app in the background
        // or closed; the chat card is not on screen when the chat is not shown.
        PermissionNotifier.shared.post(permission, chatTitle: chat.title)
    }

    private func handlePtyEvent(_ event: ServerEvent) {
        guard let ptyID = EventRouter.ptyID(in: event.payload) else { return }
        let data = event.payload["data"]
        let exitCode = data?["exitCode"]?.intValue

        switch event.type {
        case "pty.exited":
            if let session = terminals[ptyID] {
                session.status = .exited(exitCode)
            }
        case "pty.deleted":
            terminals[ptyID]?.status = .exited(exitCode)
        default:
            break
        }
    }

    /// Thread polling while the turn runs. The event stream draws the phase
    /// and the step of the moment; `/message` is still the thread's truth
    /// (what is read, copied and survives a reconnection), so it is requested
    /// every 1.5 s. It used to be 400 ms per event and, with a turn that never
    /// stopped sending deltas, it never got to refresh.
    private func scheduleRefresh(sessionID: String) {
        guard refreshTasks[sessionID] == nil else { return }

        refreshTasks[sessionID] = Task { [weak self] in
            var quiet = 0

            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, !Task.isCancelled else { break }
                guard let chat = self.chats[sessionID] else { break }

                await self.refreshChat(sessionID, countUnread: false)

                // Se sigue leyendo mientras el turno trabaja **y** hasta que su
                // respuesta está en el hilo: el aviso de fin puede no llegar o
                // llegar antes que el mensaje, y el resultado tiene que salir
                // sin mandar otro prompt.
                if chat.status.isRunning || chat.isAwaitingResult {
                    quiet = 0
                } else {
                    quiet += 1
                    if quiet >= 2 { break }
                }
            }

            self?.refreshTasks[sessionID] = nil
        }
    }

    /// Reloads the open chats' permissions, after one may have been answered
    /// from a notification with the app away.
    private func refreshChatPermissions() async {
        guard let client else { return }

        for item in tabs {
            guard case .chat(let sessionID) = item.tab, let chat = chats[sessionID] else {
                continue
            }
            await chat.refreshPermissions(client: client)
        }
    }

    /// On reconnect, **all** open chat tabs are resynchronised, not just the
    /// visible one: the stream may have been lost while they were in the
    /// background.
    private func resyncChats() async {
        guard let client else { return }

        for item in tabs {
            guard case .chat(let sessionID) = item.tab,
                  let chat = chats[sessionID]
            else {
                continue
            }
            await chat.refresh(client: client)
            await chat.refreshPermissions(client: client)
        }
    }

    // MARK: - Refreshes

    func refreshAll() async {
        guard let client else { return }

        if models.isEmpty || agents.isEmpty || commands.isEmpty {
            await loadCatalog(force: true)
        }

        for item in tabs {
            switch item.tab {
            case .chat(let sessionID):
                // A tab opened while the server was unreachable has no model
                // yet: it is built here, now that the connection is back.
                ensureReady(item)
                guard let chat = chats[sessionID] else { continue }
                await chat.refreshInfo(client: client)
                if isActiveChat(sessionID) {
                    await chat.refresh(client: client)
                    await chat.refreshPermissions(client: client)
                }
            case .terminal:
                ensureReady(item)
            case .browser, .file:
                continue
            }
        }

        await refreshTerminalStatuses(client: client)

        if let sessionID = activeTab?.tab.chatSessionID {
            await refreshChat(sessionID, countUnread: false)
        }
    }

    private func refreshChat(_ sessionID: String, countUnread: Bool) async {
        guard let client, let chat = chats[sessionID] else { return }

        await chat.refresh(client: client)

        if countUnread && !isActiveChat(sessionID) {
            chat.unreadCount += 1
        }
    }

    private func refreshTerminalStatuses(client: OpenCodeClient) async {
        let live = terminals.values.filter { $0.status.isLive }
        guard !live.isEmpty else { return }

        let persistent = live.filter(\.isPersistent)
        if !persistent.isEmpty {
            var infos: [String: PtyInfo] = [:]
            var listed = false

            if let host = await terminalHostSession(
                client: client,
                directory: "",
                create: false
            ), let values = try? await client.persistentPTYs(sessionID: host) {
                for info in values {
                    infos[info.id] = info
                }
                listed = true
            }

            for session in persistent {
                if let info = infos[session.ptyID] {
                    if !info.isRunning {
                        session.status = .exited(info.exitCode)
                    }
                } else if listed {
                    session.status = .exited(nil)
                }
            }
        }

        let classic = live.filter { !$0.isPersistent }
        let directories = Set(classic.map(\.cwd).filter { !$0.isEmpty })

        for directory in directories {
            guard let infos = try? await client.listPTYs(directory: directory) else { continue }
            var byID: [String: PtyInfo] = [:]
            for info in infos {
                byID[info.id] = info
            }

            for session in classic where session.cwd == directory {
                if let info = byID[session.ptyID] {
                    if !info.isRunning {
                        session.status = .exited(info.exitCode)
                    }
                } else {
                    session.status = .exited(nil)
                }
            }
        }
    }

    /// Server session where the persistent terminals live. One created
    /// earlier by the app is looked up and, if there is none, it is created
    /// with `create: true`.
    private func terminalHostSession(
        client: OpenCodeClient,
        directory: String,
        create: Bool = true
    ) async -> String? {
        if let terminalHostSessionID {
            return terminalHostSessionID
        }

        if let sessions = try? await client.sessions(),
           let host = sessions.first(where: { $0.isTerminalHost }) {
            terminalHostSessionID = host.id
            return host.id
        }

        guard create else { return nil }

        guard let session = try? await client.createSession(
            title: "Terminal",
            directory: directory,
            metadata: ["app": "opencode-ios", "kind": "terminal"]
        ) else {
            return nil
        }

        terminalHostSessionID = session.id
        return session.id
    }

    /// Creates the terminal on the server with the matching endpoint: 2.2's
    /// persistent one or the classic one of earlier versions.
    private func createTerminal(
        client: OpenCodeClient,
        directory: String,
        title: String
    ) async throws -> PtyInfo {
        if supportsPersistentPTY,
           let host = await terminalHostSession(client: client, directory: directory),
           let info = try? await client.createPersistentPTY(
               sessionID: host,
               directory: directory,
               title: title,
               cols: 80,
               rows: 24
           ) {
            return info
        }

        if !supportsPersistentPTY {
            do {
                return try await client.createPTY(directory: directory, title: title)
            } catch {
                // A new server that does not announce the capability: the
                // persistent terminal is tried before accepting the error.
                if let host = await terminalHostSession(client: client, directory: directory),
                   let info = try? await client.createPersistentPTY(
                       sessionID: host,
                       directory: directory,
                       title: title,
                       cols: 80,
                       rows: 24
                   ) {
                    supportsPersistentPTY = true
                    return info
                }
                throw error
            }
        }

        return try await client.createPTY(directory: directory, title: title)
    }

    func refreshActiveChatIfNeeded() async {
        guard let sessionID = activeTab?.tab.chatSessionID,
              let chat = chats[sessionID],
              let client
        else {
            return
        }
        await chat.load(client: client)
    }

    // MARK: - Tabs

    func tab(_ id: UUID) -> TabItem? {
        tabs.first { $0.id == id }
    }

    func title(for item: TabItem) -> String {
        if let custom = item.customTitle, !custom.isEmpty {
            return custom
        }
        if let override = item.titleOverride, !override.isEmpty {
            return override
        }

        switch item.tab {
        case .chat(let sessionID):
            return chats[sessionID]?.title ?? "Sesión"
        case .terminal(let ptyID, let cwd):
            if let title = terminals[ptyID]?.title, !title.isEmpty {
                return title
            }
            let name = (cwd as NSString).lastPathComponent
            return name.isEmpty ? "Terminal" : name
        case .browser(_, let title):
            return title.isEmpty ? "Navegador" : title
        case .file(let path, _):
            let name = (path as NSString).lastPathComponent
            return name.isEmpty ? "Archivo" : name
        }
    }

    func statusText(for item: TabItem) -> String? {
        switch item.tab {
        case .chat(let sessionID):
            return chats[sessionID]?.status.label
        case .terminal(let ptyID, _):
            return terminals[ptyID]?.status.label
        case .browser, .file:
            return nil
        }
    }

    func indicator(for item: TabItem) -> TabIndicator {
        switch item.tab {
        case .chat(let sessionID):
            guard let chat = chats[sessionID] else { return .none }
            switch chat.status {
            case .running:
                return .running
            case .awaitingPermission:
                return .permission
            case .idle:
                return .idle
            case .failed:
                return .offline
            case .unknown:
                return .none
            }
        case .terminal(let ptyID, _):
            guard let session = terminals[ptyID] else { return .none }
            switch session.status {
            case .running:
                return .live
            case .connecting:
                return .running
            case .exited:
                return .exited
            case .disconnected:
                return .offline
            }
        case .browser, .file:
            return .none
        }
    }

    func unread(for item: TabItem) -> Int {
        guard case .chat(let sessionID) = item.tab else { return 0 }
        return chats[sessionID]?.unreadCount ?? 0
    }

    func isActiveChat(_ sessionID: String) -> Bool {
        activeTab?.tab.chatSessionID == sessionID
    }

    func addsTab(_ item: TabItem) {
        tabs.append(item)
        selectTab(item.id)
    }

    func selectTab(_ id: UUID) {
        guard let item = tab(id) else { return }
        activeTabID = id
        markRead(item)

        // The chat on screen shows its permissions in the chat card, so no
        // banner is posted on top of it.
        PermissionNotifier.shared.setVisibleChat(item.tab.chatSessionID)
        TurnNotifier.shared.setVisibleChat(item.tab.chatSessionID)

        // El chat se abre: el aviso de su último turno ya no hace falta.
        if let sessionID = item.tab.chatSessionID {
            TurnNotifier.shared.clear(sessionID: sessionID)
        }

        if splitTabID == id { splitTabID = nil }
        if bottomTabID == id { bottomTabID = nil }

        ensureReady(item)
        persist()
    }

    func selectRelative(_ offset: Int) {
        guard let activeTabID,
              let index = tabs.firstIndex(where: { $0.id == activeTabID }),
              !tabs.isEmpty
        else {
            return
        }

        let count = tabs.count
        let next = (index + offset + count) % count
        selectTab(tabs[next].id)
    }

    func selectIndex(_ number: Int) {
        guard number >= 1, number <= tabs.count else { return }
        selectTab(tabs[number - 1].id)
    }

    private func markRead(_ item: TabItem) {
        if case .chat(let sessionID) = item.tab {
            chats[sessionID]?.unreadCount = 0
        }
    }

    func ensureReady(_ item: TabItem) {
        switch item.tab {
        case .chat(let sessionID):
            let chat: ChatSessionModel
            if let existing = chats[sessionID] {
                chat = existing
            } else {
                chat = ChatSessionModel(sessionID: sessionID)
                chats[sessionID] = chat
                chat.onTitleChange = { [weak self] title in
                    self?.applyChatTitle(title, sessionID: sessionID)
                }
                chat.onTurnEnd = { [weak self] outcome in
                    self?.announceTurnEnd(sessionID: sessionID, outcome: outcome)
                }
            }

            // La pestaña se mantiene aunque no haya conexión: si se abrió con
            // el servidor inaccesible, volver a entrar la carga de nuevo.
            guard let client else { return }
            Task {
                await chat.load(client: client)
                await applyLastSelection(to: chat)
                // Un agente instalado con la app abierta aparece al abrir un
                // chat: el catálogo se vuelve a leer si hace un rato que no
                // se hace (no se pide para cada pestaña).
                await loadCatalog()

                // Un turno que ya estaba en marcha al abrir la pestaña se
                // sigue leyendo hasta tener su respuesta.
                if chat.status.isRunning || chat.isAwaitingResult {
                    scheduleRefresh(sessionID: sessionID)
                }
            }

        case .terminal(let ptyID, let cwd):
            // The same with a terminal: it is created with no client so the tab
            // has its view, and it connects when there is a server.
            if terminals[ptyID] == nil {
                terminals[ptyID] = TerminalSession(
                    ptyID: ptyID,
                    cwd: cwd,
                    title: terminalTitle(for: cwd),
                    info: nil
                )
            }

            guard let client else { return }
            terminals[ptyID]?.connect(client: client)

        case .browser:
            if browsers[item.id] == nil, case .browser(let url, _) = item.tab {
                browsers[item.id] = BrowserModel(url: url)
            }

        case .file(let path, let directory):
            let document: FileDocument
            if let existing = files[item.id] {
                document = existing
            } else {
                document = FileDocument(path: path, directory: directory)
                files[item.id] = document
            }
            Task { await document.load(client: client) }
        }
    }

    /// Aplica al chat el último agente, modelo y esfuerzo elegidos por el
    /// usuario, solo cuando el servidor no ha seleccionado nada propio para esa
    /// sesión. Así cada sesión abierta recupera la elección anterior sin
    /// sobrescribir lo que el servidor ya tiene guardado.
    /// Aplica al chat el último agente y modelo elegidos por el usuario.
    ///
    /// Con `always` los aplica aunque el servidor tenga una selección propia:
    /// una sesión recién creada siempre trae la de serie (`build` y su modelo),
    /// así que sin esto la nueva nunca se abría con lo último usado. Al abrir
    /// una sesión que ya existía se aplican solo si el servidor no tiene nada
    /// guardado para ella, para no pisar lo que ya tiene.
    ///
    /// El modelo lleva su esfuerzo (la variante), así que se aplica con él.
    private func applyLastSelection(to chat: ChatSessionModel, always: Bool = false) async {
        if let last = lastAgentID, isKnown(agent: last),
           always || chat.agentID == nil, chat.agentID != last {
            await selectAgent(last, sessionID: chat.sessionID)
        }

        if let last = lastModel, isKnown(model: last),
           always || chat.model == nil, chat.model != last {
            await selectModel(last, sessionID: chat.sessionID)
        }
    }

    /// `true` si el servidor sigue publicando ese agente. Sin catálogo leído
    /// se da por bueno: lo que importa es aplicar la elección.
    private func isKnown(agent id: String) -> Bool {
        agents.isEmpty || agents.contains { $0.id == id }
    }

    /// `true` si el servidor sigue publicando ese modelo.
    private func isKnown(model ref: ModelRef) -> Bool {
        models.isEmpty || models.contains { $0.id == ref.id && $0.providerID == ref.providerID }
    }

    private func applyChatTitle(_ title: String, sessionID: String) {
        guard let index = tabs.firstIndex(where: { $0.tab.chatSessionID == sessionID }) else {
            return
        }
        tabs[index].titleOverride = title
    }

    /// El turno de un chat ha terminado: con la app fuera —o con otro chat en
    /// pantalla— llega una notificación; con ese chat a la vista no, porque ya
    /// se está viendo.
    private func announceTurnEnd(sessionID: String, outcome: TurnOutcome) {
        guard let chat = chats[sessionID] else { return }
        TurnNotifier.shared.announce(
            sessionID: sessionID,
            chatTitle: visibleTitle(for: chat),
            outcome: outcome
        )
    }

    func updateBrowserTab(id: UUID, url: String, title: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }),
              case .browser(let oldURL, let oldTitle) = tabs[index].tab
        else {
            return
        }

        if oldURL == url && oldTitle == title { return }
        tabs[index].tab = .browser(url: url, title: title)
    }

    func moveTab(_ id: UUID, by offset: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let destination = index + offset
        guard destination >= 0, destination < tabs.count else { return }

        let item = tabs.remove(at: index)
        tabs.insert(item, at: destination)
        persist()
    }

    /// Renames a tab. An empty name goes back to the one the server gives. If
    /// it is a chat tab, the name is also sent to the server so the session
    /// list shows it; if the server cannot rename, it stays only in the tab.
    func renameTab(_ id: UUID, to name: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        tabs[index].customTitle = trimmed.isEmpty ? nil : trimmed
        persist()

        guard case .chat(let sessionID) = tabs[index].tab, !trimmed.isEmpty else { return }

        // The chat header also shows the chosen name, whether or not a server
        // knows how to rename sessions.
        chats[sessionID]?.title = trimmed

        Task {
            guard let client else { return }
            _ = try? await client.renameSession(id: sessionID, title: trimmed)
        }
    }

    /// A chat's visible title: if its tab was renamed by hand, the user's name
    /// rules; otherwise, the one the server gives.
    func visibleTitle(for chat: ChatSessionModel) -> String {
        if let item = tabs.first(where: { $0.tab.chatSessionID == chat.sessionID }),
           let custom = item.customTitle, !custom.isEmpty {
            return custom
        }
        return chat.title
    }

    func closeTab(_ id: UUID, terminate: Bool = false) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let item = tabs[index]

        if case .terminal(let ptyID, _) = item.tab {
            let session = terminals[ptyID]
            session?.close(terminate: terminate, client: client)
            terminals[ptyID] = nil
        }

        browsers[id] = nil
        files[id] = nil
        tabs.remove(at: index)

        if activeTabID == id {
            if tabs.isEmpty {
                activeTabID = nil
            } else {
                activeTabID = tabs[min(index, tabs.count - 1)].id
            }
        }
        if splitTabID == id { splitTabID = nil }
        if bottomTabID == id { bottomTabID = nil }

        persist()
    }

    func setSplit(_ id: UUID?) {
        guard let id, let item = tab(id), item.id != activeTabID else {
            splitTabID = nil
            persist()
            return
        }
        ensureReady(item)
        splitTabID = id
        persist()
    }

    func setBottom(_ id: UUID?) {
        guard let id, let item = tab(id), item.id != activeTabID else {
            bottomTabID = nil
            persist()
            return
        }
        ensureReady(item)
        bottomTabID = id
        persist()
    }

    /// In half-open posture, the bottom half should show a terminal or a
    /// browser if one exists; otherwise it keeps the active tab.
    func chooseBottomCompanionIfNeeded() {
        guard bottomCompanion == nil else { return }
        let candidates = tabs.filter { $0.id != activeTabID }
        let preferred = candidates.first {
            if case .terminal = $0.tab { return true }
            if case .browser = $0.tab { return true }
            return false
        }
        if let preferred {
            ensureReady(preferred)
            bottomTabID = preferred.id
            persist()
        }
    }

    // MARK: - Create

    func newChat() async {
        guard let client else {
            lastError = "Configura el servidor en Ajustes."
            return
        }

        do {
            // La sesión nueva nace ya con el último agente, modelo y esfuerzo
            // elegidos: `POST /api/session` los acepta, así que no llega a
            // usar los del servidor ni un instante. Si el servidor los
            // ignorara, se aplican después con sus rutas.
            let agent = lastAgentID.flatMap { isKnown(agent: $0) ? $0 : nil }
            let model = lastModel.flatMap { isKnown(model: $0) ? $0 : nil }

            let created = try await client.createSession(
                title: nil,
                directory: settings.defaultDirectory,
                agent: agent,
                model: model
            )

            let chat = ChatSessionModel(sessionID: created.id, title: created.title)
            // Lo que el servidor devuelve al crearla es ya la selección con la
            // que se ha creado: las barras la muestran desde el primer dibujo.
            chat.agentID = created.selection.agent
            chat.model = created.selection.model
            chats[created.id] = chat
            chat.onTitleChange = { [weak self] title in
                self?.applyChatTitle(title, sessionID: created.id)
            }
            chat.onTurnEnd = { [weak self] outcome in
                self?.announceTurnEnd(sessionID: created.id, outcome: outcome)
            }

            let item = TabItem(tab: .chat(sessionID: created.id))
            addsTab(item)
            await chat.refreshInfo(client: client)
            await applyLastSelection(to: chat, always: true)
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// The server's default folder (its `cwd`), for when the configured one
    /// does not exist there. The server answers 500 if the location does not
    /// resolve.
    func serverDirectory(client: OpenCodeClient? = nil) async -> String? {
        if let serverDirectoryCache { return serverDirectoryCache }

        guard let client = client ?? self.client else { return nil }

        if let value = try? await client.defaultDirectory(), !value.isEmpty {
            serverDirectoryCache = value
            return value
        }

        return nil
    }

    /// `true` if the server can open that absolute folder.
    func directoryExists(_ directory: String, client: OpenCodeClient) async -> Bool {
        if let known = knownDirectories[directory] { return known }

        let exists = (try? await client.listFiles(path: "", directory: directory)) != nil
        knownDirectories[directory] = exists
        return exists
    }

    /// Directory sent to the server: the requested one if it exists there;
    /// otherwise its own, because a missing folder makes it answer 500.
    func resolveDirectory(_ requested: String) async -> String {
        let trimmed = requested.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let client else { return trimmed }

        if trimmed.hasPrefix("/"), await directoryExists(trimmed, client: client) {
            return trimmed
        }

        if let fallback = await serverDirectory(client: client) {
            return fallback
        }

        return trimmed
    }

    func newTerminal(cwd: String? = nil, title: String? = nil) async {
        guard let client else {
            lastError = "Configura el servidor en Ajustes."
            return
        }

        let requested = (cwd ?? settings.defaultDirectory)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let directory = await resolveDirectory(requested)
        let name = title ?? terminalTitle(for: directory)

        do {
            let info = try await createTerminal(client: client, directory: directory, title: name)
            let effectiveCwd = info.cwd.isEmpty ? directory : info.cwd

            let session = TerminalSession(
                ptyID: info.id,
                cwd: effectiveCwd,
                title: info.title,
                info: info
            )
            session.connect(client: client)
            terminals[info.id] = session

            addsTab(TabItem(tab: .terminal(ptyID: info.id, cwd: effectiveCwd)))
        } catch {
            lastError = error.localizedDescription
        }
    }

    func newBrowser(rawURL: String) {
        let fallback = settings.normalizedBaseURL?.absoluteString ?? "http://192.168.1.10:3000"
        let candidate = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = candidate.isEmpty ? fallback : candidate

        guard let url = BrowserURL.normalize(value) else {
            lastError = "La dirección del navegador no es válida."
            return
        }

        let item = TabItem(tab: .browser(url: url.absoluteString, title: ""))
        browsers[item.id] = BrowserModel(url: url.absoluteString)
        addsTab(item)
    }

    /// Address of the server's web UI, where its configuration is.
    ///
    /// With `tailscale serve` the server is published over HTTPS under the
    /// MagicDNS name (`machine.tailnet.ts.net`), so a saved `http://…ts.net`
    /// is opened over HTTPS to avoid the 404 of the wrong port.
    var serverWebUIAddress: String? {
        guard let base = settings.normalizedBaseURL else { return nil }

        let host = base.host ?? ""
        let isMagicDNS = host.lowercased().hasSuffix(".ts.net")
        let isPlainHTTP = base.scheme?.lowercased() == "http"

        if isMagicDNS, isPlainHTTP {
            return "https://" + host
        }
        return base.absoluteString
    }

    /// Opens OpenCode's configuration in a browser tab.
    func openServerWebUI() {
        guard let address = serverWebUIAddress else {
            lastError = "La dirección del servidor no es válida. Revísala en Ajustes."
            return
        }
        newBrowser(rawURL: address)
    }

    /// Reopens the terminals that are still alive on the server and are not
    /// already in a tab.
    func reopenLiveTerminals() async {
        guard let client else { return }

        var directories = Set<String>()
        let configured = settings.defaultDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !configured.isEmpty {
            directories.insert(await resolveDirectory(configured))
        }
        for item in tabs {
            if let cwd = item.tab.terminalCwd, !cwd.isEmpty {
                directories.insert(cwd)
            }
        }

        var opened = Set(tabs.compactMap { $0.tab.terminalPtyID })

        // Persistent terminals (OpenCode 2.2): they live in the session the
        // app uses for them, not in a specific folder.
        if let host = await terminalHostSession(
            client: client,
            directory: await resolveDirectory(configured),
            create: false
        ), let infos = try? await client.persistentPTYs(sessionID: host) {
            for info in infos where info.isRunning && !opened.contains(info.id) {
                let session = TerminalSession(
                    ptyID: info.id,
                    cwd: info.cwd,
                    title: info.title,
                    info: info
                )
                session.connect(client: client)
                terminals[info.id] = session
                tabs.append(TabItem(tab: .terminal(ptyID: info.id, cwd: info.cwd)))
                opened.insert(info.id)
            }
        }

        for directory in directories {
            guard let infos = try? await client.listPTYs(directory: directory) else { continue }

            for info in infos where info.isRunning && !opened.contains(info.id) {
                let session = TerminalSession(
                    ptyID: info.id,
                    cwd: info.cwd,
                    title: info.title,
                    info: info
                )
                session.connect(client: client)
                terminals[info.id] = session
                tabs.append(TabItem(tab: .terminal(ptyID: info.id, cwd: info.cwd)))
                opened.insert(info.id)
            }
        }

        persist()
    }

    private func terminalTitle(for directory: String) -> String {
        let name = (directory as NSString).lastPathComponent
        return name.isEmpty ? "Terminal" : name
    }

    // MARK: - Chat actions

    func sendPrompt(sessionID: String) async {
        guard let client, let chat = chats[sessionID] else { return }

        // A known slash command runs on the server instead of being sent as
        // a message to the agent.
        if let command = matchCommand(in: chat.draft) {
            switch command.name.lowercased() {
            case "compact":
                await compact(sessionID: sessionID)
                return

            case "new":
                chat.draft = ""
                await newChat()
                return

            default:
                await chat.run(command: command, client: client)
                return
            }
        }

        await chat.send(client: client)

        // Even if the event stream is slow to announce the start —or misses
        // the end—, the thread is polled: its process is seen from the first
        // moment and its answer arrives without sending another prompt.
        if chat.status.isRunning || chat.isAwaitingResult {
            scheduleRefresh(sessionID: sessionID)
        }
    }

    /// Compacts the conversation: `POST /api/session/{id}/compact` with the
    /// body `{"delivery": "steer"}`. Used by the `/compact` command and the
    /// header's context menu.
    func compact(sessionID: String) async {
        guard let client, let chat = chats[sessionID] else { return }
        await chat.compact(client: client)
        if chat.status.isRunning {
            scheduleRefresh(sessionID: sessionID)
        }
    }

    /// OpenCode commands that `/api/command` does not publish but the app can
    /// run (compact) or resolve (new session). The server's own commands win on
    /// duplicates: todo lo que ofrece el servidor se lee directamente de
    /// `GET /api/command`; esto solo rellena los habituales de 2.4.3 si el
    /// servidor no los publica.
    static let builtInCommands: [SlashCommand] = [
        SlashCommand(
            name: "new",
            description: L("Nueva sesión", "New session")
        ),
        SlashCommand(
            name: "sessions",
            description: L("Sesiones del servidor", "Server sessions")
        ),
        SlashCommand(
            name: "models",
            description: L("Modelos disponibles", "Available models")
        ),
        SlashCommand(
            name: "agents",
            description: L("Agentes disponibles", "Available agents")
        ),
        SlashCommand(
            name: "undo",
            description: L("Deshacer el último mensaje", "Undo the last message")
        ),
        SlashCommand(
            name: "redo",
            description: L("Rehacer lo deshecho", "Redo")
        ),
        SlashCommand(
            name: "editor",
            description: L("Abrir el editor del mensaje", "Open the message editor")
        ),
        SlashCommand(
            name: "compact",
            description: L("Compactar la conversación", "Compact the conversation")
        ),
        SlashCommand(
            name: "highlights",
            description: L("Novedades de la versión", "Release highlights")
        ),
        SlashCommand(
            name: "btw",
            description: L("Pregunta al hilo", "Ask about the thread")
        ),
        SlashCommand(
            name: "diff",
            description: L("Ver los cambios", "Show the diff")
        ),
        SlashCommand(
            name: "theme",
            description: L("Elegir el tema", "Choose the theme")
        ),
        SlashCommand(
            name: "help",
            description: L("Ayuda", "Help")
        ),
        SlashCommand(
            name: "connect",
            description: L("Conectar un proveedor", "Connect a provider")
        ),
        SlashCommand(
            name: "automation",
            description: L("Automatización", "Automation")
        )
    ]

    /// The server's commands plus the app's own, without duplicates.
    var allCommands: [SlashCommand] {
        var seen: Set<String> = []
        let merged = (commands + Self.builtInCommands).filter { command in
            seen.insert(command.name.lowercased()).inserted
        }
        return merged.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Finds the command the composer text starts with (`/init …`).
    func matchCommand(in draft: String) -> SlashCommand? {
        SlashCommand.match(draft: draft, commands: allCommands)
    }

    /// Changes the session's model (with its power level) and applies it to
    /// the next turns on the server.
    func selectModel(_ ref: ModelRef, sessionID: String) async {
        guard let client, let chat = chats[sessionID] else { return }
        await chat.switchModel(ref, client: client)
        if chat.lastError == nil { lastModel = ref }
    }

    /// Changes the session's agent.
    func selectAgent(_ agentID: String, sessionID: String) async {
        guard let client, let chat = chats[sessionID] else { return }
        await chat.switchAgent(agentID, client: client)
        if chat.lastError == nil { lastAgentID = agentID }
    }

    func interrupt(sessionID: String) async {
        guard let client else { return }
        do {
            try await client.interrupt(sessionID: sessionID)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func reply(permission: PermissionRequest, reply: String) async {
        guard let client, let chat = chats[permission.sessionID] else { return }
        await chat.reply(permission: permission, reply: reply, client: client)
        PermissionNotifier.shared.clear(id: permission.id)
    }

    /// Turns the permission notifications on or off from Settings. Turning them
    /// off withdraws the ones already posted.
    func setNotifiesPermissions(_ value: Bool) {
        notifiesPermissions = value
        PermissionNotifier.shared.setEnabled(value)
    }

    /// Turns the end-of-turn notifications on or off from Settings; turning
    /// them on asks iOS for permission, as the permissions' switch does.
    func setNotifiesTurns(_ value: Bool) {
        notifiesTurns = value
        TurnNotifier.storeEnabled(value)
        if value { TurnNotifier.shared.prepare() }
    }

    // MARK: - Sessions

    /// Opens a session that already exists on the server, or focuses its tab if it is already open.
    func openChat(_ session: ServerSession) {
        if let existing = tabs.first(where: { $0.tab.chatSessionID == session.id }) {
            selectTab(existing.id)
            return
        }

        let chat = ChatSessionModel(sessionID: session.id, title: session.title)
        chats[session.id] = chat
        chat.onTitleChange = { [weak self] title in
            self?.applyChatTitle(title, sessionID: session.id)
        }
        chat.onTurnEnd = { [weak self] outcome in
            self?.announceTurnEnd(sessionID: session.id, outcome: outcome)
        }

        addsTab(TabItem(tab: .chat(sessionID: session.id)))
    }

    /// Opens the session a notification points at, or focuses its tab if it is
    /// already open. The session is read from the server when the app does not
    /// know it yet (it was opened from a notification, say).
    func openSession(_ sessionID: String) async {
        if let existing = tabs.first(where: { $0.tab.chatSessionID == sessionID }) {
            activeSection = .work
            selectTab(existing.id)
            Haptics.tap()
            return
        }

        guard let client, let session = try? await client.session(id: sessionID) else {
            return
        }

        activeSection = .work
        openChat(session)
    }

    /// Deletes a server session. If it is open in a tab, the tab is closed;
    /// if it fails, the reason is left in `lastError`.
    @discardableResult
    func deleteSession(_ session: ServerSession) async -> Bool {
        guard let client else {
            lastError = "Configura el servidor en Ajustes."
            return false
        }

        do {
            try await client.deleteSession(id: session.id)
        } catch let error as OpenCodeClientError {
            // If it no longer existed (for example, deleted from the
            // computer), the result is what the user wanted: not a failure.
            if case .http(let code, _) = error, code == 404 {
                // Carry on: it is removed from the tabs and the list.
            } else {
                lastError = "No se pudo borrar la sesión: \(error.localizedDescription)"
                return false
            }
        } catch {
            lastError = "No se pudo borrar la sesión: \(error.localizedDescription)"
            return false
        }

        if let item = tabs.first(where: { $0.tab.chatSessionID == session.id }) {
            closeTab(item.id)
        }
        chats[session.id] = nil
        PermissionNotifier.shared.clear(sessionID: session.id)
        return true
    }

    /// Reloads a chat from the server (pull down in the tab).
    func reloadChat(_ sessionID: String) async {
        guard let client, let chat = chats[sessionID] else { return }

        await chat.refresh(client: client)
        await chat.refreshPermissions(client: client)
    }

    func dismissError() {
        lastError = nil
    }

    // MARK: - Servers

    /// Switches to another server: saves the current one's tabs, closes its
    /// connections and restores the new one's tabs.
    func switchServer(to id: UUID) async {
        guard let bookmark = servers.first(where: { $0.id == id }) else { return }

        persist()
        tearDownRuntime()

        activeServerID = id
        ServerBookmarksStorage.saveActiveID(id)
        settings = bookmark.connectionSettings
        password = Keychain.load(account: bookmark.keychainAccount)
        SettingsStorage.save(settings)
        updateBookmark(id) { $0.lastUsed = Date() }

        loadWorkspace()
        await connect()
    }

    /// Adds a server read from a QR or the form, or updates the one that
    /// already exists with the same address and user, and connects to it.
    func addServer(_ pairing: ServerPairing) async {
        let id: UUID

        if let existing = servers.first(where: {
            $0.baseURL == pairing.baseURL && $0.username == pairing.username
        }) {
            id = existing.id
            updateBookmark(id) { bookmark in
                if !pairing.name.isEmpty {
                    bookmark.name = pairing.name
                }
                bookmark.defaultDirectory = pairing.directory
            }
        } else {
            let bookmark = ServerBookmark(
                name: pairing.name,
                baseURL: pairing.baseURL,
                username: pairing.username,
                defaultDirectory: pairing.directory
            )
            servers.append(bookmark)
            ServerBookmarksStorage.save(servers)
            id = bookmark.id
        }

        // A QR without a password does not erase the one already saved.
        if let bookmark = servers.first(where: { $0.id == id }), pairing.hasPassword {
            Keychain.save(pairing.password, account: bookmark.keychainAccount)
        }

        // The /auth/connect/<code> link is redeemed before connecting: it
        // leaves the session cookie that HTTP and the WebSockets use later.
        // The code expires in five minutes and the base address alone returns
        // 404.
        var handshakeError: String?
        if pairing.hasConnectCode {
            do {
                try await PairingHandshake.redeem(pairing.connectURL)
            } catch {
                handshakeError = error.localizedDescription
            }
        }

        await switchServer(to: id)

        if let handshakeError {
            connection = .failed(handshakeError)
            lastError = handshakeError
        }
    }

    /// Forgets a server: deletes its password and its workspace.
    func removeServer(_ id: UUID) async {
        guard let bookmark = servers.first(where: { $0.id == id }) else { return }

        Keychain.delete(account: bookmark.keychainAccount)
        WorkspaceStorage.remove(for: id)
        servers.removeAll { $0.id == id }
        ServerBookmarksStorage.save(servers)

        guard activeServerID == id else { return }

        tearDownRuntime()
        activeServerID = nil
        ServerBookmarksStorage.saveActiveID(nil)

        if let next = servers.first {
            await switchServer(to: next.id)
        } else {
            settings = ConnectionSettings()
            password = ""
            connection = .unknown
        }
    }

    /// `opencode://pair…` link opened from the iPhone camera or from another
    /// app: the server is registered directly. `opencode://session/<id>` is the
    /// link the turn's Live Activity carries: it brings the app back and shows
    /// the chat that turn belongs to.
    func handle(url: URL) async {
        if url.scheme == "opencode", url.host == "session" {
            let sessionID = url.lastPathComponent

            // La tarjeta del turno que ya ha terminado se retira al abrirla
            // —o al pulsarla, que lleva aquí— y su aviso también.
            TurnLiveActivity.shared.dismissFinished()
            TurnNotifier.shared.clear(sessionID: sessionID)

            Task { await openSession(sessionID) }
            return
        }

        guard let pairing = ServerPairing.parse(url.absoluteString) else {
            lastError = "El enlace no es de OpenCode."
            return
        }

        await addServer(pairing)

        if case .connected = connection {
            Haptics.success()
        }
    }

    private func updateActiveBookmark(_ change: (inout ServerBookmark) -> Void) {
        guard let activeServerID else { return }
        updateBookmark(activeServerID, change)
    }

    private func updateBookmark(_ id: UUID, _ change: (inout ServerBookmark) -> Void) {
        guard let index = servers.firstIndex(where: { $0.id == id }) else { return }
        change(&servers[index])
        ServerBookmarksStorage.save(servers)
    }

    /// Stops the thread polling of every chat. Switching server or changing its
    /// address leaves nothing to poll: the tasks used to stay alive against the
    /// previous server.
    private func stopRefreshes() {
        for task in refreshTasks.values {
            task.cancel()
        }
        refreshTasks = [:]
    }

    /// Closes everything that depends on the previous server before switching.
    private func tearDownRuntime() {
        eventStream?.stop()
        eventStream = nil
        eventsConnected = false

        stopRefreshes()
        catalogRefreshTask?.cancel()
        catalogRefreshTask = nil
        lastCatalogLoad = nil

        for session in terminals.values {
            session.disconnect()
        }
        terminals = [:]
        chats = [:]
        browsers = [:]
        files = [:]
        serverDirectoryCache = nil
        knownDirectories = [:]
        models = []
        agents = []
        commands = []

        tabs = []
        activeTabID = nil
        splitTabID = nil
        bottomTabID = nil
        serverVersion = nil
        supportsPersistentPTY = false
        terminalHostSessionID = nil
        lastError = nil
    }

    private func loadWorkspace() {
        let state = WorkspaceStorage.load(for: activeServerID)
        tabs = state?.tabs ?? []
        activeTabID = existingTabID(state?.activeTabID) ?? tabs.first?.id
        splitTabID = existingTabID(state?.splitTabID)
        bottomTabID = existingTabID(state?.bottomTabID)

        for item in tabs {
            ensureReady(item)
        }
    }

    private func existingTabID(_ id: UUID?) -> UUID? {
        guard let id, tabs.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    // MARK: - Persistence

    private func persist() {
        guard let activeServerID else { return }

        let state = WorkspaceState(
            tabs: tabs,
            activeTabID: activeTabID,
            splitTabID: splitTabID,
            bottomTabID: bottomTabID
        )
        WorkspaceStorage.save(state, for: activeServerID)
    }
}
