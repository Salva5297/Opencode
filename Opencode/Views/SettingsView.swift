import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    /// Inside the native tab there is no sheet to close.
    var embedded = false

    @State private var draft = ConnectionSettings()
    @State private var password = ""
    @State private var testing = false
    @State private var testResult: String?
    @State private var checks: [SelfCheckResult] = []
    @State private var showPair = false
    @State private var showQR = false
    @State private var saveMessage: String?
    @State private var showSaveAlert = false

    var body: some View {
        NavigationStack {
            ZStack {
                OCTheme.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(model.t("Servidores, conexión y comprobaciones internas.", "Servers, connection and internal checks."))
                            .font(OCTheme.mono(12))
                            .foregroundStyle(OCTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)

                        OCFormSection(title: model.t("Idioma", "Language")) {
                            Picker(model.t("Idioma", "Language"), selection: Binding(
                                get: { model.language },
                                set: { model.setLanguage($0) }
                            )) {
                                ForEach(AppLanguage.allCases) { language in
                                    Text(language.label).tag(language)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(OCTheme.textPrimary)

                            Text(model.t(
                                "La app cambia de idioma al momento.",
                                "The app switches language immediately."
                            ))
                            .font(OCTheme.mono(10))
                            .foregroundStyle(OCTheme.textMuted)
                        }

                        OCFormSection(title: model.t("Servidores", "Servers")) {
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
                                Button(model.t("Añadir con QR", "Add with QR")) { showPair = true }
                                    .buttonStyle(OCSecondaryButtonStyle())

                                if model.activeServerID != nil {
                                    Button(model.t("Compartir QR", "Share QR")) { showQR = true }
                                        .buttonStyle(OCGhostButtonStyle())
                                }
                            }

                            Text("Mantén pulsado un servidor para olvidarlo. Cada uno guarda su contraseña y sus pestañas.")
                                .font(OCTheme.mono(10))
                                .foregroundStyle(OCTheme.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        OCFormSection(title: model.activeServerID == nil
                            ? model.t("Nuevo servidor", "New server")
                            : model.t("Servidor activo", "Active server")) {
                            OCTextField(
                                placeholder: "http://192.168.1.10:4096",
                                text: $draft.baseURL,
                                keyboard: .URL
                            )

                            Text("También vale pegar el enlace de conexión https://…/auth/connect/<código>: se canjea y se guarda solo el servidor.")
                                .font(OCTheme.mono(10))
                                .foregroundStyle(OCTheme.textMuted)
                                .fixedSize(horizontal: false, vertical: true)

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

                        OCFormSection(title: model.t("Carpeta por defecto", "Default folder")) {
                            OCTextField(
                                placeholder: "/Users/tu/Proyecto",
                                text: $draft.defaultDirectory
                            )

                            Text("Se usa para sesiones nuevas y terminales. Vacía significa la carpeta del servidor.")
                                .font(OCTheme.mono(10))
                                .foregroundStyle(OCTheme.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        OCFormSection(title: model.t("Raíz del árbol de archivos", "File tree root")) {
                            OCTextField(
                                placeholder: "/Users/tu/Proyecto",
                                text: $draft.filesDirectory
                            )

                            HStack(spacing: 8) {
                                Button(model.t("Actualizar path", "Update path")) {
                                    applyFilesRoot()
                                }
                                .buttonStyle(OCSecondaryButtonStyle())

                                if draft.filesDirectory != model.settings.filesDirectory {
                                    Text("sin aplicar")
                                        .font(OCTheme.mono(9))
                                        .foregroundStyle(OCTheme.amber)
                                }
                            }

                            Text("Carpeta donde se abre la sección Archivos; el árbol no sube por encima de ella. Vacía o / enseña todo el sistema del servidor.")
                                .font(OCTheme.mono(10))
                                .foregroundStyle(OCTheme.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        OCFormSection(title: model.t("Conexión", "Connection")) {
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

                            TailscaleStatusRow()

                            Button(testing ? model.t("Probando…", "Testing…") : model.t("Probar conexión", "Test connection")) {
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

                        OCFormSection(title: model.t("Permisos del agente", "Agent permissions")) {
                            Toggle(isOn: Binding(
                                get: { model.notifiesPermissions },
                                set: { model.setNotifiesPermissions($0) }
                            )) {
                                Text(model.t("Avisar con notificaciones", "Notify with notifications"))
                                    .font(OCTheme.mono(11))
                                    .foregroundStyle(OCTheme.textPrimary)
                            }
                            .tint(OCTheme.accent)

                            Text(model.t(
                                "Cuando el agente pide permiso con la app en segundo plano o cerrada, llega una notificación con «Una vez», «Siempre» y «Rechazar»: la respuesta se envía sin abrir la app, y al abrirla el permiso sigue en la tarjeta del chat.",
                                "When the agent asks for permission with the app in the background or closed, a notification arrives with “Once”, “Always” and “Reject”: the answer is sent without opening the app, and opening it leaves the permission in the chat card."
                            ))
                                .font(OCTheme.mono(10))
                                .foregroundStyle(OCTheme.textMuted)
                                .fixedSize(horizontal: false, vertical: true)

                            Text(model.t(
                                "Con la app cerrada del todo, iOS decide cuándo la despierta para mirar el servidor: la notificación puede tardar unos minutos. Lo que llega mientras la app corre se avisa al instante.",
                                "With the app fully closed, iOS decides when to wake it to look at the server: the notification may take a few minutes. What arrives while the app runs is announced at once."
                            ))
                                .font(OCTheme.mono(10))
                                .foregroundStyle(OCTheme.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        OCFormSection(title: model.t("Configuración de OpenCode", "OpenCode configuration")) {
                            if let address = model.serverWebUIAddress {
                                Text(address)
                                    .font(OCTheme.mono(10))
                                    .foregroundStyle(OCTheme.textSecondary)
                                    .lineLimit(2)
                                    .textSelection(.enabled)
                            } else {
                                Text("Añade un servidor para abrir su configuración.")
                                    .font(OCTheme.mono(10))
                                    .foregroundStyle(OCTheme.textMuted)
                            }

                            Button("Abrir la web del servidor") {
                                model.openServerWebUI()
                                dismiss()
                            }
                            .buttonStyle(OCSecondaryButtonStyle())
                            .disabled(model.activeServerID == nil)

                            Text("Abre en una pestaña de navegador la web de OpenCode, donde están sus ajustes y modelos. Si usas tailscale serve, se abre por su dirección HTTPS.")
                                .font(OCTheme.mono(10))
                                .foregroundStyle(OCTheme.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        OCFormSection(title: model.t("Atajos", "Shortcuts")) {
                            shortcutRow("Nueva sesión", "⌘T")
                            shortcutRow("Nueva terminal", "⌘⇧T")
                            shortcutRow("Nuevo navegador", "⌘⇧B")
                            shortcutRow("Cerrar pestaña", "⌘W")
                            shortcutRow("Cambiar de pestaña", "⌃⇥ / ⌃⇧⇥")
                            shortcutRow("Cambiar de pestaña", "⌘⇧] / ⌘⇧[")
                            shortcutRow("Ir a la pestaña n", "⌘1…⌘9")
                            shortcutRow("Terminal: interrumpir", "⌃C")
                        }

                        OCFormSection(title: model.t("Comprobaciones internas", "Internal checks")) {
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

                            Button(model.t("Ejecutar de nuevo", "Run again")) {
                                checks = SelfCheck.run()
                            }
                            .buttonStyle(OCGhostButtonStyle())
                        }

                        HStack(spacing: 8) {
                            if !embedded {
                                Button(model.t("Cerrar", "Close")) { dismiss() }
                                    .buttonStyle(OCGhostButtonStyle())
                            }

                            Spacer()

                            Button(model.t("Guardar y reconectar", "Save and reconnect")) {
                                save()
                            }
                            .buttonStyle(OCPrimaryButtonStyle())
                            .disabled(!canSave)
                        }

                        Spacer(minLength: 24)
                    }
                    .padding(18)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(model.t("Ajustes", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(embedded ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        save()
                    } label: {
                        Label(model.t("Guardar", "Save"), systemImage: "checkmark")
                    }
                    .disabled(!canSave)
                }
            }
            .toolbarBackground(OCTheme.canvas, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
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
            .alert("Ajustes", isPresented: $showSaveAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveMessage ?? "")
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

    private var canSave: Bool {
        !draft.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() {
        guard canSave else { return }
        let settings = draft
        let secret = password
        Task {
            await model.apply(settings: settings, password: secret)

            let ok: Bool
            if case .connected = model.connection {
                ok = true
            } else {
                ok = false
            }

            saveMessage = ok
                ? "Configuración guardada y aplicada."
                : "Configuración guardada, pero no se pudo conectar: \(model.connection.summary)"
            showSaveAlert = true
        }
        if !embedded {
            dismiss()
        }
    }

    /// Applies only the tree's root, without reconnecting the session.
    private func applyFilesRoot() {
        model.setFilesRoot(draft.filesDirectory)
        saveMessage = "Raíz del árbol de archivos actualizada."
        showSaveAlert = true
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
