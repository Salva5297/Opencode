import SwiftUI
import UIKit

/// Secciones de la app. Viven en una `TabView` nativa: en el iPhone Duo el
/// sistema coloca esa barra en el rail vertical de la derecha, debajo de la
/// hora, el Wi-Fi, la cobertura y la batería. Las acciones de cada sección se
/// declaran con `.toolbar`, así que también suben al rail; el chrome propio
/// (la tira de pestañas de sesiones) nunca se mueve.
enum RootSection: Hashable {
    case work
    case files
    case server
    case settings
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase

    @State private var showPair = false
    @State private var showSessions = false
    @State private var showBrowserPrompt = false
    @State private var newBrowserURL = ""

    var body: some View {
        GeometryReader { proxy in
            let mode = LayoutMode.resolve(width: proxy.size.width, sizeClass: sizeClass)

            TabView(selection: $model.activeSection) {
                SwiftUI.Tab(model.t("Sesión", "Session"), systemImage: "bubble.left.and.text.bubble.right", value: RootSection.work) {
                    sessionSection(mode: mode, size: proxy.size)
                }

                SwiftUI.Tab(model.t("Archivos", "Files"), systemImage: "folder", value: RootSection.files) {
                    FilesPane()
                }

                SwiftUI.Tab(model.t("Servidor", "Server"), systemImage: "network", value: RootSection.server) {
                    ServerPane(
                        onPair: { showPair = true },
                        onSettings: { model.activeSection = .settings }
                    )
                }

                SwiftUI.Tab(model.t("Ajustes", "Settings"), systemImage: "slider.horizontal.3", value: RootSection.settings) {
                    SettingsView(embedded: true)
                }
            }
            .duoSidebarTabBar()
            .onChange(of: mode) { _, newMode in
                if newMode == .semiOpen {
                    model.chooseBottomCompanionIfNeeded()
                }
            }
            .onAppear {
                if mode == .semiOpen {
                    model.chooseBottomCompanionIfNeeded()
                }
            }
        }
        // Un toque en cualquier sitio que no reciba teclado (ni un campo de
        // texto ni la terminal) cierra el teclado. Vive aquí, en la raíz, para
        // que esté instalado siempre, también sobre la barra de navegación.
        .tapOutsideDismissesKeyboard()
        .onChange(of: scenePhase) { _, phase in
            model.handleScenePhase(phase)
        }
        .onOpenURL { url in
            Task { await model.handle(url: url) }
        }
        .sheet(isPresented: $showPair) {
            PairServerSheet()
        }
        .sheet(isPresented: $showSessions) {
            SessionsSheet()
        }
        .sheet(isPresented: $showBrowserPrompt) {
            NewBrowserSheet(url: $newBrowserURL) {
                model.newBrowser(rawURL: newBrowserURL)
                newBrowserURL = ""
                showBrowserPrompt = false
            } onCancel: {
                showBrowserPrompt = false
            }
            .presentationDetents([.height(230)])
            .presentationBackground(OCTheme.canvas)
        }
        .background(alignment: .topLeading) {
            ShortcutLayer()
                .frame(width: 1, height: 1)
                .opacity(0.01)
        }
        .preferredColorScheme(.dark)
    }

    /// Columna principal: la barra de navegación del sistema lleva el título y
    /// las acciones; debajo van la tira de pestañas de sesiones y el contenido.
    @ViewBuilder
    private func sessionSection(mode: LayoutMode, size: CGSize) -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                if mode != .folded {
                    TabStripView(onNewBrowser: { showBrowserPrompt = true })
                        .dismissAllKeyboardsOnTap()
                }

                if model.activeTab != nil, let issue = statusIssue {
                    statusBanner(issue)
                }

                content(mode: mode, size: size)

                if mode == .folded {
                    TabStripView(compact: true, onNewBrowser: { showBrowserPrompt = true })
                        .dismissAllKeyboardsOnTap()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(OCTheme.canvas)
            .navigationTitle("opencode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // La barra vertical del Duo coloca estos items bajo los
                // indicadores de estado. Todos van en el grupo principal y
                // llevan símbolo y título: el sistema usa el símbolo en el
                // rail y el título en los menús de desbordamiento.
                ToolbarItemGroup(placement: .topBarTrailing) {
                    serverMenu

                    Button {
                        showSessions = true
                    } label: {
                        Label(model.t("Sesiones", "Sessions"), systemImage: "list.bullet")
                    }
                    .disabled(model.activeServerID == nil)

                    Button {
                        Task { await model.connect() }
                    } label: {
                        Label(model.t("Reconectar", "Reconnect"), systemImage: "arrow.clockwise")
                    }

                    if mode == .open {
                        splitMenu
                    }
                }
            }
            .toolbarBackground(OCTheme.canvas, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }

    @ViewBuilder
    private func content(mode: LayoutMode, size: CGSize) -> some View {
        if let active = model.activeTab {
            switch mode {
            case .open:
                if let second = model.splitCompanion {
                    HStack(spacing: 1) {
                        pane(active)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Rectangle()
                            .fill(OCTheme.borderSoft)
                            .frame(width: 1)
                        pane(second)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    pane(active)
                }

            case .semiOpen:
                VStack(spacing: 0) {
                    pane(active)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if let bottom = model.bottomCompanion {
                        Rectangle()
                            .fill(OCTheme.border)
                            .frame(height: 1)
                        pane(bottom)
                            .frame(height: max(200, size.height * 0.4))
                    }
                }

            case .folded:
                pane(active)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            emptyState
        }
    }

    @ViewBuilder
    private func pane(_ item: TabItem) -> some View {
        switch item.tab {
        case .chat(let sessionID):
            if let chat = model.chats[sessionID] {
                ChatPane(chat: chat)
                    .onAppear { model.ensureReady(item) }
            } else {
                loading
            }

        case .terminal(let ptyID, _):
            if let session = model.terminals[ptyID] {
                TerminalPane(session: session)
                    .onAppear { model.ensureReady(item) }
            } else {
                loading
                    .onAppear { model.ensureReady(item) }
            }

        case .browser:
            if let browser = model.browsers[item.id] {
                BrowserPane(browser: browser) { url, title in
                    model.updateBrowserTab(id: item.id, url: url, title: title)
                }
                .onAppear { model.ensureReady(item) }
            } else {
                loading
                    .onAppear { model.ensureReady(item) }
            }

        case .file:
            if let document = model.files[item.id] {
                FilePane(document: document)
                    .onAppear { model.ensureReady(item) }
            } else {
                loading
                    .onAppear { model.ensureReady(item) }
            }
        }
    }

    private var loading: some View {
        VStack(spacing: 10) {
            ProgressView()
                .tint(OCTheme.textSecondary)
            OCEyebrow(text: "Preparando pestaña")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OCTheme.canvas)
    }

    /// Aviso de conexión sobre el contenido: lo último que falló, o el estado
    /// del servidor. Se puede reintentar o descartar sin abrir Ajustes.
    private var statusIssue: String? {
        if let error = model.lastError {
            return error
        }
        if case .failed(let message) = model.connection {
            return message
        }
        return nil
    }

    private func statusBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            OCStatusDot(color: OCTheme.amber, size: 4)

            Text(text)
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textSecondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button("Reintentar") {
                Task {
                    model.dismissError()
                    await model.connect()
                }
            }
            .buttonStyle(OCGhostButtonStyle())

            Button {
                model.dismissError()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(OCTheme.textMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(OCTheme.surface)
        .overlay(alignment: .bottom) { OCDivider() }
    }

    // MARK: - Menús de la barra superior

    /// Nombre del servidor activo y estado de la conexión. Un toque permite
    /// cambiar de servidor o añadir otro con QR. Al ser un `Label` (símbolo y
    /// texto), en el rail vertical queda solo el símbolo.
    private var serverMenu: some View {
        Menu {
            ForEach(model.servers) { server in
                Button {
                    guard server.id != model.activeServerID else { return }
                    Haptics.selection()
                    Task { await model.switchServer(to: server.id) }
                } label: {
                    Label(
                        server.displayName,
                        systemImage: server.id == model.activeServerID ? "checkmark" : "server.rack"
                    )
                }
            }

            if !model.servers.isEmpty {
                Divider()
            }

            Button {
                showPair = true
            } label: {
                Label("Añadir servidor con QR", systemImage: "qrcode.viewfinder")
            }

            Button {
                model.activeSection = .settings
            } label: {
                Label("Ajustes del servidor", systemImage: "slider.horizontal.3")
            }
        } label: {
            Label(
                model.activeBookmark?.displayName ?? "Sin servidor",
                systemImage: connectionSymbol
            )
        }
    }

    private var connectionSymbol: String {
        switch model.connection {
        case .connected:
            return "checkmark.circle"
        case .connecting:
            return "arrow.triangle.2.circlepath"
        case .failed:
            return "exclamationmark.triangle"
        case .unknown:
            return "server.rack"
        }
    }

    private var splitMenu: some View {
        Menu {
            Button("Sin panel dividido") {
                model.setSplit(nil)
            }

            ForEach(model.tabs.filter { $0.id != model.activeTabID }) { item in
                Button(model.title(for: item)) {
                    model.setSplit(item.id)
                }
            }
        } label: {
            Label(
                "Panel",
                systemImage: model.splitCompanion == nil ? "rectangle" : "rectangle.split.2x1"
            )
        }
    }

    // MARK: - Pantalla sin pestañas

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            OCMark(size: 26)

            if model.activeServerID == nil {
                welcome
            } else {
                readyState
            }

            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(OCTheme.canvas)
    }

    /// Primer uso: no hay servidor guardado, así que lo primero es emparejarlo.
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Conecta tu OpenCode")
                .font(OCTheme.mono(22))
                .foregroundStyle(OCTheme.textBright)

            Text("Escanea el código QR que muestra tu ordenador o pega su enlace. La app guarda la dirección y la contraseña en el Llavero.")
                .font(OCTheme.mono(13))
                .foregroundStyle(OCTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            TailscaleStatusRow()

            Button("Escanear QR del servidor") {
                showPair = true
            }
            .buttonStyle(OCPrimaryButtonStyle(fullWidth: true))

            VStack(alignment: .leading, spacing: 8) {
                OCEyebrow(text: "En tu ordenador")

                Text("opencode serve --hostname 0.0.0.0 --port 4096")
                    .font(OCTheme.mono(11))
                    .foregroundStyle(OCTheme.textPrimary)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                            .fill(OCTheme.surfaceRaised)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                            .stroke(OCTheme.borderSoft, lineWidth: 1)
                    )

                Text("En el ordenador, el script pair-qr.sh del repositorio muestra el QR de emparejamiento. También puedes compartir el QR desde otro iPhone que ya use la app.")
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)

            Button("Escribir los datos a mano") {
                showPair = true
            }
            .buttonStyle(OCGhostButtonStyle())
        }
    }

    /// Servidor listo y sin pestañas abiertas: punto de partida para trabajar.
    private var readyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.t("Sin pestañas", "No tabs"))
                .font(OCTheme.mono(22, weight: .regular))
                .foregroundStyle(OCTheme.textBright)

            Text(model.t("Abre una sesión, una terminal o un navegador. Cada pestaña mantiene su propio estado.", "Open a session, a terminal or a browser. Each tab keeps its own state."))
                .font(OCTheme.mono(13))
                .foregroundStyle(OCTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if case .failed(let message) = model.connection {
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(OCTheme.mono(11))
                        .foregroundStyle(OCTheme.amber)
                        .fixedSize(horizontal: false, vertical: true)

                    Button("Reintentar") {
                        Task { await model.connect() }
                    }
                    .buttonStyle(OCSecondaryButtonStyle())
                }
            }

            if let error = model.lastError {
                Text(error)
                    .font(OCTheme.mono(11))
                    .foregroundStyle(OCTheme.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                Button(model.t("Nueva sesión", "New session")) {
                    Task { await model.newChat() }
                }
                .buttonStyle(OCPrimaryButtonStyle(fullWidth: true))

                Button(model.t("Sesiones del servidor", "Server sessions")) {
                    showSessions = true
                }
                .buttonStyle(OCSecondaryButtonStyle())

                Button(model.t("Nueva terminal", "New terminal")) {
                    Task { await model.newTerminal() }
                }
                .buttonStyle(OCGhostButtonStyle())

                Button(model.t("Nuevo navegador", "New browser")) {
                    showBrowserPrompt = true
                }
                .buttonStyle(OCGhostButtonStyle())
            }
            .padding(.top, 6)
        }
    }
}

private struct NewBrowserSheet: View {
    @EnvironmentObject private var model: AppModel

    @Binding var url: String
    let onOpen: () -> Void
    let onCancel: () -> Void

    @State private var tailscale = TailscaleStatus.Report(connected: false, address: nil)
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            OCEyebrow(text: "Nuevo navegador")

            HStack(spacing: 8) {
                OCTextField(
                    placeholder: "http://192.168.1.10:3000",
                    text: $url,
                    keyboard: .URL
                )

                Button {
                    if let text = UIPasteboard.general.string, !text.isEmpty {
                        url = text
                    }
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(OCGhostButtonStyle())
                .accessibilityLabel("Pegar enlace")
            }

            if let address = tailscaleAddress {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        OCEyebrow(text: "Tailscale")
                        Spacer()
                        OCStatusDot(color: .green, size: 4)
                    }

                    Text(address)
                        .font(OCTheme.mono(10))
                        .foregroundStyle(OCTheme.textSecondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 8) {
                        Button(copied ? "Copiada" : "Copiar") {
                            UIPasteboard.general.string = address
                            copied = true
                            Haptics.success()
                        }
                        .buttonStyle(OCSecondaryButtonStyle())

                        Button("Pegar") {
                            if let text = UIPasteboard.general.string, !text.isEmpty {
                                url = text
                            }
                        }
                        .buttonStyle(OCGhostButtonStyle())

                        Button("Usar") {
                            url = address
                        }
                        .buttonStyle(OCGhostButtonStyle())
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                        .fill(OCTheme.surfaceRaised)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                        .stroke(OCTheme.borderSoft, lineWidth: 1)
                )
            }

            Text("Una dirección de la LAN o la VPN. localhost es el propio iPhone.")
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textMuted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Cancelar", action: onCancel)
                    .buttonStyle(OCGhostButtonStyle())

                Spacer()

                Button("Abrir", action: onOpen)
                    .buttonStyle(OCPrimaryButtonStyle())
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(OCTheme.canvas)
        .onAppear {
            tailscale = TailscaleStatus.current()
        }
    }

    /// Dirección del servidor dentro de la tailnet, para copiarla o pegarla sin
    /// escribirla a mano. Solo aparece si el servidor se alcanza por Tailscale y
    /// la VPN está activa en este dispositivo.
    private var tailscaleAddress: String? {
        guard tailscale.connected,
              let address = model.serverWebUIAddress,
              let host = URL(string: address)?.host,
              TailscaleStatus.isTailscaleHost(host)
        else {
            return nil
        }
        return address
    }
}

private struct ShortcutLayer: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            Button("Nueva sesión") {
                Task { await model.newChat() }
            }
            .keyboardShortcut("t", modifiers: .command)

            Button("Nueva terminal") {
                Task { await model.newTerminal() }
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])

            Button("Nuevo navegador") {
                model.newBrowser(rawURL: "")
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])

            Button("Cerrar pestaña") {
                if let id = model.activeTabID {
                    model.closeTab(id)
                }
            }
            .keyboardShortcut("w", modifiers: .command)

            Button("Siguiente pestaña") {
                model.selectRelative(1)
            }
            .keyboardShortcut(.tab, modifiers: .control)

            Button("Pestaña anterior") {
                model.selectRelative(-1)
            }
            .keyboardShortcut(.tab, modifiers: [.control, .shift])

            Button("Siguiente pestaña") {
                model.selectRelative(1)
            }
            .keyboardShortcut("]", modifiers: [.command, .shift])

            Button("Pestaña anterior") {
                model.selectRelative(-1)
            }
            .keyboardShortcut("[", modifiers: [.command, .shift])

            ForEach(1...9, id: \.self) { number in
                Button("Pestaña \(number)") {
                    model.selectIndex(number)
                }
                .keyboardShortcut(KeyEquivalent(Character(String(number))), modifiers: .command)
            }
        }
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

extension View {
    /// En el iPhone Duo la barra de pestañas del sistema vive en el rail
    /// vertical, debajo de los indicadores de estado, junto a los items de la
    /// barra de navegación. `defaultTabBarPlacement(.sidebar)` pide esa
    /// colocación; en el iPhone normal no hay sidebar y se queda la barra
    /// inferior de siempre.
    ///
    /// Es también la razón de usar la `TabView` nativa en lugar de una barra
    /// propia: el sistema solo mueve al rail las barras de contenedores
    /// nativos, nunca el chrome hecho a mano.
    @ViewBuilder
    func duoSidebarTabBar() -> some View {
        if #available(iOS 27.0, *) {
            self.defaultTabBarPlacement(.sidebar)
        } else {
            self
        }
    }
}
