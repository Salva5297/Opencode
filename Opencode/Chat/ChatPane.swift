import SwiftUI

struct ChatPane: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var chat: ChatSessionModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            transcript

            if !chat.permissions.isEmpty {
                permissionsBar
            }

            composer
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            Text(chat.title)
                .font(.headline)
                .lineLimit(1)

            Text(chat.status.label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if chat.status.isRunning {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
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
                .padding(12)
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
            Text("Sesión vacía")
                .font(.headline)
            Text("Escribe un mensaje para empezar a trabajar con el agente.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 24)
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
        .background(.bar)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Escribe un mensaje…", text: $chat.draft, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color(uiColor: .secondarySystemBackground))
                    )

                if chat.status.isRunning {
                    Button {
                        Task { await app.interrupt(sessionID: chat.sessionID) }
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    Task { await app.sendPrompt(sessionID: chat.sessionID) }
                } label: {
                    Image(systemName: chat.isSending ? "hourglass" : "arrow.up.circle.fill")
                        .font(.title2)
                }
                .buttonStyle(.plain)
                .disabled(
                    chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chat.isSending
                )
            }

            if let error = chat.lastError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(3)
            }
        }
        .padding(10)
        .background(.bar)
    }

    private var statusColor: Color {
        switch chat.status {
        case .running:
            return .orange
        case .awaitingPermission:
            return .purple
        case .idle:
            return .green
        case .failed:
            return .red
        case .unknown:
            return .secondary
        }
    }
}

struct ChatMessageRow: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            if message.role == .user {
                Spacer(minLength: 40)
            }

            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
                Text(message.text)
                    .font(message.role == .tool ? .caption.monospaced() : .body)
                    .foregroundStyle(message.role == .user ? Color.white : Color.primary)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(background)
                    )
                    .textSelection(.enabled)

                if let timestamp = message.timestamp {
                    Text(timestamp, style: .time)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if message.role != .user {
                Spacer(minLength: 40)
            }
        }
    }

    private var background: Color {
        switch message.role {
        case .user:
            return .accentColor
        case .assistant:
            return Color(uiColor: .secondarySystemBackground)
        case .tool:
            return Color(uiColor: .tertiarySystemBackground)
        case .system:
            return Color(uiColor: .secondarySystemBackground).opacity(0.6)
        }
    }
}

struct PermissionCard: View {
    @EnvironmentObject private var app: AppModel
    let permission: PermissionRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield")
                Text("Permiso: \(permission.action)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
            }

            if !permission.resources.isEmpty {
                Text(permission.resources.joined(separator: ", "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if let message = permission.message, !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .lineLimit(2)
            }

            HStack(spacing: 8) {
                Button("Permitir una vez") {
                    Task { await app.reply(permission: permission, reply: "once") }
                }
                .buttonStyle(.borderedProminent)

                Button("Siempre") {
                    Task { await app.reply(permission: permission, reply: "always") }
                }
                .buttonStyle(.bordered)

                Button("Rechazar", role: .destructive) {
                    Task { await app.reply(permission: permission, reply: "reject") }
                }
                .buttonStyle(.bordered)
            }
            .font(.caption)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.purple.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.purple.opacity(0.35), lineWidth: 1)
        )
    }
}
