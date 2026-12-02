import SwiftUI
import UIKit

struct ChatPane: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var chat: ChatSessionModel

    /// Modificadores armados en la barra del teclado del chat.
    @State private var armed: Set<TerminalKeyboardModifier> = []

    /// El usuario está leyendo el final del hilo: solo entonces se le sigue.
    @State private var isNearBottom = true
    /// Pasos llegados mientras el usuario leía más arriba.
    @State private var pendingSteps = 0
    /// Petición de bajar al final (toque en la barra de actividad).
    @State private var scrollRequest = 0

    var body: some View {
        VStack(spacing: 0) {
            header

            // El turno en curso se ve siempre, aunque el hilo esté desplazado
            // arriba: la fase, la acción de ahora, el tiempo y el stop.
            if chat.activity.isActive {
                OCDivider()
                AgentActivityBar(chat: chat) {
                    Task { await app.interrupt(sessionID: chat.sessionID) }
                } onFocus: {
                    scrollRequest += 1
                }
            }

            OCDivider()
            transcript

            if !chat.permissions.isEmpty {
                permissionsBar
            }

            if chat.activity.phase.isWaitingForm {
                formBanner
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
                Text(app.visibleTitle(for: chat))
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

                    ForEach(chat.transcript) { message in
                        ChatMessageRow(message: message)
                            .id(message.id)
                    }

                    // Mientras el agente trabaja, el hilo lo dice con un
                    // símbolo de carga aunque todavía no haya escrito nada.
                    if chat.status.isRunning {
                        ChatWorkingRow()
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
            // Se sigue el hilo solo si el usuario está abajo: leer arriba no
            // puede acabar con la vista arrastrada al final a cada paso.
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height
                    - geometry.contentOffset.y
                    - geometry.containerSize.height < 80
            } action: { _, near in
                isNearBottom = near
                if near { pendingSteps = 0 }
            }
            .onChange(of: scrollSignature) { _, _ in
                guard isNearBottom || chat.messages.last?.role == .user else {
                    if chat.activity.isActive { pendingSteps += 1 }
                    return
                }
                pendingSteps = 0
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .onChange(of: scrollRequest) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .onAppear {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .overlay(alignment: .bottomTrailing) {
                if pendingSteps > 0 {
                    newStepsButton(proxy)
                }
            }
        }
    }

    /// Aviso de que el turno avanza mientras el usuario lee más arriba.
    private func newStepsButton(_ proxy: ScrollViewProxy) -> some View {
        Button {
            pendingSteps = 0
            Haptics.tap()
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 9, weight: .bold))

                Text(
                    chat.activity.isActive
                        ? "\(app.t("Nuevos pasos", "New steps")) · \(chat.activity.title)"
                        : app.t("Nuevos pasos", "New steps")
                )
                .font(OCTheme.mono(10, weight: .medium))
                .lineLimit(1)
            }
            .foregroundStyle(OCTheme.canvas)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(OCTheme.textBright)
            )
        }
        .buttonStyle(.plain)
        .padding(12)
        .accessibilityLabel(app.t("Bajar a los pasos nuevos", "Jump to the new steps"))
    }

    /// Cambia con cada trozo nuevo del hilo (texto, paso o estado), no solo
    /// cuando entra un mensaje: así la vista sigue al agente que escribe.
    private var scrollSignature: String {
        let last = chat.messages.last
        return [
            String(chat.messages.count),
            last?.id ?? "",
            String(last?.text.count ?? 0),
            String(last?.blocks.count ?? 0),
            String(last?.blocks.last?.body.count ?? 0),
            String(last?.isFinished ?? true),
            String(chat.status.isRunning)
        ].joined(separator: "|")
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

    /// El agente espera una respuesta a un formulario del servidor: se dice
    /// cuál es la pregunta para que el turno no parezca colgado.
    private var formBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(OCTheme.amber)

            VStack(alignment: .leading, spacing: 2) {
                Text(app.t("Esperando formulario", "Waiting for a form"))
                    .font(OCTheme.mono(9, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(1)
                    .foregroundStyle(OCTheme.amber)

                if !chat.activity.detail.isEmpty {
                    Text(chat.activity.detail)
                        .font(OCTheme.mono(11))
                        .foregroundStyle(OCTheme.textPrimary)
                        .lineLimit(3)
                }

                Text(app.t(
                    "Contéstalo desde la sesión del servidor.",
                    "Answer it from the server session."
                ))
                .font(OCTheme.mono(9))
                .foregroundStyle(OCTheme.textMuted)
            }

            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OCTheme.amber.opacity(0.08))
        .overlay(alignment: .top) { OCDivider() }
    }

    // MARK: - Agente, modelo y potencia

    /// Fila sobre el compositor con lo que se puede elegir para la sesión:
    /// agente, modelo y, si el modelo lo admite, su potencia (`default`,
    /// `low`, `high`, `max`…), el contexto que se lleva y el botón de
    /// comandos.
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

            contextMenu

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

    private func configChip(
        symbol: String,
        text: String,
        tint: Color = OCTheme.textSecondary
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
            Text(text)
                .font(OCTheme.mono(10, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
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

    // MARK: - Contexto

    /// Lo que ocupa el contexto y lo que cabe: los tokens del último turno y
    /// el tope que publica el modelo elegido.
    private var contextUsage: ChatContextUsage? {
        guard let used = chat.contextUsed else { return nil }
        return ChatContextUsage(used: used, limit: selectedModel?.contextLimit)
    }

    /// `24,3k/200k`: lo usado y el total, del que se deduce lo que queda.
    private var contextLabel: String {
        guard let usage = contextUsage else { return "—" }
        guard let limit = usage.limit else { return ChatContextUsage.short(usage.used) }
        return "\(ChatContextUsage.short(usage.used))/\(ChatContextUsage.short(limit))"
    }

    /// Se tiñe al acercarse al tope: ámbar a partir del 70 %, rojo del 90 %.
    private var contextTint: Color {
        guard let percent = contextUsage?.percent else { return OCTheme.textSecondary }
        if percent >= 90 { return OCTheme.red }
        if percent >= 70 { return OCTheme.amber }
        return OCTheme.textSecondary
    }

    /// El contexto, con lo usado y lo que queda, y el atajo para compactar.
    private var contextMenu: some View {
        Menu {
            let usage = contextUsage

            if let usage {
                if let limit = usage.limit {
                    Text("\(app.t("Usado", "Used")): \(ChatContextUsage.short(usage.used)) / \(ChatContextUsage.short(limit))\(usage.percent.map { " · \($0) %" } ?? "")")
                    Text("\(app.t("Queda", "Left")): \(ChatContextUsage.short(usage.remaining ?? 0))")
                } else {
                    Text("\(app.t("Usado", "Used")): \(ChatContextUsage.short(usage.used))")
                    Text(app.t("El servidor no publica el tope del modelo.", "The server publishes no model limit."))
                }
            } else {
                Text(app.t("Todavía no hay tokens de un turno.", "No tokens from a turn yet."))
            }

            Divider()

            Button {
                Task { await app.compact(sessionID: chat.sessionID) }
            } label: {
                Label(
                    app.t("Compactar la conversación", "Compact the conversation"),
                    systemImage: "rectangle.compress.vertical"
                )
            }
            .disabled(chat.messages.isEmpty || chat.isSending)
        } label: {
            configChip(
                symbol: "gauge.with.dots.needle.67percent",
                text: contextLabel,
                tint: contextTint
            )
        }
        .accessibilityLabel(app.t("Contexto de la conversación", "Conversation context"))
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
        // Los comandos propios de la app (`/compact`, `/new`) van en la lista
        // junto a los que publica el servidor.
        guard !query.isEmpty else { return app.allCommands }

        let lowered = query.lowercased()
        return app.allCommands
            .filter { $0.name.lowercased().hasPrefix(lowered) }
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

    /// La cabecera dice la fase del turno, no solo «running»: importa si el
    /// agente está razonando, escribiendo o esperando un permiso.
    private var statusLabel: String {
        if chat.activity.isActive {
            return chat.activity.title.lowercased()
        }

        switch chat.status {
        case .running:
            return "running"
        case .awaitingPermission:
            return "awaiting permission"
        case .failed:
            return "error"
        case .idle, .unknown:
            return "ready"
        }
    }

    private var statusColor: Color {
        if chat.activity.isActive {
            switch chat.activity.phase.tone {
            case .warning:
                return OCTheme.amber
            case .error:
                return OCTheme.red
            case .success:
                return OCTheme.green
            case .muted:
                return OCTheme.textMuted
            case .neutral:
                return OCTheme.textSecondary
            }
        }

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

/// Un mensaje del hilo. El prompt del usuario y la respuesta del agente son
/// bloques distintos y siempre desplegados; el proceso del agente (lo que
/// piensa y lo que ejecuta) va en bloques que se pliegan solos al terminar y
/// que se pueden abrir y cerrar a mano.
struct ChatMessageRow: View {
    @EnvironmentObject private var app: AppModel
    let message: ChatMessage

    var body: some View {
        switch message.role {
        case .user:
            userRow
        case .assistant:
            assistantRow
        case .tool, .system:
            stepRow
        }
    }

    // MARK: - Prompt del usuario

    private var userRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("user")
                .font(OCTheme.mono(9, weight: .semibold))
                .textCase(.uppercase)
                .tracking(1.2)
                .foregroundStyle(OCTheme.accent)

            Text(message.text)
                .font(OCTheme.mono(13))
                .foregroundStyle(OCTheme.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            timestampLabel
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                .fill(OCTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                .stroke(OCTheme.border, lineWidth: 1)
        )
        .contextMenu { copyMenu }
    }

    // MARK: - Agente: proceso plegable y respuesta fija

    private var assistantRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !message.steps.isEmpty {
                HStack(spacing: 6) {
                    OCEyebrow(text: app.t("Proceso", "Process"))

                    if !message.isFinished {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(OCTheme.amber)
                    }

                    Spacer(minLength: 0)
                }

                ForEach(message.steps) { block in
                    ChatStepView(block: block)
                }
            }

            if !answerText.isEmpty {
                ChatAnswerBlock(text: answerText, isFinished: message.isFinished)
            }

            timestampLabel
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu { copyMenu }
    }

    /// La respuesta se toma del texto del mensaje y nunca de los pasos, para
    /// que el proceso no se cuele en el bloque de la respuesta.
    private var answerText: String {
        message.blocks.isEmpty ? message.text : message.answer
    }

    // MARK: - Shell y avisos del sistema

    private var stepRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(blocks) { block in
                ChatStepView(block: block)
            }

            timestampLabel
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu { copyMenu }
    }

    private var blocks: [ChatBlock] {
        guard message.blocks.isEmpty else { return message.blocks }
        return [
            ChatBlock(
                id: message.id,
                kind: message.role == .tool ? .shell : .note,
                title: message.role.rawValue,
                body: message.text
            )
        ]
    }

    @ViewBuilder
    private var timestampLabel: some View {
        if let timestamp = message.timestamp {
            Text(timestamp, style: .time)
                .font(OCTheme.mono(9))
                .foregroundStyle(OCTheme.textFaint)
        }
    }

    private var copyMenu: some View {
        Button {
            UIPasteboard.general.string = message.text
            Haptics.tap()
        } label: {
            Label(app.t("Copiar", "Copy"), systemImage: "doc.on.doc")
        }
    }
}

/// Un paso del agente: razonamiento, herramienta o shell. Se despliega solo
/// mientras trabaja y se pliega al terminar; el toque manda a partir de ahí.
struct ChatStepView: View {
    @EnvironmentObject private var app: AppModel
    let block: ChatBlock

    /// Lo que eligió el usuario. `nil` sigue la regla automática: desplegado
    /// mientras el paso trabaja o ha fallado, plegado cuando ya terminó.
    @State private var toggled: Bool?
    /// La salida entera, a pantalla completa.
    @State private var showsFullBody = false

    private var isExpanded: Bool { toggled ?? (block.isRunning || block.isFailed) }

    /// Una salida larga no se pinta entera mientras corre: se ven las últimas
    /// líneas y el resto, en una hoja.
    private var isLong: Bool { block.body.count > 900 }

    private var visibleBody: String {
        isLong ? ToolPresentation.tail(block.body, lines: 12) : block.body
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if isExpanded, !block.body.isEmpty {
                // El cuerpo no se selecciona a mano: los toques pliegan el
                // bloque, y su texto se copia entero desde el menú.
                Text(visibleBody)
                    .font(OCTheme.mono(11))
                    .foregroundStyle(OCTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.bottom, isLong ? 4 : 8)
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = block.body
                            Haptics.tap()
                        } label: {
                            Label(app.t("Copiar", "Copy"), systemImage: "doc.on.doc")
                        }
                    }

                if isLong {
                    Button {
                        showsFullBody = true
                    } label: {
                        Label(app.t("Ver todo", "View all"), systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(OCTheme.mono(9, weight: .semibold))
                    }
                    .buttonStyle(OCGhostButtonStyle())
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                .fill(OCTheme.surfaceRaised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                .stroke(block.isFailed ? OCTheme.red.opacity(0.35) : OCTheme.border, lineWidth: 1)
        )
        // Todo el bloque pliega y despliega: el encabezado, la flecha y el
        // propio cuerpo, no solo el botón de la flecha.
        .contentShape(
            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
        )
        .onTapGesture { toggle() }
        .animation(.easeInOut(duration: 0.18), value: block.isRunning)
        .sheet(isPresented: $showsFullBody) { fullBodySheet }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(app.t("Pliega o despliega el bloque.", "Collapses or expands the block."))
    }

    /// La salida entera del paso, sin recortes.
    private var fullBodySheet: some View {
        NavigationStack {
            ScrollView {
                Text(block.body)
                    .font(OCTheme.mono(11))
                    .foregroundStyle(OCTheme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .background(OCTheme.canvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(app.t("Listo", "Done")) { showsFullBody = false }
                }
            }
        }
    }

    private func toggle() {
        Haptics.selection()
        withAnimation(.easeInOut(duration: 0.18)) {
            toggled = !isExpanded
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(OCTheme.textMuted)
                .frame(width: 8)

            statusGlyph

            Text(title)
                .font(OCTheme.mono(9, weight: .semibold))
                .textCase(.uppercase)
                .tracking(1)
                .foregroundStyle(tint)
                .lineLimit(1)

            if !isExpanded, let preview {
                Text(preview)
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.textFaint)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var statusGlyph: some View {
        switch block.status {
        case .running:
            ProgressView()
                .controlSize(.mini)
                .tint(OCTheme.amber)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9))
                .foregroundStyle(OCTheme.red)
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(OCTheme.green.opacity(0.85))
        }
    }

    private var title: String {
        switch block.kind {
        case .reasoning:
            return app.t("razonamiento", "reasoning")
        case .tool, .note:
            return block.title
        case .shell:
            return "shell"
        case .text:
            return app.t("respuesta", "answer")
        }
    }

    private var tint: Color {
        switch block.kind {
        case .reasoning, .note:
            return OCTheme.textSecondary
        case .tool, .shell:
            return OCTheme.amber
        case .text:
            return OCTheme.textMuted
        }
    }

    /// Primera línea del paso, para reconocerlo con el bloque plegado.
    private var preview: String? {
        guard let line = block.body.split(separator: "\n").first else { return nil }
        let text = line.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}

/// La respuesta del agente. Va aparte del proceso, siempre desplegada y sin
/// control de plegado: nunca deja de verse.
struct ChatAnswerBlock: View {
    @EnvironmentObject private var app: AppModel
    let text: String
    /// La respuesta ya está cerrada: su Markdown se puede interpretar. Mientras
    /// el agente escribe se pinta el texto tal cual, que es lo que cambia.
    var isFinished: Bool = true

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(OCTheme.accent)
                .frame(width: 2)

            VStack(alignment: .leading, spacing: 6) {
                OCEyebrow(text: app.t("Respuesta", "Answer"))

                if isFinished {
                    ChatAnswerMarkdown(text: text)
                } else {
                    Text(text)
                        .font(OCTheme.mono(13))
                        .foregroundStyle(OCTheme.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// La respuesta interpretada como Markdown. Se analiza una vez por texto: el
/// hilo se sondea cada 1,5 s y no se puede volver a trocear en cada refresco.
private struct ChatAnswerMarkdown: View {
    let text: String

    @State private var blocks: [MarkdownBlock] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if blocks.isEmpty {
                Text(text)
                    .font(OCTheme.mono(13))
                    .foregroundStyle(OCTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(blocks.enumerated()), id: \.offset) { item in
                    MarkdownBlockView(block: item.element)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .task(id: text) {
            blocks = MarkdownBlock.parse(text)
        }
    }
}

/// Fila mientras el agente trabaja: el símbolo de carga que dice que el hilo
/// sigue vivo aunque todavía no haya un paso que enseñar.
struct ChatWorkingRow: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.mini)
                .tint(OCTheme.amber)

            Text(app.t("El agente está trabajando…", "The agent is working…"))
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textSecondary)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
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
