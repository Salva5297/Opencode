import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var draft = ConnectionSettings()
    @State private var password = ""
    @State private var testing = false
    @State private var testResult: String?
    @State private var checks: [SelfCheckResult] = []

    var body: some View {
        NavigationStack {
            ZStack {
                OCTheme.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Ajustes")
                            .font(OCTheme.mono(22))
                            .foregroundStyle(OCTheme.textBright)

                        Text("Conexión, credenciales y comprobaciones internas.")
                            .font(OCTheme.mono(12))
                            .foregroundStyle(OCTheme.textSecondary)

                        OCFormSection(title: "Servidor") {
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

                            Text("La contraseña se guarda en el Llavero, nunca en claro.")
                                .font(OCTheme.mono(10))
                                .foregroundStyle(OCTheme.textMuted)
                        }

                        OCFormSection(title: "Carpeta por defecto") {
                            OCTextField(
                                placeholder: "/Users/tu/Proyecto",
                                text: $draft.defaultDirectory
                            )

                            Text("Se usa para sesiones nuevas y terminales. Vacía significa la carpeta del servidor.")
                                .font(OCTheme.mono(10))
                                .foregroundStyle(OCTheme.textMuted)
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
                        }

                        Spacer(minLength: 24)
                    }
                    .padding(18)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                draft = model.settings
                password = model.password
                checks = SelfCheck.run()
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
        } catch {
            testResult = error.localizedDescription
        }

        testing = false
    }
}
