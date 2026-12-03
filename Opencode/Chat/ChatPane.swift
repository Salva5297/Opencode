import SwiftUI
import UIKit

struct ChatPane: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var chat: ChatSessionModel

    /// Modifiers armed on the chat's keyboard bar.
    @State private var armed: Set<TerminalKeyboardModifier> = []

    /// Dictation: the prompt is asked out loud and written in the composer,
    /// so it can be read and changed before it is sent.
    @StateObject private var voice = VoiceDictation()

    /// The user is reading the end of the thread: only then is it followed.
    @State private var isNearBottom = true
    /// Steps that arrived while the user was reading further up.
    @State private var pendingSteps = 0
    /// Request to jump to the end (tap on the activity bar).
    @State private var scrollRequest = 0
    /// The user has the thread under the finger: while that lasts it is not
    /// followed, not even if the end is still in view.
    @State private var isScrollingByHand = false
    /// When the thread was last brought to the end, to not do it for every
    /// piece of the answer.
    @State private var lastFollowAt = Date.distantPast
    /// The help sheet: what each thing in the app is for.
    @State private var showHelp = false

    var body: some View {
        VStack(spacing: 0) {
            header

            // The turn in progress is always visible, even if the thread is
            // scrolled up: the phase, the action right now, the time and stop.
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
        // The composer always stays above the keyboard: the text field is not
        // hidden behind it and the ⌘/⌃/⌥ keys show between the field and the
        // keyboard.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                configBar
                composer
            }
            .background(OCTheme.canvas)
        }
        .background(OCTheme.canvas)
        .sheet(isPresented: $showHelp) {
            HelpSheet()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                OCEyebrow(text: app.t("Sesión", "Session"))
                Spacer()
                OCStatusDot(color: statusColor, size: 4)
                Text(statusLabel)
                    .font(OCTheme.mono(10, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(1)
                    .foregroundStyle(statusColor)
            }

            HStack(spacing: 8) {
                Text(app.visibleTitle(for: chat))
                    .font(OCTheme.mono(16, weight: .medium))
                    .foregroundStyle(OCTheme.textBright)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                if chat.status.isRunning {
                    Button("stop") {
                        Task { await app.interrupt(sessionID: chat.sessionID) }
                    }
                    .buttonStyle(OCGhostButtonStyle())
                }
            }

            // How full the context is, as a hairline under the title: the turn
            // bar says what is happening, this says whether the next turn fits
            // without having to open the menu.
            contextRule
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

                    // While the agent works, the thread says so with a
                    // loading symbol even if nothing has been written yet.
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
            // The thread opens at its end, where the work is.
            .defaultScrollAnchor(.bottom)
            // A thread shorter than the screen does not bounce: bouncing there
            // read as the view escaping from the finger.
            .scrollBounceBehavior(.basedOnSize)
            // The thread is followed only if the user is at the bottom AND has
            // let go of it. Following while the finger is on the screen was
            // most of the "stuck" feeling: every step of the agent pulled the
            // view back down in the middle of a drag, and the list never went
            // where the user was taking it.
            .onScrollPhaseChange { _, phase in
                let byHand = phase == .tracking || phase == .interacting || phase == .decelerating
                if isScrollingByHand != byHand { isScrollingByHand = byHand }
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height
                    - geometry.contentOffset.y
                    - geometry.containerSize.height < 80
            } action: { _, near in
                isNearBottom = near
                if near { pendingSteps = 0 }
            }
            .onChange(of: scrollSignature) { _, _ in
                // A message just sent is always followed, wherever the thread
                // was: that is where the answer is going to be written.
                let justSent = chat.messages.last?.role == .user

                guard (isNearBottom || justSent), !isScrollingByHand else {
                    if chat.activity.isActive { pendingSteps += 1 }
                    return
                }

                pendingSteps = 0
                follow(proxy)
            }
            .onChange(of: isScrollingByHand) { _, byHand in
                // The thread was left at the end: the steps that arrived while
                // the finger was down are caught up with now, once.
                if !byHand, isNearBottom, pendingSteps > 0 {
                    pendingSteps = 0
                    follow(proxy)
                }
            }
            .onChange(of: scrollRequest) { _, _ in
                Haptics.tap()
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

    /// Follows the end of the thread, at most a few times a second.
    ///
    /// While the agent writes, the text changes twenty times a second and a
    /// scroll for each piece kept the view moving all the time. The animation
    /// is also left out while it writes —an animation interrupted by the next
    /// step never finishes— and kept for the end of the turn, when nothing else
    /// is moving.
    private func follow(_ proxy: ScrollViewProxy) {
        let now = Date()
        guard now.timeIntervalSince(lastFollowAt) >= 0.12 else { return }
        lastFollowAt = now

        if chat.activity.isActive {
            proxy.scrollTo("bottom", anchor: .bottom)
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    /// Notice that the turn is advancing while the user reads further up.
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

    /// Changes with every new piece of the thread (text, step or state), not
    /// only when a message comes in: so the view follows the writing agent.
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

    /// Empty session: what to do, in the order it is done. It is the first
    /// screen anyone meets and it said only "write a message".
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            OCEyebrow(text: app.t("Sesión vacía", "Empty session"))

            Text(app.t(
                "Escribe abajo lo que quieres hacer. El agente trabaja en tu ordenador y aquí ves lo que hace, paso a paso.",
                "Write below what you want done. The agent works on your computer and here you see what it does, step by step."
            ))
            .font(OCTheme.mono(12))
            .foregroundStyle(OCTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                helpLine(
                    "person.crop.circle",
                    app.t(
                        "El agente, el modelo y su nivel se eligen en la fila de encima del teclado.",
                        "The agent, the model and its level are chosen in the row above the keyboard."
                    )
                )
                helpLine(
                    "play.circle",
                    app.t(
                        "Al enviar, la barra de arriba dice qué está haciendo; «stop» lo detiene.",
                        "When you send, the bar above says what it is doing; “stop” stops it."
                    )
                )
                helpLine(
                    "lock",
                    app.t(
                        "Si pide permiso para ejecutar algo, la tarjeta del chat te deja aceptarlo.",
                        "If it asks permission to run something, the chat's card lets you accept it."
                    )
                )
                helpLine(
                    "doc.text",
                    app.t(
                        "Una «/» abre los comandos y «compactar» resume la conversación cuando se llena.",
                        "A “/” opens the commands, and “compact” sums up the conversation when it fills."
                    )
                )
            }

            Button(app.t("Cómo funciona la app", "How the app works")) {
                showHelp = true
            }
            .buttonStyle(OCGhostButtonStyle())
            .padding(.top, 2)
        }
        .padding(.vertical, 18)
    }

    /// One line of the empty state's help: a symbol, then what it explains.
    private func helpLine(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(OCTheme.textMuted)
                .frame(width: 14)

            Text(text)
                .font(OCTheme.mono(11))
                .foregroundStyle(OCTheme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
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

    /// The agent is waiting for an answer to a server form: the question is
    /// shown so the turn does not look stuck.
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

    // MARK: - Agent, model and power level

    /// Row over the composer with what can be chosen for the session: agent,
    /// model and, if the model allows it, its power level (`default`, `low`,
    /// `high`, `max`…), the context it carries and the commands button.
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
        // Un agente instalado con la app abierta aparece sin reiniciar: al
        // abrir el chat se vuelve a leer el catálogo (con tope de tiempo, no
        // se pide para cada pestaña).
        .task { await app.loadCatalog() }
    }

    @ViewBuilder
    private var agentMenu: some View {
        let visible = app.agents.filter(\.isVisible)
        let options = visible.filter(\.isSelectable)
        let subagents = visible.filter { !$0.isSelectable }

        Menu {
            if visible.isEmpty {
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

            if !subagents.isEmpty {
                Section(app.t("Subagentes", "Subagents")) {
                    ForEach(subagents) { agent in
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
                }
            }

            Section {
                Button {
                    Task { await app.loadCatalog(force: true) }
                } label: {
                    Label(
                        app.t("Actualizar agentes", "Reload agents"),
                        systemImage: "arrow.clockwise"
                    )
                }
            }
        } label: {
            configChip(
                symbol: "person.crop.circle",
                text: selectedAgent?.displayName ?? chat.agentID ?? app.t("agente", "agent")
            )
        }
        .disabled(visible.isEmpty)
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

    // MARK: - Context

    /// What the context occupies and what fits in it: the last turn's tokens
    /// and the limit the chosen model publishes.
    private var contextUsage: ChatContextUsage? {
        guard let used = chat.contextUsed else { return nil }
        return ChatContextUsage(used: used, limit: selectedModel?.contextLimit)
    }

    /// The context as a 2 pt rule under the title. It only appears when the
    /// server publishes the model's limit, because a bar with no total says
    /// nothing; it turns amber from 70 % and red from 90 %.
    @ViewBuilder
    private var contextRule: some View {
        if let usage = contextUsage, usage.limit != nil {
            ProgressView(value: min(1, max(0, usage.fraction ?? 0)))
                .progressViewStyle(.linear)
                .tint(contextTint)
                .frame(height: 2)
                .padding(.top, 1)
                .accessibilityLabel(app.t("Contexto de la conversación", "Conversation context"))
                .accessibilityValue(contextLabel)
        }
    }

    /// `24.3k/200k`: what is used and the total, from which the remainder is
    /// deduced.
    private var contextLabel: String {
        guard let usage = contextUsage else { return "—" }
        guard let limit = usage.limit else { return ChatContextUsage.short(usage.used) }
        return "\(ChatContextUsage.short(usage.used))/\(ChatContextUsage.short(limit))"
    }

    /// Tinted as it approaches the limit: amber from 70 %, red from 90 %.
    private var contextTint: Color {
        guard let percent = contextUsage?.percent else { return OCTheme.textSecondary }
        if percent >= 90 { return OCTheme.red }
        if percent >= 70 { return OCTheme.amber }
        return OCTheme.textSecondary
    }

    /// The context, with what is used and what is left, and the shortcut to
    /// compact.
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

    // MARK: - Slash commands

    /// What the user typed after the slash, while there is no space: it is
    /// what filters the command list.
    private var slashQuery: String? {
        let text = chat.draft
        guard text.hasPrefix("/") else { return nil }
        let body = text.dropFirst()
        guard !body.contains(where: { $0 == " " || $0 == "\n" }) else { return nil }
        return String(body)
    }

    private var slashMatches: [SlashCommand] {
        guard let query = slashQuery, !app.allCommands.isEmpty else { return [] }
        // The app's own commands (`/compact`, `/new`) go in the list next to
        // the ones the server publishes.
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

    /// Bar over the system keyboard, between the text field and the keyboard,
    /// with the keys iOS does not offer: ⌘, ⌃, ⌥, ⇧, esc, tab, ⌫, ⏎ and
    /// paste. The modifiers are armed and stay marked.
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
                        .frame(minWidth: 30, minHeight: 30)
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
            voiceNotice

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

                // Dictation: the prompt is asked out loud instead of typed,
                // and what is heard is written in the field above.
                Button(action: toggleVoice) {
                    Image(systemName: voice.isBusy ? "waveform" : "mic")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(voice.isBusy ? OCTheme.canvas : OCTheme.textSecondary)
                        .frame(width: 36, height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                                .fill(voice.isBusy ? OCTheme.accent : OCTheme.surfaceButton)
                        )
                        .contentShape(Rectangle())
                        .symbolEffect(.variableColor.iterative, isActive: voice.isListening)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    voice.isBusy
                        ? app.t("Terminar el dictado", "Stop dictation")
                        : app.t("Dictar el mensaje", "Dictate the message")
                )

                Button {
                    Task { await app.sendPrompt(sessionID: chat.sessionID) }
                } label: {
                    Image(systemName: sendSymbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(canSend ? OCTheme.canvas : OCTheme.textMuted)
                        .frame(width: 36, height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                                .fill(canSend ? OCTheme.textBright : OCTheme.surfaceButton)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
            }

            // The keys iOS does not offer, right between the text field and
            // the system keyboard.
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

    /// What dictation is hearing, and what it failed at. While it listens, the
    /// transcript is drawn as it arrives; when it ends, it is added to the
    /// composer, so nothing that was written by hand is lost.
    @ViewBuilder
    private var voiceNotice: some View {
        switch voice.state {
        case .starting, .listening:
            HStack(spacing: 8) {
                VoiceWaveform(level: voice.level)

                Text(
                    voice.transcript.isEmpty
                        ? app.t("Escuchando…", "Listening…")
                        : voice.transcript
                )
                .font(OCTheme.mono(11))
                .foregroundStyle(
                    voice.transcript.isEmpty ? OCTheme.textMuted : OCTheme.textPrimary
                )
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(app.t("Listo", "Done")) { finishVoice() }
                    .buttonStyle(OCGhostButtonStyle())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(OCTheme.surfaceRaised)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(OCTheme.accent)
                    .frame(height: 1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(app.t("Dictado", "Dictation"))

        case .unavailable(let message):
            HStack(spacing: 8) {
                Text(message)
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.amber)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    voice.dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(OCTheme.textMuted)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(app.t("Cerrar el aviso", "Dismiss the notice"))
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)

        case .idle:
            EmptyView()
        }
    }

    private func toggleVoice() {
        if voice.isBusy {
            finishVoice()
            return
        }

        Haptics.tap()
        voice.start()
    }

    /// Ends dictation and writes what was heard in the composer: it is added
    /// to what was already written, never in place of it.
    private func finishVoice() {
        let spoken = voice.stop()
        guard !spoken.isEmpty else { return }

        chat.draft = VoiceText.insert(spoken, into: chat.draft)
        Haptics.success()
    }

    /// A command runs on the server: the button announces it with `⏎`.
    private var sendSymbol: String {
        if chat.isSending { return "hourglass" }
        if app.matchCommand(in: chat.draft) != nil { return "return" }
        return "arrow.up"
    }

    private var canSend: Bool {
        !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !chat.isSending
    }

    /// The header says the turn's phase, not just "running": it matters
    /// whether the agent is reasoning, writing or waiting for a permission.
    private var statusLabel: String {
        if chat.activity.isActive {
            return chat.activity.title.lowercased()
        }

        switch chat.status {
        case .running:
            return app.t("en marcha", "running")
        case .awaitingPermission:
            return app.t("esperando permiso", "awaiting permission")
        case .failed:
            return app.t("error", "error")
        case .idle, .unknown:
            return app.t("listo", "ready")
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

/// A message of the thread. The user's prompt and the agent's answer are
/// separate blocks and always expanded; the agent's process (what it thinks
/// and what it runs) goes in blocks that fold on their own when done and can
/// be opened and closed by hand.
struct ChatMessageRow: View, Equatable {
    @EnvironmentObject private var app: AppModel
    let message: ChatMessage

    /// Only the message decides whether the row is drawn again. The thread is
    /// read again every 1.5 s and the stream publishes up to 20 times a second:
    /// without this, every row of a long conversation was rebuilt on each
    /// change, and the chat stopped answering.
    static func == (lhs: ChatMessageRow, rhs: ChatMessageRow) -> Bool {
        lhs.message == rhs.message
    }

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

    // MARK: - User prompt

    private var userRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("user")
                .font(OCTheme.mono(10, weight: .semibold))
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

    // MARK: - Agent: foldable process and fixed answer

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

    /// The answer is taken from the message's text and never from the steps,
    /// so the process does not slip into the answer block.
    private var answerText: String {
        message.blocks.isEmpty ? message.text : message.answer
    }

    // MARK: - Shell and system notices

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
                .font(OCTheme.mono(10))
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

/// A step of the agent: reasoning, tool or shell. It expands on its own while
/// it works and folds when it ends; from then on the tap rules.
struct ChatStepView: View, Equatable {
    @EnvironmentObject private var app: AppModel
    let block: ChatBlock

    /// A step is drawn again only when it changed: the whole process of a long
    /// turn is not rebuilt on every publish of the thread.
    static func == (lhs: ChatStepView, rhs: ChatStepView) -> Bool {
        lhs.block == rhs.block
    }

    /// What the user chose. `nil` follows the automatic rule: expanded while
    /// the step works or has failed, folded once it ended.
    @State private var toggled: Bool?
    /// The whole output, full screen.
    @State private var showsFullBody = false

    private var isExpanded: Bool { toggled ?? (block.isRunning || block.isFailed) }

    /// A long output is not drawn whole while it runs: the last lines are
    /// shown and the rest, in a sheet.
    private var isLong: Bool { block.body.count > 900 }

    private var visibleBody: String {
        isLong ? ToolPresentation.tail(block.body, lines: 12) : block.body
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if isExpanded, !block.body.isEmpty {
                // The body is not selected by hand: taps fold the block, and
                // its text is copied whole from the menu.
                Text(visibleBody)
                    .font(OCTheme.mono(12))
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
        // The whole block folds and unfolds: the header, the arrow and the
        // body itself, not only the arrow button.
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

    /// The step's whole output, uncut.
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
                .font(OCTheme.mono(10, weight: .semibold))
                .textCase(.uppercase)
                .tracking(1)
                .foregroundStyle(tint)
                .lineLimit(1)

            if !isExpanded, let preview {
                Text(preview)
                    .font(OCTheme.mono(11))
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

    /// First line of the step, to recognise it with the block folded. It is
    /// taken up to the first line break, without splitting the whole body: a
    /// tool's output can be megabytes and it was split on every frame.
    private var preview: String? {
        let end = block.body.firstIndex(of: "\n") ?? block.body.endIndex
        let text = String(block.body[..<end]).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}

/// The agent's answer. It goes apart from the process, always expanded and
/// with no folding control: it never stops being visible.
struct ChatAnswerBlock: View, Equatable {
    @EnvironmentObject private var app: AppModel
    let text: String
    /// The answer is already closed: its Markdown can be interpreted. While
    /// the agent writes, the text is drawn as is, and that is what changes.
    var isFinished: Bool = true

    /// The answer is drawn again only when its text changed.
    static func == (lhs: ChatAnswerBlock, rhs: ChatAnswerBlock) -> Bool {
        lhs.text == rhs.text && lhs.isFinished == rhs.isFinished
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(OCTheme.accent)
                .frame(width: 2)

            VStack(alignment: .leading, spacing: 6) {
                OCEyebrow(text: app.t("Respuesta", "Answer"))

                // La respuesta se enseña siempre como Markdown, igual que la
                // vista previa de un fichero: antes, mientras el agente
                // escribía, el texto salía tal cual y solo al acabar aparecía
                // con su formato.
                ChatAnswerMarkdown(text: text, isFinished: isFinished)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The answer interpreted as Markdown. It is analysed once per text: the
/// thread is polled every 1.5 s and cannot be re-split on every refresh.
private struct ChatAnswerMarkdown: View, Equatable {
    let text: String
    /// The answer is already closed: its Markdown is split at once, also if it
    /// has not just been written. While the agent writes, the text changes
    /// twenty times a second, so it is split a moment after the last change
    /// instead of for every piece.
    var isFinished: Bool = true

    @State private var blocks: [MarkdownBlock] = []
    /// The text the blocks were taken from, so the same answer is not split
    /// twice when the view comes back.
    @State private var parsed = ""
    /// The split that is waiting for the text to be still.
    @State private var parseTask: Task<Void, Never>?

    /// The answer is drawn again only when its text changed.
    static func == (lhs: ChatAnswerMarkdown, rhs: ChatAnswerMarkdown) -> Bool {
        lhs.text == rhs.text && lhs.isFinished == rhs.isFinished
    }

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
        .onChange(of: text, initial: true) { _, value in
            parse(value)
        }
        .onChange(of: isFinished) { _, _ in
            parse(text, immediately: true)
        }
        .onDisappear {
            parseTask?.cancel()
            parseTask = nil
        }
    }

    /// Splits the answer off the main thread. While the agent writes, the text
    /// changes twenty times a second: it is split once it has been still for a
    /// moment, and at once when the answer closes or it was already closed.
    /// Before, a very long answer was split in the middle of the frame and the
    /// app stopped answering until it finished.
    private func parse(_ value: String, immediately: Bool = false) {
        parseTask?.cancel()
        guard value != parsed else { return }

        let delay: UInt64 = immediately || isFinished ? 0 : 240_000_000
        parseTask = Task {
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }

            let parsedBlocks = await Task.detached(priority: .userInitiated) {
                MarkdownBlock.parse(value)
            }.value

            guard !Task.isCancelled else { return }
            parsed = value
            if blocks != parsedBlocks { blocks = parsedBlocks }
        }
    }
}

/// Row shown while the agent works: the loading symbol that says the thread is
/// still alive even if there is no step to show yet.
struct ChatWorkingRow: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.mini)
                .tint(OCTheme.amber)

            Text(app.t("El agente está trabajando…", "The agent is working…"))
                .font(OCTheme.mono(11))
                .foregroundStyle(OCTheme.textSecondary)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }
}

struct PermissionCard: View, Equatable {
    @EnvironmentObject private var app: AppModel
    let permission: PermissionRequest

    /// The card is drawn again only when the permission changed.
    static func == (lhs: PermissionCard, rhs: PermissionCard) -> Bool {
        lhs.permission == rhs.permission
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(OCTheme.amber)

                Text(app.t("Permiso", "Permission"))
                    .font(OCTheme.mono(10, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(1.3)
                    .foregroundStyle(OCTheme.amber)

                Spacer(minLength: 4)

                Text(permission.action)
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.textSecondary)
                    .lineLimit(1)
            }

            if !permission.resources.isEmpty {
                Text(permission.resources.joined(separator: " · "))
                    .font(OCTheme.mono(11))
                    .foregroundStyle(OCTheme.textSecondary)
                    .lineLimit(2)
            }

            if let message = permission.message, !message.isEmpty {
                Text(message)
                    .font(OCTheme.mono(12))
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

                Spacer(minLength: 0)

                Button(app.t("Rechazar", "Reject")) {
                    Task { await app.reply(permission: permission, reply: "reject") }
                }
                .buttonStyle(OCGhostButtonStyle())
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OCTheme.surfaceRaised)
        .overlay(alignment: .top) {
            // The amber edge says it needs an answer now. The card is a flat
            // panel with that single rule, not a rounded card with a coloured
            // left border.
            Rectangle()
                .fill(OCTheme.amber)
                .frame(height: 1)
        }
        .accessibilityElement(children: .contain)
    }
}
