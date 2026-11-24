import SwiftUI

/// Sesiones que ya existen en el servidor: se abren en su pestaña, o se
/// enfoca la pestaña si ya estaba abierta.
struct SessionsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var sessions: [ServerSession] = []
    @State private var loading = false
    @State private var error: String?
    @State private var pendingDeletion: ServerSession?

    var body: some View {
        NavigationStack {
            ZStack {
                OCTheme.canvas.ignoresSafeArea()

                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            OCEyebrow(text: "Servidor")
                            Text("Sesiones")
                                .font(OCTheme.mono(20))
                                .foregroundStyle(OCTheme.textBright)
                        }

                        Spacer()

                        Button("Cerrar") { dismiss() }
                            .buttonStyle(OCGhostButtonStyle())
                    }

                    HStack(spacing: 8) {
                        Button("Nueva sesión") {
                            Task {
                                await model.newChat()
                                dismiss()
                            }
                        }
                        .buttonStyle(OCPrimaryButtonStyle())

                        Button(loading ? "Cargando…" : "Actualizar") {
                            Task { await load() }
                        }
                        .buttonStyle(OCSecondaryButtonStyle())
                        .disabled(loading)
                    }

                    if let error {
                        Text(error)
                            .font(OCTheme.mono(11))
                            .foregroundStyle(OCTheme.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if sessions.isEmpty && !loading && error == nil {
                        Text("El servidor no tiene sesiones todavía.")
                            .font(OCTheme.mono(12))
                            .foregroundStyle(OCTheme.textSecondary)
                    }

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(sessions, id: \.id) { session in
                                sessionRow(session)
                                OCDivider()
                            }
                        }
                    }

                    if !sessions.isEmpty {
                        Text("Mantén pulsada una sesión para borrarla.")
                            .font(OCTheme.mono(9))
                            .foregroundStyle(OCTheme.textFaint)
                    }
                }
                .padding(18)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .task {
                await load()
            }
            .alert(
                "¿Borrar la sesión?",
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                ),
                presenting: pendingDeletion
            ) { session in
                Button("Borrar", role: .destructive) {
                    Task { await delete(session) }
                }
                Button("Cancelar", role: .cancel) {
                    pendingDeletion = nil
                }
            } message: { session in
                Text("Se elimina «\(displayTitle(session))» del servidor junto con sus sesiones hijas. No se puede deshacer.")
            }
        }
    }

    private func sessionRow(_ session: ServerSession) -> some View {
        Button {
            Haptics.tap()
            model.openChat(session)
            dismiss()
        } label: {
            HStack(spacing: 10) {
                Text(displayTitle(session))
                    .font(OCTheme.mono(13))
                    .foregroundStyle(OCTheme.textPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if session.updated > 0 {
                    Text(Date(timeIntervalSince1970: session.updated / 1000), style: .relative)
                        .font(OCTheme.mono(9))
                        .foregroundStyle(OCTheme.textMuted)
                }
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                Haptics.selection()
                pendingDeletion = session
            } label: {
                Label("Borrar sesión", systemImage: "trash")
            }
        }
    }

    /// Borra la sesión en el servidor y la quita de la lista.
    private func delete(_ session: ServerSession) async {
        let removed = await model.deleteSession(session)

        if removed {
            sessions.removeAll { $0.id == session.id }
            error = nil
            Haptics.success()
        } else {
            error = model.lastError ?? "No se pudo borrar la sesión."
            Haptics.error()
        }

        pendingDeletion = nil
    }

    private func displayTitle(_ session: ServerSession) -> String {
        let title = session.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? "Sesión sin título" : title
    }

    private func load() async {
        guard let client = model.client else {
            error = "Añade un servidor para ver sus sesiones."
            return
        }

        loading = true
        error = nil

        do {
            let values = try await client.sessions()
            // Las sesiones que la app usa solo para alojar sus terminales no
            // son chats y no se ofrecen aquí.
            sessions = values
                .filter { !$0.isTerminalHost }
                .sorted { $0.updated > $1.updated }
        } catch {
            self.error = error.localizedDescription
        }

        loading = false
    }
}
