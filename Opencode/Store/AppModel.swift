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

    @Published var connection: ConnectionState = .unknown
    @Published var eventsConnected = false
    @Published var lastError: String?
    @Published var serverVersion: String?
    @Published var isBootstrapped = false
    @Published var servers: [ServerBookmark] = []
    @Published var activeServerID: UUID?

    private var eventStream: EventStream?
    private var refreshTasks: [String: Task<Void, Never>] = [:]
    private var hasLoadedWorkspace = false
    private var pendingReconnect = false

    init() {
        var bookmarks = ServerBookmarksStorage.load()
        var activeID = ServerBookmarksStorage.loadActiveID()

        // Las versiones anteriores guardaban un único servidor: se convierte en
        // el primer marcador, conservando su contraseña y sus pestañas.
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
    }

    var client: OpenCodeClient? {
        guard activeServerID != nil else { return nil }
        return OpenCodeClient(settings: settings, password: password)
    }

    var activeBookmark: ServerBookmark? {
        servers.first { $0.id == activeServerID }
    }

    /// Lo necesario para emparejar otro dispositivo con el servidor activo.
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

    // MARK: - Ciclo de vida

    func bootstrap() async {
        guard !hasLoadedWorkspace else { return }
        hasLoadedWorkspace = true

        loadWorkspace()
        await connect()
        isBootstrapped = true
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            if pendingReconnect || !eventsConnected {
                pendingReconnect = false
                Task { await connect() }
            }
        case .background, .inactive:
            break
        @unknown default:
            break
        }
    }

    func connect() async {
        guard activeServerID != nil, let client else {
            connection = activeServerID == nil
                ? .unknown
                : .failed("La dirección del servidor no es válida. Revísala en Ajustes.")
            return
        }

        connection = .connecting

        do {
            let info = try await client.serverInfo()
            serverVersion = info["version"]?.stringValue
            let version = serverVersion
            updateActiveBookmark { $0.serverVersion = version }
            connection = .connected
            lastError = nil
        } catch {
            connection = .failed(error.localizedDescription)
            return
        }

        startEvents(client)
        await refreshAll()
    }

    func apply(settings newSettings: ConnectionSettings, password newPassword: String) async {
        let changed = newSettings != settings || newPassword != password

        settings = newSettings
        password = newPassword
        SettingsStorage.save(newSettings)

        // Sin ningún servidor guardado, el formulario crea el primero.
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
        }
        if let bookmark = activeBookmark {
            Keychain.save(newPassword, account: bookmark.keychainAccount)
        }

        guard changed else { return }

        eventStream?.stop()
        eventsConnected = false

        for chat in chats.values {
            chat.loaded = false
        }

        await connect()
    }

    // MARK: - Eventos

    private static let subscribedEvents = [
        "session.created",
        "session.idle",
        "session.status",
        "session.execution.started",
        "session.execution.succeeded",
        "session.execution.failed",
        "session.execution.interrupted",
        "session.step.started",
        "session.step.ended",
        "session.text.delta",
        "session.reasoning.delta",
        "session.tool.called",
        "session.tool.success",
        "session.tool.failed",
        "session.renamed",
        "permission.asked",
        "permission.replied",
        "pty.created",
        "pty.updated",
        "pty.exited",
        "pty.deleted"
    ]

    private static let runningEvents: Set<String> = [
        "session.execution.started",
        "session.step.started",
        "session.text.delta",
        "session.reasoning.delta",
        "session.tool.called",
        "session.tool.success",
        "session.tool.failed"
    ]

    private static let idleEvents: Set<String> = [
        "session.execution.succeeded",
        "session.execution.failed",
        "session.execution.interrupted"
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
            onEvent: { [weak self] event in
                self?.handle(event: event)
            },
            onState: { [weak self] connected, message in
                guard let self else { return }

                let wasConnected = self.eventsConnected
                self.eventsConnected = connected

                if connected && !wasConnected {
                    Task { await self.resyncActiveChat() }
                }

                if !connected, let message {
                    self.lastError = message
                }
            }
        )
    }

    private func handle(event: ServerEvent) {
        if event.type.hasPrefix("pty.") {
            handlePtyEvent(event)
            return
        }

        if event.type == "permission.asked" {
            handlePermissionAsked(event)
            return
        }

        if event.type == "permission.replied" {
            if let sessionID = event.sessionID, let chat = chats[sessionID] {
                if let id = event.payload["data"]?["id"]?.stringValue
                    ?? event.payload["data"]?["requestID"]?.stringValue {
                    chat.removePermission(id: id)
                }
            }
            return
        }

        guard let sessionID = event.sessionID, let chat = chats[sessionID] else {
            return
        }

        if event.type == "session.status" {
            let data = event.payload["data"]
            let status = data?["status"]?.stringValue
            let kind = data?["type"]?.stringValue

            if status == "idle" || kind == "idle" {
                finishChatRun(chat)
            } else if status == "running" || kind == "running" {
                chat.markRunning()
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

        if event.type == "session.renamed" {
            let title = event.payload["data"]?["title"]?.stringValue
                ?? event.payload["data"]?["info"]?["title"]?.stringValue
            if let title, !title.isEmpty {
                chat.title = title
            }
            return
        }
    }

    private func finishChatRun(_ chat: ChatSessionModel) {
        chat.markIdle()
        Task {
            await refreshChat(chat.sessionID, countUnread: !isActiveChat(chat.sessionID))
            if let client {
                await chat.refreshPermissions(client: client)
            }
        }
    }

    private func handlePermissionAsked(_ event: ServerEvent) {
        guard let sessionID = event.sessionID, let chat = chats[sessionID] else { return }

        let data = event.payload["data"]
        var value = data ?? .null
        if value.objectValue == nil {
            value = event.payload
        }

        guard let permission = PermissionRequest.parse(value, sessionID: sessionID) else { return }
        chat.addPermission(permission)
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

    private func scheduleRefresh(sessionID: String) {
        refreshTasks[sessionID]?.cancel()
        refreshTasks[sessionID] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self, !Task.isCancelled else { return }
            await self.refreshChat(sessionID, countUnread: false)
        }
    }

    private func resyncActiveChat() async {
        guard let sessionID = activeTab?.tab.chatSessionID else { return }
        await refreshChat(sessionID, countUnread: false)
        if let chat = chats[sessionID], let client {
            await chat.refreshPermissions(client: client)
        }
    }

    // MARK: - Refrescos

    func refreshAll() async {
        guard let client else { return }

        for item in tabs {
            switch item.tab {
            case .chat(let sessionID):
                guard let chat = chats[sessionID] else { continue }
                await chat.refreshInfo(client: client)
                if isActiveChat(sessionID) {
                    await chat.refresh(client: client)
                    await chat.refreshPermissions(client: client)
                }
            case .terminal:
                ensureReady(item)
            case .browser:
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
        let directories = Set(
            tabs.compactMap { $0.tab.terminalCwd }.filter { !$0.isEmpty }
        )

        for directory in directories {
            guard let infos = try? await client.listPTYs(directory: directory) else { continue }
            let byID = Dictionary(uniqueKeysWithValues: infos.map { ($0.id, $0) })

            for (ptyID, session) in terminals where session.cwd == directory {
                if let info = byID[ptyID] {
                    if !info.isRunning {
                        session.status = .exited(info.exitCode)
                    } else if !session.status.isLive {
                        session.connect(client: client)
                    }
                } else if session.status.isLive {
                    session.status = .exited(nil)
                }
            }
        }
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

    // MARK: - Pestañas

    func tab(_ id: UUID) -> TabItem? {
        tabs.first { $0.id == id }
    }

    func title(for item: TabItem) -> String {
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
        }
    }

    func statusText(for item: TabItem) -> String? {
        switch item.tab {
        case .chat(let sessionID):
            return chats[sessionID]?.status.label
        case .terminal(let ptyID, _):
            return terminals[ptyID]?.status.label
        case .browser:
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
        case .browser:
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
            guard let client else { return }

            let chat: ChatSessionModel
            if let existing = chats[sessionID] {
                chat = existing
            } else {
                chat = ChatSessionModel(sessionID: sessionID)
                chats[sessionID] = chat
                chat.onTitleChange = { [weak self] title in
                    self?.applyChatTitle(title, sessionID: sessionID)
                }
            }

            if !chat.loaded {
                Task { await chat.load(client: client) }
            }

        case .terminal(let ptyID, let cwd):
            guard let client else { return }

            if terminals[ptyID] == nil {
                terminals[ptyID] = TerminalSession(
                    ptyID: ptyID,
                    cwd: cwd,
                    title: "Terminal",
                    info: nil
                )
            }

            terminals[ptyID]?.connect(client: client)

        case .browser:
            if browsers[item.id] == nil, case .browser(let url, _) = item.tab {
                browsers[item.id] = BrowserModel(url: url)
            }
        }
    }

    private func applyChatTitle(_ title: String, sessionID: String) {
        guard let index = tabs.firstIndex(where: { $0.tab.chatSessionID == sessionID }) else {
            return
        }
        tabs[index].titleOverride = title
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

    func closeTab(_ id: UUID, terminate: Bool = false) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let item = tabs[index]

        if case .terminal(let ptyID, _) = item.tab {
            let session = terminals[ptyID]
            session?.close(terminate: terminate, client: client)
            terminals[ptyID] = nil
        }

        browsers[id] = nil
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

    /// En semiabierto, la mitad inferior debe mostrar una terminal o un
    /// navegador si existe alguno; si no, se queda con la pestaña activa.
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

    // MARK: - Crear

    func newChat() async {
        guard let client else {
            lastError = "Configura el servidor en Ajustes."
            return
        }

        do {
            let created = try await client.createSession(
                title: nil,
                directory: settings.defaultDirectory
            )

            let chat = ChatSessionModel(sessionID: created.id, title: created.title)
            chats[created.id] = chat
            chat.onTitleChange = { [weak self] title in
                self?.applyChatTitle(title, sessionID: created.id)
            }

            let item = TabItem(tab: .chat(sessionID: created.id))
            addsTab(item)
            await chat.refreshInfo(client: client)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func newTerminal(cwd: String? = nil, title: String? = nil) async {
        guard let client else {
            lastError = "Configura el servidor en Ajustes."
            return
        }

        let directory = (cwd ?? settings.defaultDirectory)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = title ?? terminalTitle(for: directory)

        do {
            let info = try await client.createPTY(directory: directory, title: name)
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

    /// Reabre las terminales que siguen vivas en el servidor y no están ya en
    /// una pestaña.
    func reopenLiveTerminals() async {
        guard let client else { return }

        var directories = Set<String>()
        let configured = settings.defaultDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !configured.isEmpty {
            directories.insert(configured)
        }
        for item in tabs {
            if let cwd = item.tab.terminalCwd, !cwd.isEmpty {
                directories.insert(cwd)
            }
        }

        let opened = Set(tabs.compactMap { $0.tab.terminalPtyID })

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
            }
        }

        persist()
    }

    private func terminalTitle(for directory: String) -> String {
        let name = (directory as NSString).lastPathComponent
        return name.isEmpty ? "Terminal" : name
    }

    // MARK: - Acciones de chat

    func sendPrompt(sessionID: String) async {
        guard let client, let chat = chats[sessionID] else { return }
        await chat.send(client: client)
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
    }

    // MARK: - Sesiones

    /// Abre una sesión que ya existe en el servidor, o enfoca su pestaña si ya está abierta.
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

        addsTab(TabItem(tab: .chat(sessionID: session.id)))
    }

    /// Recarga un chat desde el servidor (tirar hacia abajo en la pestaña).
    func reloadChat(_ sessionID: String) async {
        guard let client, let chat = chats[sessionID] else { return }

        await chat.refresh(client: client)
        await chat.refreshPermissions(client: client)
    }

    func dismissError() {
        lastError = nil
    }

    // MARK: - Servidores

    /// Pasa a otro servidor: guarda las pestañas del actual, cierra sus
    /// conexiones y restaura las pestañas del nuevo.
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

    /// Añade un servidor leído de un QR o del formulario, o actualiza el que ya
    /// existe con la misma dirección y usuario, y se conecta a él.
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

        // Un QR sin contraseña no borra la que ya estaba guardada.
        if let bookmark = servers.first(where: { $0.id == id }), pairing.hasPassword {
            Keychain.save(pairing.password, account: bookmark.keychainAccount)
        }

        await switchServer(to: id)
    }

    /// Olvida un servidor: borra su contraseña y su espacio de trabajo.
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

    /// Enlace `opencode://pair…` abierto desde la cámara del iPhone o desde
    /// otra app: se registra el servidor directamente.
    func handle(url: URL) async {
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

    /// Cierra todo lo que depende del servidor anterior antes de cambiar.
    private func tearDownRuntime() {
        eventStream?.stop()
        eventStream = nil
        eventsConnected = false

        for task in refreshTasks.values {
            task.cancel()
        }
        refreshTasks = [:]

        for session in terminals.values {
            session.disconnect()
        }
        terminals = [:]
        chats = [:]
        browsers = [:]

        tabs = []
        activeTabID = nil
        splitTabID = nil
        bottomTabID = nil
        serverVersion = nil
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

    // MARK: - Persistencia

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
