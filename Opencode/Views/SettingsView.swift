import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var draft = ConnectionSettings()
    @State private var password = ""
    @State private var testing = false
    @State private var testResult: String?
    @State private var checks: [SelfCheckResult] = []
    @State private var showPair = false
    @State private var showQR = false

    var body: some View {
        NavigationStack {
            ZStack {
                OCTheme.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Ajustes")
                            .font(OCTheme.mono(22))
                            .foregroundStyle(OCTheme.textBright)

                        Text("Servidores, conexión y comprobaciones internas.")
                            .font(OCTheme.mono(12))
                            .foregroundStyle(OCTheme.textSecondary)

                        OCFormSection(title: "Servidores") {
                            if model.servers.isEmpty {
                                Text("Todavía no hay ningún servidor. Escanea el QR de tu OpenCode para añadirlo.")
                                    .font(OCTheme.mono(10))
                                    .foregroundStyle(OCTheme.textMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                ForEach(model.servers) { server in
                                    serverRow(server)
                                }
                            }

                            HStack(spacing: 8) {
                                Button("Añadir con QR") { showPair = true }
                                    .buttonStyle(OCSecondaryButtonStyle())

                                if model.activeServerID != nil {
                                    Button("Compartir QR") { showQR = true }
                                        .buttonStyle(OCGhostButtonStyle())
                                }
                            }

                            Text("Mantén pulsado un servidor para olvidarlo. Cada uno guarda su contraseña y sus pestañas.")
                                .font(OCTheme.mono(10))
                                .foregroundStyle(OCTheme.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        OCFormSection(title: model.activeServerID == nil ? "Nuevo servidor" : "Servidor activo") {
                            OCTextField(
                                placeholder: "http://192.168.1.10:4096",
                                text: $draft.baseURL,
                                keyboard: .URL
                            )

                            OCTextField(placeholder: "Usuario", text: $draft.username)

                            OCTextField(
                                placeholder: "Contraseña (opcional)",
                                text: $password,
                                secure: true
                            )

                            Text("La contraseña se guarda en el Llavero, nunca en claro, y solo para este servidor.")
                                .font(OCTheme.mono(10))
                                .foregroundStyle(OCTheme.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        OCFormSection(title: "Carpeta por defecto") {
                            OCTextField(
                                placeholder: "/Users/tu/Proyecto",
                                text: $draft.defaultDirectory
                            )

                            Text("Se usa para sesiones nuevas y terminales. Vacía significa la carpeta del servidor.")
                                .font(OCTheme.mono(10))
                                .foregroundStyle(OCTheme.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        OCFormSection(title: "Conexión") {
                            HStack(spacing: 6) {
                                OCStatusDot(color: model.connection.tint, size: 4)
                                Text(model.connection.summary)
                                    .font(OCTheme.mono(11))
                                    .foregroundStyle(OCTheme.textPrimary)
                                    .lineLimit(2)
                                Spacer()
                                if let version = model.serverVersion {
                                    Text("v\(version)")
                                        .font(OCTheme.mono(9))
                                        .foregroundStyle(OCTheme.textMuted)
                                }
                            }

                            Button(testing ? "Probando…" : "Probar conexión") {
                                Task { await testConnection() }
                            }
                            .buttonStyle(OCSecondaryButtonStyle())
                            .disabled(testing)

                            if let testResult {
                                Text(testResult)
                                    .font(OCTheme.mono(10))
                                    .foregroundStyle(OCTheme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        OCFormSection(title: "Atajos") {
                            shortcutRow("Nueva sesión", "⌘T")
                            shortcutRow("Nueva terminal", "⌘⇧T")
                            shortcutRow("Nuevo navegador", "⌘⇧B")
                            shortcutRow("Cerrar pestaña", "⌘W")
                            shortcutRow("Cambiar de pestaña", "⌃⇥ / ⌃⇧⇥")
                            shortcutRow("Cambiar de pestaña", "⌘⇧] / ⌘⇧[")
                            shortcutRow("Ir a la pestaña n", "⌘1…⌘9")
                            shortcutRow("Terminal: interrumpir", "⌃C")
                        }

                        OCFormSection(title: "Comprobaciones internas") {
                            let passed = checks.filter(\.passed).count
                            Text("\(passed)/\(checks.count) correctas")
                                .font(OCTheme.mono(11, weight: .medium))
                                .foregroundStyle(OCTheme.textPrimary)

                            ForEach(checks) { check in
                                HStack(spacing: 6) {
                                    Image(systemName: check.passed ? "checkmark" : "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(check.passed ? OCTheme.green : OCTheme.red)

                                    Text(check.name)
                                        .font(OCTheme.mono(10))
                                        .foregroundStyle(OCTheme.textSecondary)

                                    Spacer()

                                    Text(check.passed ? "ok" : check.detail)
                                        .font(OCTheme.mono(9))
                                        .foregroundStyle(OCTheme.textFaint)
                                }
                            }

                            Button("Ejecutar de nuevo") {
                                checks = SelfCheck.run()
                            }
                            .buttonStyle(OCGhostButtonStyle())
                        }

                        HStack(spacing: 8) {
                            Button("Cerrar") { dismiss() }
                                .buttonStyle(OCGhostButtonStyle())

                            Spacer()

                            Button("Guardar y reconectar") {
                                let settings = draft
                                let secret = password
                                Task { await model.apply(settings: settings, password: secret) }
                                dismiss()
                            }
                            .buttonStyle(OCPrimaryButtonStyle())
                            .disabled(draft.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        Spacer(minLength: 24)
                    }
                    .padding(18)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                syncDraft()
                checks = SelfCheck.run()
            }
            .onChange(of: model.activeServerID) { _, _ in
                syncDraft()
            }
            .sheet(isPresented: $showPair) {
                PairServerSheet()
            }
            .sheet(isPresented: $showQR) {
                ServerQRSheet()
            }
        }
    }

    private func syncDraft() {
        if model.activeServerID == nil {
            draft = ConnectionSettings(baseURL: "")
            password = ""
        } else {
            draft = model.settings
            password = model.password
        }
        testResult = nil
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

    private func shortcutRow(_ title: String, _ keys: String) -> some View {
        HStack {
            Text(title)
                .font(OCTheme.mono(11))
                .foregroundStyle(OCTheme.textSecondary)
            Spacer()
            Text(keys)
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textMuted)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: OCTheme.radiusChip, style: .continuous)
                        .fill(OCTheme.chip)
                )
        }
    }

    private func testConnection() async {
        testing = true
        testResult = nil

        guard let client = OpenCodeClient(settings: draft, password: password) else {
            testResult = "La URL no es válida."
            testing = false
            return
        }

        do {
            let info = try await client.serverInfo()
            let version = info["version"]?.stringValue ?? "?"
            testResult = "Correcto. Servidor v\(version)."
            Haptics.success()
        } catch {
            testResult = error.localizedDescription
            Haptics.error()
        }

        testing = false
    }
}
