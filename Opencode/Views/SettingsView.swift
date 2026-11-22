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
            Form {
                Section("Servidor") {
                    TextField("http://192.168.1.10:4096", text: $draft.baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    TextField("Usuario", text: $draft.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SecureField("Contraseña (opcional)", text: $password)

                    Text("La contraseña se guarda en el Llavero del dispositivo, nunca en claro.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Carpeta por defecto") {
                    TextField("/Users/tu/Proyecto", text: $draft.defaultDirectory)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Text("Se usa para las sesiones nuevas y para abrir terminales. Vacía significa la carpeta del servidor.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Conexión") {
                    HStack {
                        Circle()
                            .fill(model.connection.tint)
                            .frame(width: 8, height: 8)
                        Text(model.connection.summary)
                            .font(.subheadline)
                            .lineLimit(2)
                        Spacer()
                        if let version = model.serverVersion {
                            Text("v\(version)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button(testing ? "Probando…" : "Probar conexión") {
                        Task { await testConnection() }
                    }
                    .disabled(testing)

                    if let testResult {
                        Text(testResult)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Atajos de teclado") {
                    shortcutRow("Nueva sesión", "⌘T")
                    shortcutRow("Nueva terminal", "⌘⇧T")
                    shortcutRow("Nuevo navegador", "⌘⇧B")
                    shortcutRow("Cerrar pestaña", "⌘W")
                    shortcutRow("Siguiente / anterior", "⌃⇥ / ⌃⇧⇥")
                    shortcutRow("Siguiente / anterior", "⌘⇧] / ⌘⇧[")
                    shortcutRow("Ir a la pestaña n", "⌘1…⌘9")
                    shortcutRow("Terminal: interrumpir", "⌃C")
                }

                Section("Comprobaciones internas") {
                    let passed = checks.filter(\.passed).count
                    Text("\(passed)/\(checks.count) correctas")
                        .font(.subheadline.weight(.semibold))

                    ForEach(checks) { check in
                        HStack {
                            Image(systemName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(check.passed ? .green : .red)
                            Text(check.name)
                                .font(.footnote)
                            Spacer()
                            if !check.detail.isEmpty {
                                Text(check.detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Button("Ejecutar de nuevo") {
                        checks = SelfCheck.run()
                    }
                }

                Section {
                    Button("Guardar y reconectar") {
                        let settings = draft
                        let secret = password
                        Task { await model.apply(settings: settings, password: secret) }
                        dismiss()
                    }
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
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
                .font(.subheadline)
            Spacer()
            Text(keys)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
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
