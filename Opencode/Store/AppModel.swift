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

    /// Catálogo del servidor activo: modelos, agentes y comandos de barra. Es
    /// el mismo para todas las pestañas y se recarga al conectar.
    @Published var models: [ModelInfo] = []
    @Published var agents: [AgentInfo] = []
    @Published var commands: [SlashCommand] = []
    @Published var isCatalogLoading = false

    /// Sección visible de la app. Vive aquí para que abrir un fichero desde
    /// Archivos lleve directo a la pestaña de código.
    @Published var activeSection: RootSection = .work

    /// Idioma elegido en Ajustes. Reinicia las vistas al cambiarlo.
    @Published var language: AppLanguage = AppLanguage.stored()

    private var eventStream: EventStream?
    private var refreshTasks: [String: Task<Void, Never>] = [:]
    private var hasLoadedWorkspace = false
    private var pendingReconnect = false
    private var serverDirectoryCache: String?
    private var knownDirectories: [String: Bool] = [:]

    /// OpenCode 2.2 trae terminales persistentes, que viven dentro de una
    /// sesión del servidor. `POST /api/pty` (el PTY clásico) responde 500 en
    /// esa versión, así que se usa lo que anuncia `capabilities`.
    private(set) var supportsPersistentPTY = false

    /// Sesión del servidor que aloja las terminales persistentes de la app.
    private var terminalHostSessionID: String?

    init() {
        var bookmarks = ServerBookmarksStorage.load()
        var activeID = ServerBookmarksStorage.loadActiveID()

        AppLanguage.current = AppLanguage.stored()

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

    /// Cambia el idioma de la app y lo guarda para el próximo arranque.
    func setLanguage(_ value: AppLanguage) {
        language = value
        value.save()
    }

    /// Texto en el idioma de la app.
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

    /// Directorio de partida para el árbol de archivos: el de la terminal
    /// activa o, si no, la carpeta por defecto de las sesiones. El árbol en sí
    /// enseña todo el sistema desde `/`.
    var filesDirectory: String {
        if let item = activeTab, case .terminal(_, let cwd) = item.tab, !cwd.isEmpty {
            return cwd
        }

        let configured = settings.defaultDirectory
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return configured
    }

    /// Raíz del árbol de archivos, configurable por servidor en Ajustes.
    var filesRootDirectory: String {
        settings.normalizedFilesDirectory
    }

    /// Cambia solo la raíz del árbol, sin reconectar ni tocar las pestañas.
    func setFilesRoot(_ path: String) {
        let value = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value != settings.filesDirectory else { return }

        settings.filesDirectory = value
        SettingsStorage.save(settings)
        updateActiveBookmark { $0.filesDirectory = value }
    }

    /// Abre un fichero del servidor en su propia pestaña, o enfoca la que ya
    /// lo tiene abierta, y lleva a la sección de sesiones para verlo.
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
            apply(serverInfo: info)
            connection = .connected
            lastError = nil
        } catch {
            // El servidor puede haber dejado de pedir contraseña (por ejemplo,
            // al arrancarlo sin OPENCODE_SERVER_PASSWORD). Si la guardada da 401,
            // se prueba sin ella y, si funciona, se olvida para este servidor.
            if await retryWithoutPasswordIfUnauthorized(error) {
                return
            }
            connection = .failed(error.localizedDescription)
            return
        }

        startEvents(client)
        await loadCatalog()
        await refreshAll()
    }

    /// Carga modelos, agentes y comandos del servidor. Un fallo aquí no rompe
    /// la app: los menús del chat se quedan con lo que hubiera.
    func loadCatalog() async {
        guard let client, !isCatalogLoading else { return }

        isCatalogLoading = true
        defer { isCatalogLoading = false }

        let directory = await resolveDirectory(settings.defaultDirectory)

        if let values = try? await client.models(directory: directory) {
            models = values
        }
        if let values = try? await client.agents(directory: directory) {
            agents = values
        }
        if let values = try? await client.commands(directory: directory) {
            commands = values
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

    /// Guarda la versión y lo que el servidor sabe hacer, que decide cómo se
    /// abren las terminales.
    private func apply(serverInfo info: JSONValue) {
        serverVersion = info["version"]?.stringValue
        let version = serverVersion
        updateActiveBookmark { $0.serverVersion = version }

        let persistent = info["capabilities"]?["persistentPty"]?.boolValue ?? false
        supportsPersistentPTY = persistent
    }

    func apply(settings newSettings: ConnectionSettings, password newPassword: String) async {
        // Pegar el enlace de conexión en el campo de dirección: se canjea el
        // código y se guarda solo el servidor, no la ruta con el código.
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
            bookmark.filesDirectory = newSettings.filesDirectory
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
        "session.compaction.started",
        "session.compaction.delta",
        "session.compaction.ended",
        "session.compaction.failed",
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
        "session.tool.failed",
        "session.compaction.started",
        "session.compaction.delta"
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

    /// El estado de una sesión dentro de un evento, venga como texto
    /// (`"idle"`) o dentro de un objeto (`{"type": "idle"}`).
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
            // El servidor no siempre pone el estado en el mismo sitio: puede
            // venir como texto, como objeto o colgado de `status`.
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

        // La compactación terminó (o falló): se relee el hilo para enseñar su
        // resumen, sin dar el turno por terminado, porque el agente puede
        // seguir con lo que tenía entre manos.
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

    /// Mientras el agente trabaja se refresca el hilo cada poco para que se vea
    /// el proceso: lo que piensa, lo que ejecuta y sus símbolos de carga.
    ///
    /// No es un *debounce*: antes cada evento lo posponía, así que una
    /// ejecución que no paraba de mandar deltas no llegaba a refrescar nunca y
    /// en el chat solo aparecía el resultado final, de golpe.
    private func scheduleRefresh(sessionID: String) {
        guard refreshTasks[sessionID] == nil else { return }

        refreshTasks[sessionID] = Task { [weak self] in
            var previous = ""
            var quiet = 0

            while !Task.isCancelled {
                // Si el hilo lleva un rato sin cambiar, se sondea más despacio.
                let wait: UInt64 = quiet >= 10 ? 1_500_000_000 : 400_000_000
                try? await Task.sleep(nanoseconds: wait)
                guard let self, !Task.isCancelled else { return }

                await self.refreshChat(sessionID, countUnread: false)

                let current = self.chatSignature(sessionID)
                quiet = current == previous ? quiet + 1 : 0
                previous = current

                // Al terminar (o al pedir permiso) para el sondeo; el siguiente
                // evento que vuelva a arrancar el agente lo pone otra vez.
                guard let chat = self.chats[sessionID], chat.status.isRunning else { break }

                // Ni un cambio en un buen rato y ningún paso en marcha: el
                // turno ya terminó y el aviso de fin no llegó. Se suelta el
                // estado para que no se quede el símbolo de carga para siempre.
                if quiet >= 30, !chat.messages.contains(where: \.hasRunningStep) {
                    chat.markIdle()
                    break
                }
            }

            self?.refreshTasks[sessionID] = nil
        }
    }

    /// Firma barata de lo que enseña un chat, para saber si el sondeo trae algo
    /// nuevo o solo repite lo mismo.
    private func chatSignature(_ sessionID: String) -> String {
        guard let chat = chats[sessionID] else { return "" }
        let last = chat.messages.last
        return [
            String(chat.messages.count),
            last?.id ?? "",
            String(last?.text.count ?? 0),
            String(last?.blocks.count ?? 0),
            String(last?.blocks.last?.body.count ?? 0),
            String(last?.isFinished ?? true)
        ].joined(separator: "-")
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

        if models.isEmpty || agents.isEmpty || commands.isEmpty {
            await loadCatalog()
        }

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

    /// Sesión del servidor donde viven las terminales persistentes. Se busca
    /// una creada antes por la app y, si no hay, se crea con `create: true`.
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

    /// Crea la terminal en el servidor con el endpoint que corresponda: el
    /// persistente de 2.2 o el clásico de las versiones anteriores.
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
                // Un servidor nuevo que no anuncia la capacidad: se prueba la
                // terminal persistente antes de dar el error por bueno.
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

    // MARK: - Pestañas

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
                    title: terminalTitle(for: cwd),
                    info: nil
                )
            }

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

    /// Renombra una pestaña. Un nombre vacío vuelve al que da el servidor. Si
    /// es una pestaña de chat, el nombre se manda también al servidor para que
    /// la lista de sesiones lo enseñe; si el servidor no sabe renombrar, queda
    /// solo en la pestaña.
    func renameTab(_ id: UUID, to name: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        tabs[index].customTitle = trimmed.isEmpty ? nil : trimmed
        persist()

        guard case .chat(let sessionID) = tabs[index].tab, !trimmed.isEmpty else { return }

        // El encabezado del chat enseña también el nombre elegido, haya o no
        // un servidor que sepa renombrar sesiones.
        chats[sessionID]?.title = trimmed

        Task {
            guard let client else { return }
            _ = try? await client.renameSession(id: sessionID, title: trimmed)
        }
    }

    /// Título visible de un chat: si su pestaña está renombrada a mano, manda el
    /// nombre del usuario; si no, el que da el servidor.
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

    /// Carpeta por defecto del servidor (su `cwd`), para cuando la configurada
    /// no existe allí. El servidor responde 500 si la ubicación no resuelve.
    func serverDirectory(client: OpenCodeClient? = nil) async -> String? {
        if let serverDirectoryCache { return serverDirectoryCache }

        guard let client = client ?? self.client else { return nil }

        if let value = try? await client.defaultDirectory(), !value.isEmpty {
            serverDirectoryCache = value
            return value
        }

        return nil
    }

    /// `true` si el servidor puede abrir esa carpeta absoluta.
    func directoryExists(_ directory: String, client: OpenCodeClient) async -> Bool {
        if let known = knownDirectories[directory] { return known }

        let exists = (try? await client.listFiles(path: "", directory: directory)) != nil
        knownDirectories[directory] = exists
        return exists
    }

    /// Directorio que se manda al servidor: el pedido si existe allí; si no, el
    /// suyo, porque una carpeta inexistente le hace responder 500.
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

    /// Dirección de la web del servidor, donde está su configuración.
    ///
    /// Con `tailscale serve` el servidor se publica en HTTPS con el nombre
    /// MagicDNS (`equipo.tailnet.ts.net`), así que un `http://…ts.net` guardado
    /// se abre por HTTPS para evitar el 404 del puerto equivocado.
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

    /// Abre la configuración de OpenCode en una pestaña de navegador.
    func openServerWebUI() {
        guard let address = serverWebUIAddress else {
            lastError = "La dirección del servidor no es válida. Revísala en Ajustes."
            return
        }
        newBrowser(rawURL: address)
    }

    /// Reabre las terminales que siguen vivas en el servidor y no están ya en
    /// una pestaña.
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

        // Terminales persistentes (OpenCode 2.2): viven en la sesión que usa
        // la app para ellas, no en una carpeta concreta.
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

    // MARK: - Acciones de chat

    func sendPrompt(sessionID: String) async {
        guard let client, let chat = chats[sessionID] else { return }

        // Un comando de barra conocido se ejecuta en el servidor en vez de
        // enviarse como mensaje al agente.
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

        // Aunque el flujo de eventos tarde en anunciar el arranque, el sondeo
        // del hilo deja ver el proceso del agente desde el primer momento.
        if chat.status.isRunning {
            scheduleRefresh(sessionID: sessionID)
        }
    }

    /// Compacta la conversación: `POST /api/session/{id}/compact` con el
    /// cuerpo `{"delivery": "steer"}`. Lo usan el comando `/compact` y el menú
    /// de contexto de la cabecera.
    func compact(sessionID: String) async {
        guard let client, let chat = chats[sessionID] else { return }
        await chat.compact(client: client)
        if chat.status.isRunning {
            scheduleRefresh(sessionID: sessionID)
        }
    }

    /// Comandos propios de OpenCode que no publica `/api/command` pero que la
    /// app puede ejecutar (compact) o resolver (nueva sesión).
    static let builtInCommands: [SlashCommand] = [
        SlashCommand(
            name: "compact",
            description: "Compacta la conversación de la sesión"
        ),
        SlashCommand(
            name: "new",
            description: "Crea una sesión nueva"
        )
    ]

    /// Comandos del servidor más los propios, sin duplicados.
    var allCommands: [SlashCommand] {
        var seen: Set<String> = []
        let merged = (commands + Self.builtInCommands).filter { command in
            seen.insert(command.name.lowercased()).inserted
        }
        return merged.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Busca el comando que empieza el texto del compositor (`/init …`).
    func matchCommand(in draft: String) -> SlashCommand? {
        SlashCommand.match(draft: draft, commands: allCommands)
    }

    /// Cambia el modelo de la sesión (con su potencia) y lo aplica a los
    /// siguientes turnos en el servidor.
    func selectModel(_ ref: ModelRef, sessionID: String) async {
        guard let client, let chat = chats[sessionID] else { return }
        await chat.switchModel(ref, client: client)
    }

    /// Cambia el agente de la sesión.
    func selectAgent(_ agentID: String, sessionID: String) async {
        guard let client, let chat = chats[sessionID] else { return }
        await chat.switchAgent(agentID, client: client)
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

    /// Borra una sesión del servidor. Si está abierta en una pestaña, la
    /// cierra; si falla, deja el motivo en `lastError`.
    @discardableResult
    func deleteSession(_ session: ServerSession) async -> Bool {
        guard let client else {
            lastError = "Configura el servidor en Ajustes."
            return false
        }

        do {
            try await client.deleteSession(id: session.id)
        } catch let error as OpenCodeClientError {
            // Si ya no existía (por ejemplo, borrada desde el ordenador), el
            // resultado es el que el usuario quería: no es un fallo.
            if case .http(let code, _) = error, code == 404 {
                // Se sigue adelante: se quita de las pestañas y de la lista.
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
        return true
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

        // El enlace /auth/connect/<código> se canjea antes de conectar: deja la
        // cookie de sesión que después usan HTTP y los WebSocket. El código
        // caduca en cinco minutos y la dirección base sola devuelve 404.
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
