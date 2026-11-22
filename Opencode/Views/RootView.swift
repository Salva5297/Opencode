import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase

    @State private var showSettings = false
    @State private var showBrowserPrompt = false
    @State private var newBrowserURL = ""

    var body: some View {
        GeometryReader { proxy in
            let mode = LayoutMode.resolve(width: proxy.size.width, sizeClass: sizeClass)

            ZStack {
                Color(uiColor: .systemBackground)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    TopBar(mode: mode, showSettings: $showSettings)

                    if mode != .folded {
                        TabStripView(onNewBrowser: { showBrowserPrompt = true })
                        Divider()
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
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showBrowserPrompt) {
            NavigationStack {
                Form {
                    TextField("http://192.168.1.10:3000", text: $newBrowserURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    Text("Escribe la dirección de un servicio de la LAN o de la VPN. localhost es el propio iPhone.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .navigationTitle("Nuevo navegador")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Abrir") {
                            model.newBrowser(rawURL: newBrowserURL)
                            newBrowserURL = ""
                            showBrowserPrompt = false
                        }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancelar") {
                            showBrowserPrompt = false
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .background(alignment: .topLeading) {
            ShortcutLayer()
                .frame(width: 1, height: 1)
                .opacity(0.01)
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
                        Divider()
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
                        Divider()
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
            Text("Preparando la pestaña…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "rectangle.on.rectangle")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)

            Text("Sin pestañas")
                .font(.title3.weight(.semibold))

            Text("Abre una sesión, una terminal o un navegador con el botón +.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            if case .failed(let message) = model.connection {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TopBar: View {
    @EnvironmentObject private var model: AppModel

    let mode: LayoutMode
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(model.connection.tint)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 1) {
                Text(model.activeTab.map { model.title(for: $0) } ?? "Opencode")
                    .font(.headline)
                    .lineLimit(1)

                Text(mode.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if mode == .open {
                splitMenu
            }

            Button {
                Task { await model.connect() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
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
