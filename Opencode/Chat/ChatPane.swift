import SwiftUI
import UIKit

struct ChatPane: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var chat: ChatSessionModel

    var body: some View {
        VStack(spacing: 0) {
            header
            OCDivider()
            transcript

            if !chat.permissions.isEmpty {
                permissionsBar
            }

            composer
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
        .background(OCTheme.canvas)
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
            OCEyebrow(text: "Sesión vacía")
            Text("Escribe un mensaje para empezar a trabajar con el agente.")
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

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Escribe un mensaje…", text: $chat.draft, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .font(OCTheme.mono(13))
                    .foregroundStyle(OCTheme.textPrimary)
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
                    Image(systemName: chat.isSending ? "hourglass" : "arrow.up")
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

            if let error = chat.lastError {
                Text(error)
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.amber)
                    .lineLimit(3)
            }
        }
        .padding(10)
        .background(OCTheme.canvas)
        .overlay(alignment: .top) { OCDivider() }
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
                Label("Copiar", systemImage: "doc.on.doc")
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
            Text("Permiso · \(permission.action)")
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
                Button("Una vez") {
                    Task { await app.reply(permission: permission, reply: "once") }
                }
                .buttonStyle(OCPrimaryButtonStyle())

                Button("Siempre") {
                    Task { await app.reply(permission: permission, reply: "always") }
                }
                .buttonStyle(OCSecondaryButtonStyle())

                Button("Rechazar") {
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
