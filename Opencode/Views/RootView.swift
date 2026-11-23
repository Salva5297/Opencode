import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase

    @State private var showSettings = false
    @State private var showPair = false
    @State private var showSessions = false
    @State private var showBrowserPrompt = false
    @State private var newBrowserURL = ""

    var body: some View {
        GeometryReader { proxy in
            let mode = LayoutMode.resolve(width: proxy.size.width, sizeClass: sizeClass)

            ZStack {
                OCTheme.canvas
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    TopBar(
                        mode: mode,
                        showSettings: $showSettings,
                        showPair: $showPair,
                        showSessions: $showSessions
                    )

                    if mode != .folded {
                        TabStripView(onNewBrowser: { showBrowserPrompt = true })
                    }

                    if model.activeTab != nil, let issue = statusIssue {
                        statusBanner(issue)
                    }

                    content(mode: mode, size: proxy.size)

                    if mode == .folded {
                        TabStripView(compact: true, onNewBrowser: { showBrowserPrompt = true })
                    }
                }
            }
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
        .onChange(of: scenePhase) { _, phase in
            model.handleScenePhase(phase)
        }
        .onOpenURL { url in
            Task { await model.handle(url: url) }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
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
                .lineLimit(1)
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
            Text("Sin pestañas")
                .font(OCTheme.mono(22, weight: .regular))
                .foregroundStyle(OCTheme.textBright)

            Text("Abre una sesión, una terminal o un navegador. Cada pestaña mantiene su propio estado.")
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
                Button("Nueva sesión") {
                    Task { await model.newChat() }
                }
                .buttonStyle(OCPrimaryButtonStyle(fullWidth: true))

                Button("Sesiones del servidor") {
                    showSessions = true
                }
                .buttonStyle(OCSecondaryButtonStyle())

                Button("Nueva terminal") {
                    Task { await model.newTerminal() }
                }
                .buttonStyle(OCGhostButtonStyle())

                Button("Nuevo navegador") {
                    showBrowserPrompt = true
                }
                .buttonStyle(OCGhostButtonStyle())
            }
            .padding(.top, 6)
        }
    }
}

private struct NewBrowserSheet: View {
    @Binding var url: String
    let onOpen: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            OCEyebrow(text: "Nuevo navegador")

            OCTextField(
                placeholder: "http://192.168.1.10:3000",
                text: $url,
                keyboard: .URL
            )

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
    }
}

private struct TopBar: View {
    @EnvironmentObject private var model: AppModel

    let mode: LayoutMode
    @Binding var showSettings: Bool
    @Binding var showPair: Bool
    @Binding var showSessions: Bool

    var body: some View {
        HStack(spacing: 8) {
            OCMark(size: 15)

            Text("opencode")
                .font(OCTheme.mono(15, weight: .semibold))
                .foregroundStyle(OCTheme.textBright)

            Text("v2")
                .font(OCTheme.mono(9, weight: .semibold))
                .foregroundStyle(OCTheme.textMuted)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .overlay(
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .stroke(OCTheme.border, lineWidth: 1)
                )

            Spacer()

            serverMenu

            if mode == .open {
                splitMenu
            }

            Button {
                showSessions = true
            } label: {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 12))
                    .foregroundStyle(OCTheme.textSecondary)
            }
            .buttonStyle(.plain)
            .disabled(model.activeServerID == nil)

            Button {
                Task { await model.connect() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
                    .foregroundStyle(OCTheme.textSecondary)
            }
            .buttonStyle(.plain)

            Button {
                showSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 13))
                    .foregroundStyle(OCTheme.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(OCTheme.canvas)
        .overlay(alignment: .bottom) {
            OCDivider()
        }
    }

    /// Nombre del servidor activo y estado de la conexión. Un toque permite
    /// cambiar de servidor o añadir otro con QR.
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
                showSettings = true
            } label: {
                Label("Ajustes del servidor", systemImage: "slider.horizontal.3")
            }
        } label: {
            HStack(spacing: 4) {
                OCStatusDot(color: model.connection.tint, size: 4)
                Text(model.activeBookmark?.displayName ?? "Sin servidor")
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.textMuted)
                    .lineLimit(1)
                    .frame(maxWidth: 110, alignment: .leading)
            }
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
            Image(systemName: model.splitCompanion == nil ? "rectangle" : "rectangle.split.2x1")
                .font(.system(size: 12))
                .foregroundStyle(OCTheme.textSecondary)
        }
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
