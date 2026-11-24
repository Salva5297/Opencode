import SwiftUI

/// Sección del servidor: conexión, servidores guardados y accesos rápidos.
/// Vive en la pestaña nativa, así que en el iPhone Duo el sistema la coloca en
/// el rail lateral junto a las demás.
struct ServerPane: View {
    @EnvironmentObject private var model: AppModel

    var onPair: () -> Void
    var onSettings: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                OCTheme.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Conexión, servidores guardados y accesos rápidos.")
                            .font(OCTheme.mono(12))
                            .foregroundStyle(OCTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)

                        connectionSection
                        serversSection
                        actionsSection
                        TailscaleStatusRow()
                    }
                    .padding(18)
                }
            }
            .navigationTitle("Servidor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onPair()
                    } label: {
                        Label("Añadir servidor", systemImage: "qrcode.viewfinder")
                    }
                }
            }
            .toolbarBackground(OCTheme.canvas, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }

    private var connectionSection: some View {
        OCFormSection(title: "Conexión") {
            HStack(spacing: 6) {
                OCStatusDot(color: model.connection.tint, size: 4)

                Text(model.connection.summary)
                    .font(OCTheme.mono(11))
                    .foregroundStyle(OCTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer()

                if let version = model.serverVersion {
                    Text("v\(version)")
                        .font(OCTheme.mono(9))
                        .foregroundStyle(OCTheme.textMuted)
                }
            }

            if let address = model.settings.normalizedBaseURL?.absoluteString {
                Text(address)
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.textSecondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }

            Button("Reconectar") {
                Task { await model.connect() }
            }
            .buttonStyle(OCSecondaryButtonStyle())
            .disabled(model.activeServerID == nil)

            Button("Abrir la configuración de OpenCode") {
                model.openServerWebUI()
            }
            .buttonStyle(OCSecondaryButtonStyle())
            .disabled(model.activeServerID == nil)
        }
    }

    private var serversSection: some View {
        OCFormSection(title: "Servidores") {
            if model.servers.isEmpty {
                Text("Todavía no hay ningún servidor. Usa el enlace de conexión o el QR.")
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(model.servers) { server in
                    serverRow(server)
                }
            }

            Button("Añadir servidor con QR") {
                onPair()
            }
            .buttonStyle(OCSecondaryButtonStyle())

            Text("Mantén pulsado un servidor para olvidarlo. Cada uno guarda su sesión y sus pestañas.")
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actionsSection: some View {
        OCFormSection(title: "Acciones") {
            Button("Ajustes de la app") {
                onSettings()
            }
            .buttonStyle(OCSecondaryButtonStyle())

            if let error = model.lastError {
                Text(error)
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func serverRow(_ server: ServerBookmark) -> some View {
        let active = server.id == model.activeServerID

        return Button {
            guard !active else { return }
            Haptics.selection()
            Task { await model.switchServer(to: server.id) }
        } label: {
            HStack(spacing: 10) {
                OCStatusDot(
                    color: active ? model.connection.tint : OCTheme.textFaint,
                    size: 5
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(server.displayName)
                        .font(OCTheme.mono(12, weight: active ? .medium : .regular))
                        .foregroundStyle(active ? OCTheme.textBright : OCTheme.textSecondary)
                        .lineLimit(1)

                    Text(server.baseURL)
                        .font(OCTheme.mono(9))
                        .foregroundStyle(OCTheme.textMuted)
                        .lineLimit(1)
                }

                Spacer()

                if active {
                    Text("activo")
                        .font(OCTheme.mono(9, weight: .semibold))
                        .textCase(.uppercase)
                        .tracking(1)
                        .foregroundStyle(OCTheme.textMuted)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Olvidar servidor", role: .destructive) {
                Task { await model.removeServer(server.id) }
            }
        }
    }
}
