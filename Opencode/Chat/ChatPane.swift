import SwiftUI
import UIKit

struct ChatPane: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var chat: ChatSessionModel

    /// Modificadores armados en la barra del teclado del chat.
    @State private var armed: Set<TerminalKeyboardModifier> = []

    var body: some View {
        VStack(spacing: 0) {
            header
            OCDivider()
            transcript

            if !chat.permissions.isEmpty {
                permissionsBar
            }

            if !slashMatches.isEmpty {
                slashMenu
            }
        }
        // El compositor queda siempre por encima del teclado: el campo de
        // texto no se esconde detrás y las teclas de ⌘/⌃/⌥ se ven entre el
        // campo y el teclado.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                configBar
                composer
            }
            .background(OCTheme.canvas)
        }
        .background(OCTheme.canvas)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                OCEyebrow(text: "Session")
                Spacer()
                OCStatusDot(color: statusColor, size: 4)
                Text(statusLabel)
                    .font(OCTheme.mono(9, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(1)
                    .foregroundStyle(statusColor)
            }

            HStack(spacing: 8) {
                Text(chat.title)
                    .font(OCTheme.mono(15, weight: .medium))
                    .foregroundStyle(OCTheme.textBright)
                    .lineLimit(1)

                Spacer()

                if chat.status.isRunning {
                    Button("stop") {
                        Task { await app.interrupt(sessionID: chat.sessionID) }
                    }
                    .buttonStyle(OCGhostButtonStyle())
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OCTheme.canvas)
        .contentShape(Rectangle())
        .onTapGesture { dismissKeyboard() }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if chat.messages.isEmpty {
                        emptyState
                    }

                    ForEach(chat.messages) { message in
                        ChatMessageRow(message: message)
                            .id(message.id)
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("bottom")
                }
                .padding(14)
            }
            .refreshable {
                await app.reloadChat(chat.sessionID)
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .onChange(of: chat.messages.last?.id) { _, _ in
                withAnimation {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .onAppear {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            OCEyebrow(text: app.t("Sesión vacía", "Empty session"))
            Text(app.t("Escribe un mensaje para empezar a trabajar con el agente.", "Write a message to start working with the agent."))
                .font(OCTheme.mono(12))
                .foregroundStyle(OCTheme.textSecondary)
        }
        .padding(.vertical, 18)
    }

    private var permissionsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(chat.permissions) { permission in
                    PermissionCard(permission: permission)
                        .frame(width: 330)
                }
            }
            .padding(10)
        }
        .background(OCTheme.canvas)
        .overlay(alignment: .top) { OCDivider() }
    }

    // MARK: - Agente, modelo y potencia

    /// Fila sobre el compositor con lo que se puede elegir para la sesión:
    /// agente, modelo y, si el modelo lo admite, su potencia (`default`,
    /// `low`, `high`, `max`…).
    private var configBar: some View {
        HStack(spacing: 6) {
            agentMenu
            modelMenu
            variantMenu

            Spacer(minLength: 0)

            if chat.isSwitching {
                ProgressView()
                    .controlSize(.mini)
                    .tint(OCTheme.textSecondary)
            }

            Button {
                let draft = chat.draft
                if draft.isEmpty || draft.hasSuffix(" ") || draft.hasSuffix("\n") {
                    chat.draft = draft + "/"
                }
            } label: {
                Image(systemName: "slash.circle")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(OCGhostButtonStyle())
            .accessibilityLabel("Comandos de barra")
            .disabled(app.allCommands.isEmpty)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(OCTheme.canvas)
        .overlay(alignment: .top) { OCDivider() }
    }

    @ViewBuilder
    private var agentMenu: some View {
        let options = app.agents.filter(\.isSelectable)

        Menu {
            if options.isEmpty {
                Text(app.t("El servidor no publica agentes.", "The server publishes no agents."))
            }

            ForEach(options) { agent in
                Button {
                    Task { await app.selectAgent(agent.id, sessionID: chat.sessionID) }
                } label: {
                    if agent.id == chat.agentID {
                        Label(agent.displayName, systemImage: "checkmark")
                    } else {
                        Text(agent.displayName)
                    }
                }
            }
        } label: {
            configChip(
                symbol: "person.crop.circle",
                text: selectedAgent?.displayName ?? chat.agentID ?? app.t("agente", "agent")
            )
        }
        .disabled(options.isEmpty)
    }

    private var modelMenu: some View {
        Menu {
            if app.models.isEmpty {
                Text(app.t("El servidor no publica modelos.", "The server publishes no models."))
            }

            ForEach(modelProviders, id: \.self) { provider in
                Section(provider) {
                    ForEach(app.models.filter { $0.providerID == provider }) { model in
                        Button {
                            select(model)
                        } label: {
                            if model.id == chat.model?.id {
                                Label(model.name, systemImage: "checkmark")
                            } else {
                                Text(model.name)
                            }
                        }
                    }
                }
            }
        } label: {
            configChip(
                symbol: "cpu",
                text: selectedModel?.name ?? chat.model?.id ?? app.t("modelo", "model")
            )
        }
        .disabled(app.models.isEmpty)
    }

    @ViewBuilder
    private var variantMenu: some View {
        if let model = selectedModel, !model.variants.isEmpty {
            Menu {
                Button {
                    select(model, variant: nil)
                } label: {
                    if chat.model?.variant == nil {
                        Label("default", systemImage: "checkmark")
                    } else {
                        Text("default")
                    }
                }

                ForEach(model.variants, id: \.self) { variant in
                    Button {
                        select(model, variant: variant)
                    } label: {
                        if chat.model?.variant == variant {
                            Label(variant, systemImage: "checkmark")
                        } else {
                            Text(variant)
                        }
                    }
                }
            } label: {
                configChip(
                    symbol: "gauge.with.dots.needle.50percent",
                    text: chat.model?.variant ?? "default"
                )
            }
        }
    }

    private var selectedAgent: AgentInfo? {
        guard let agentID = chat.agentID else { return nil }
        return app.agents.first { $0.id == agentID }
    }

    private var selectedModel: ModelInfo? {
        guard let ref = chat.model else { return nil }
        return app.models.first { $0.id == ref.id && $0.providerID == ref.providerID }
            ?? app.models.first { $0.id == ref.id }
    }

    private var modelProviders: [String] {
        var seen: Set<String> = []
        return app.models.compactMap { model in
            guard seen.insert(model.providerID).inserted else { return nil }
            return model.providerID
        }
    }

    private func select(_ model: ModelInfo, variant: String? = nil) {
        guard let ref = ModelRef(model: model, variant: variant) else { return }
        Haptics.selection()
        Task { await app.selectModel(ref, sessionID: chat.sessionID) }
    }

    private func configChip(symbol: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
            Text(text)
                .font(OCTheme.mono(10, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(OCTheme.textSecondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: OCTheme.radiusChip, style: .continuous)
                .fill(OCTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OCTheme.radiusChip, style: .continuous)
                .stroke(OCTheme.borderSoft, lineWidth: 1)
        )
    }

    // MARK: - Comandos de barra

    /// Lo que el usuario escribió tras la barra, mientras no haya un espacio:
    /// es lo que filtra la lista de comandos.
    private var slashQuery: String? {
        let text = chat.draft
        guard text.hasPrefix("/") else { return nil }
        let body = text.dropFirst()
        guard !body.contains(where: { $0 == " " || $0 == "\n" }) else { return nil }
        return String(body)
    }

    private var slashMatches: [SlashCommand] {
        guard let query = slashQuery, !app.allCommands.isEmpty else { return [] }
        guard !query.isEmpty else { return app.commands }

        let lowered = query.lowercased()
        return app.commands
            .filter { $0.name.lowercased().hasPrefix(lowered) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var slashMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                OCEyebrow(text: app.t("Comandos", "Commands"))
                Spacer()
                Text("\(slashMatches.count)")
                    .font(OCTheme.mono(9))
                    .foregroundStyle(OCTheme.textFaint)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(slashMatches) { command in
                        Button {
                            pick(command)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("/\(command.name)")
                                    .font(OCTheme.mono(11, weight: .medium))
                                    .foregroundStyle(OCTheme.textBright)

                                if let description = command.description {
                                    Text(description)
                                        .font(OCTheme.mono(10))
                                        .foregroundStyle(OCTheme.textMuted)
                                        .lineLimit(2)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        OCDivider()
                    }
                }
            }
            .frame(maxHeight: 260)
        }
        .background(OCTheme.surface)
        .overlay(alignment: .top) { OCDivider() }
    }

    private func pick(_ command: SlashCommand) {
        Haptics.selection()
        chat.draft = "/\(command.name) "
    }

    /// Barra sobre el teclado del sistema, entre el campo de texto y el
    /// teclado, con las teclas que iOS no ofrece: ⌘, ⌃, ⌥, ⇧, esc, tab, ⌫,
    /// ⏎ y pegar. Los modificadores se arman y se quedan marcados.
    private var chatKeyBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
            ForEach(TerminalKeyboardModifier.allCases, id: \.self) { modifier in
                Button {
                    if armed.contains(modifier) {
                        armed.remove(modifier)
                    } else {
                        armed.insert(modifier)
                    }
                } label: {
                    Text(modifier.symbol)
                        .font(OCTheme.mono(13, weight: .medium))
                        .foregroundStyle(armed.contains(modifier) ? OCTheme.canvas : OCTheme.textPrimary)
                        .frame(minWidth: 28, minHeight: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(armed.contains(modifier) ? OCTheme.accent : OCTheme.surfaceButton)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(modifier.label)
            }

            Button("esc") { dismissKeyboard() }
                .buttonStyle(OCGhostButtonStyle())
            Button("tab") { chat.draft += "  " }
                .buttonStyle(OCGhostButtonStyle())
            Button("⌫") {
                if !chat.draft.isEmpty { chat.draft.removeLast() }
            }
            .buttonStyle(OCGhostButtonStyle())
            Button("⏎") {
                Task { await app.sendPrompt(sessionID: chat.sessionID) }
            }
            .buttonStyle(OCGhostButtonStyle())
            .disabled(!canSend)
            Button(app.t("pegar", "paste")) {
                if let text = UIPasteboard.general.string { chat.draft += text }
            }
            .buttonStyle(OCGhostButtonStyle())
            }
            .padding(.vertical, 2)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField(app.t("Escribe un mensaje…", "Type a message…"), text: $chat.draft, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .font(OCTheme.mono(13))
                    .foregroundStyle(OCTheme.textPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                            .fill(OCTheme.surfaceRaised)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                            .stroke(OCTheme.borderSoft, lineWidth: 1)
                    )
                    .onSubmit {
                        Task { await app.sendPrompt(sessionID: chat.sessionID) }
                    }

                Button {
                    Task { await app.sendPrompt(sessionID: chat.sessionID) }
                } label: {
                    Image(systemName: sendSymbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(canSend ? OCTheme.canvas : OCTheme.textMuted)
                        .frame(width: 34, height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                                .fill(canSend ? OCTheme.textBright : OCTheme.surfaceButton)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
            }

            // Las teclas que iOS no ofrece, justo entre el campo de texto y el
            // teclado del sistema.
            chatKeyBar

            if let error = chat.lastError {
                Text(error)
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.amber)
                    .lineLimit(3)
            }
        }
        .padding(10)
        .background(OCTheme.canvas)
    }

    /// Un comando se ejecuta en el servidor: el botón lo anuncia con `⏎`.
    private var sendSymbol: String {
        if chat.isSending { return "hourglass" }
        if app.matchCommand(in: chat.draft) != nil { return "return" }
        return "arrow.up"
    }

    private var canSend: Bool {
        !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !chat.isSending
    }

    private var statusLabel: String {
        switch chat.status {
        case .running:
            return "running"
        case .awaitingPermission:
            return "awaiting permission"
        case .idle:
            return "idle"
        case .failed:
            return "error"
        case .unknown:
            return "idle"
        }
    }

    private var statusColor: Color {
        switch chat.status {
        case .running:
            return OCTheme.amber
        case .awaitingPermission:
            return OCTheme.accent
        case .idle:
            return OCTheme.green
        case .failed:
            return OCTheme.red
        case .unknown:
            return OCTheme.textFaint
        }
    }
}

struct ChatMessageRow: View {
    @EnvironmentObject private var app: AppModel
    let message: ChatMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(roleLabel)
                .font(OCTheme.mono(9, weight: .semibold))
                .textCase(.uppercase)
                .tracking(1.2)
                .foregroundStyle(roleColor)

            Text(message.text)
                .font(message.role == .tool ? OCTheme.mono(11) : OCTheme.mono(13))
                .foregroundStyle(OCTheme.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let timestamp = message.timestamp {
                Text(timestamp, style: .time)
                    .font(OCTheme.mono(9))
                    .foregroundStyle(OCTheme.textFaint)
            }
        }
        .padding(message.role == .tool || message.role == .user ? 10 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
        .overlay(border)
        .contextMenu {
            Button {
                UIPasteboard.general.string = message.text
                Haptics.tap()
            } label: {
                Label(app.t("Copiar", "Copy"), systemImage: "doc.on.doc")
            }
        }
    }

    private var roleLabel: String {
        switch message.role {
        case .user:
            return "user"
        case .assistant:
            return "assistant"
        case .tool:
            return "tool"
        case .system:
            return "system"
        }
    }

    private var roleColor: Color {
        switch message.role {
        case .user:
            return OCTheme.accent
        case .assistant:
            return OCTheme.textMuted
        case .tool:
            return OCTheme.amber
        case .system:
            return OCTheme.textFaint
        }
    }

    private var background: Color {
        switch message.role {
        case .user:
            return OCTheme.surface
        case .tool:
            return OCTheme.surfaceRaised
        case .assistant, .system:
            return .clear
        }
    }

    @ViewBuilder
    private var border: some View {
        if message.role == .user || message.role == .tool {
            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                .stroke(OCTheme.border, lineWidth: 1)
        }
    }
}

struct PermissionCard: View {
    @EnvironmentObject private var app: AppModel
    let permission: PermissionRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(app.t("Permiso", "Permission")) · \(permission.action)")
                .font(OCTheme.mono(9, weight: .semibold))
                .textCase(.uppercase)
                .tracking(1.2)
                .foregroundStyle(OCTheme.amber)
                .lineLimit(1)

            if !permission.resources.isEmpty {
                Text(permission.resources.joined(separator: " · "))
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.textSecondary)
                    .lineLimit(2)
            }

            if let message = permission.message, !message.isEmpty {
                Text(message)
                    .font(OCTheme.mono(11))
                    .foregroundStyle(OCTheme.textPrimary)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                Button(app.t("Una vez", "Once")) {
                    Task { await app.reply(permission: permission, reply: "once") }
                }
                .buttonStyle(OCPrimaryButtonStyle())

                Button(app.t("Siempre", "Always")) {
                    Task { await app.reply(permission: permission, reply: "always") }
                }
                .buttonStyle(OCSecondaryButtonStyle())

                Button(app.t("Rechazar", "Reject")) {
                    Task { await app.reply(permission: permission, reply: "reject") }
                }
                .buttonStyle(OCGhostButtonStyle())
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                .fill(OCTheme.amber.opacity(0.08))
        )
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(OCTheme.amber)
                .frame(width: 2)
        }
        .overlay(
            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                .stroke(OCTheme.amber.opacity(0.35), lineWidth: 1)
        )
    }
}
