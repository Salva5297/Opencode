import SwiftUI
import UIKit

/// Sesiones que ya existen en el servidor: se abren en su pestaña, o se
/// enfoca la pestaña si ya estaba abierta.
struct SessionsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var sessions: [ServerSession] = []
    @State private var loading = false
    @State private var error: String?
    @State private var pendingDeletion: ServerSession?

    /// Selección múltiple para borrar varias sesiones de una vez.
    @State private var isSelecting = false
    @State private var selection: Set<String> = []
    @State private var confirmingSelectionDeletion = false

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

                        Spacer(minLength: 0)

                        if !sessions.isEmpty {
                            Button(isSelecting ? "Hecho" : "Seleccionar") {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    isSelecting.toggle()
                                    if !isSelecting { selection.removeAll() }
                                }
                            }
                            .buttonStyle(OCGhostButtonStyle())
                        }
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

                    if isSelecting {
                        selectionBar
                    } else if !sessions.isEmpty {
                        Text("Mantén pulsada una sesión para copiar su identificador, seleccionar varias o borrarla.")
                            .font(OCTheme.mono(9))
                            .foregroundStyle(OCTheme.textFaint)
                            .fixedSize(horizontal: false, vertical: true)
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

    /// Barra de la selección múltiple: cuántas hay marcadas y el borrado.
    private var selectionBar: some View {
        HStack(spacing: 8) {
            Text(selectionCountLabel)
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textSecondary)

            Spacer(minLength: 0)

            Button(selection.count == sessions.count ? "Ninguna" : "Todas") {
                selection = selection.count == sessions.count
                    ? []
                    : Set(sessions.map(\.id))
                Haptics.selection()
            }
            .buttonStyle(OCGhostButtonStyle())

            Button(selection.isEmpty ? "Borrar" : "Borrar (\(selection.count))") {
                confirmingSelectionDeletion = true
            }
            .buttonStyle(OCSecondaryButtonStyle())
            .disabled(selection.isEmpty)
        }
        .padding(.top, 4)
        .alert("¿Borrar \(selectionCountLabel)?", isPresented: $confirmingSelectionDeletion) {
            Button("Borrar", role: .destructive) {
                Task { await deleteSelection() }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se eliminan del servidor con sus sesiones hijas. No se puede deshacer.")
        }
    }

    private var selectionCountLabel: String {
        selection.count == 1 ? "1 sesión" : "\(selection.count) sesiones"
    }

    private func sessionRow(_ session: ServerSession) -> some View {
        Button {
            Haptics.tap()
            if isSelecting {
                toggleSelection(session.id)
            } else {
                model.openChat(session)
                dismiss()
            }
        } label: {
            HStack(spacing: 10) {
                if isSelecting {
                    Image(systemName: selection.contains(session.id) ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(selection.contains(session.id) ? OCTheme.accent : OCTheme.textFaint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(displayTitle(session))
                        .font(OCTheme.mono(13))
                        .foregroundStyle(OCTheme.textPrimary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    // El identificador a la vista: es lo que se copia para
                    // citar esta sesión desde el chat de otra.
                    Text(session.id)
                        .font(OCTheme.mono(9))
                        .foregroundStyle(OCTheme.textFaint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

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
            Button {
                UIPasteboard.general.string = session.id
                Haptics.tap()
            } label: {
                Label("Copiar identificador", systemImage: "doc.on.doc")
            }

            Button {
                Haptics.selection()
                withAnimation(.easeInOut(duration: 0.15)) { isSelecting = true }
                toggleSelection(session.id)
            } label: {
                Label("Seleccionar varias", systemImage: "checklist")
            }

            Button(role: .destructive) {
                Haptics.selection()
                pendingDeletion = session
            } label: {
                Label("Borrar sesión", systemImage: "trash")
            }
        }
    }

    private func toggleSelection(_ id: String) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    /// Borra en el servidor todas las sesiones marcadas, una detrás de otra.
    private func deleteSelection() async {
        let targets = sessions.filter { selection.contains($0.id) }
        guard !targets.isEmpty else { return }

        var failed: [String] = []

        for session in targets {
            if await model.deleteSession(session) {
                sessions.removeAll { $0.id == session.id }
                selection.remove(session.id)
            } else {
                failed.append(displayTitle(session))
            }
        }

        if failed.isEmpty {
            error = nil
            isSelecting = false
            Haptics.success()
        } else {
            error = "No se pudieron borrar: \(failed.joined(separator: ", "))."
            Haptics.error()
        }
    }

    /// Borra la sesión en el servidor y la quita de la lista.
    private func delete(_ session: ServerSession) async {
        let removed = await model.deleteSession(session)
        selection.remove(session.id)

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
