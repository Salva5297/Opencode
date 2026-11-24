import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

/// Añade un servidor de OpenCode: apuntando la cámara a su QR, pegando el
/// enlace, leyendo una foto o escribiendo los datos. Antes de guardar muestra
/// lo que ha entendido para que el usuario lo confirme.
struct PairServerSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @StateObject private var scanner = QRScanner()

    @State private var mode: PairMode = .scan
    @State private var pairing: ServerPairing?
    @State private var message: String?
    @State private var cameraDenied = false
    @State private var connecting = false
    @State private var photoItem: PhotosPickerItem?

    @State private var manualURL = ""
    @State private var manualUser = "opencode"
    @State private var manualPassword = ""
    @State private var manualDirectory = ""

    private enum PairMode: String, CaseIterable, Identifiable {
        case scan
        case manual

        var id: String { rawValue }

        var label: String {
            switch self {
            case .scan:
                return "Escanear"
            case .manual:
                return "Manual"
            }
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                OCTheme.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        OCEyebrow(text: "Añadir servidor")

                        Text("Conecta con tu OpenCode")
                            .font(OCTheme.mono(20))
                            .foregroundStyle(OCTheme.textBright)

                        Text("Escanea el código QR de tu ordenador, pega su enlace o escribe los datos del servidor.")
                            .font(OCTheme.mono(12))
                            .foregroundStyle(OCTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)

                        if let pairing {
                            confirmation(pairing)
                        } else {
                            modePicker

                            if mode == .scan {
                                scannerArea
                            } else {
                                manualForm
                            }
                        }

                        if let message {
                            Text(message)
                                .font(OCTheme.mono(11))
                                .foregroundStyle(OCTheme.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack {
                            Button("Cerrar") { dismiss() }
                                .buttonStyle(OCGhostButtonStyle())
                            Spacer()
                        }

                        Spacer(minLength: 24)
                    }
                    .padding(18)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .task(id: mode) {
                if mode == .scan, pairing == nil {
                    await startCamera()
                } else {
                    scanner.stop()
                }
            }
            .onAppear {
                scanner.onCode = { code in
                    handle(code)
                }
            }
            .onChange(of: photoItem) { _, newItem in
                if let newItem {
                    Task { await readPhoto(newItem) }
                }
            }
            .onDisappear {
                scanner.stop()
            }
        }
    }

    // MARK: - Partes de la hoja

    private var modePicker: some View {
        Picker("Modo", selection: $mode) {
            ForEach(PairMode.allCases) { option in
                Text(option.label).tag(option)
            }
        }
        .pickerStyle(.segmented)
    }

    private var scannerArea: some View {
        VStack(spacing: 12) {
            ZStack {
                if scanner.isRunning {
                    QRCameraPreview(session: scanner.session)
                } else {
                    OCTheme.surface
                }

                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(OCTheme.textBright.opacity(0.7), lineWidth: 1.5)
                    .frame(width: 220, height: 220)

                if cameraDenied {
                    notice("Permite el acceso a la cámara en Ajustes del iPhone para escanear el QR. También puedes pegar el enlace o usar una foto.")
                } else if let failure = scanner.failure {
                    notice(failure)
                }
            }
            .frame(height: 330)
            .clipShape(RoundedRectangle(cornerRadius: OCTheme.radiusPanel, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: OCTheme.radiusPanel, style: .continuous)
                    .stroke(OCTheme.border, lineWidth: 1)
            )

            HStack(spacing: 8) {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Text("Desde foto")
                        .font(OCTheme.mono(12, weight: .medium))
                        .foregroundStyle(OCTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                                .fill(OCTheme.surfaceButton)
                        )
                }
                .buttonStyle(.plain)

                Button("Pegar enlace") {
                    pasteFromClipboard()
                }
                .buttonStyle(OCSecondaryButtonStyle())

                if scanner.torchAvailable {
                    Button {
                        scanner.toggleTorch()
                    } label: {
                        Image(systemName: scanner.isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                    }
                    .buttonStyle(OCGhostButtonStyle())
                }
            }

            Text("Vale el enlace de conexión https://…/auth/connect/… con su código: dura cinco minutos y es de un solo uso, así que pégalo aquí sin abrirlo antes en el navegador. También el enlace opencode://pair… del ordenador o el QR de una captura.")
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var manualForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            OCFormSection(title: "Servidor") {
                OCTextField(
                    placeholder: "https://…/auth/connect/… o http://192.168.1.10:4096",
                    text: $manualURL,
                    keyboard: .URL
                )

                OCTextField(placeholder: "Usuario", text: $manualUser)

                OCTextField(
                    placeholder: "Contraseña (opcional)",
                    text: $manualPassword,
                    secure: true
                )

                OCTextField(placeholder: "Carpeta por defecto (opcional)", text: $manualDirectory)

                Text("También puedes pegar aquí el enlace de conexión completo, con su código, sin abrirlo antes en el navegador.")
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button("Revisar servidor") {
                reviewManual()
            }
            .buttonStyle(OCPrimaryButtonStyle(fullWidth: true))
        }
    }

    private func confirmation(_ server: ServerPairing) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            OCEyebrow(text: "Servidor encontrado")

            Text(server.displayName)
                .font(OCTheme.mono(16, weight: .medium))
                .foregroundStyle(OCTheme.textBright)

            Text(server.baseURL)
                .font(OCTheme.mono(11))
                .foregroundStyle(OCTheme.textSecondary)
                .textSelection(.enabled)

            OCDivider()

            detailRow("Usuario", server.username)
            detailRow("Contraseña", server.hasPassword ? "Incluida" : "No necesaria")
            detailRow("Código", server.hasConnectCode ? "Incluido (5 min)" : "No")
            detailRow("Carpeta", server.directory.isEmpty ? "La del servidor" : server.directory)

            HStack(spacing: 8) {
                Button("Cambiar") {
                    reset()
                }
                .buttonStyle(OCGhostButtonStyle())
                .disabled(connecting)

                Spacer()

                Button(connecting ? "Conectando…" : "Añadir y conectar") {
                    Task { await connect(server) }
                }
                .buttonStyle(OCPrimaryButtonStyle())
                .disabled(connecting)
            }
            .padding(.top, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: OCTheme.radiusPanel, style: .continuous)
                .fill(OCTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OCTheme.radiusPanel, style: .continuous)
                .stroke(OCTheme.border, lineWidth: 1)
        )
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textMuted)
            Spacer()
            Text(value)
                .font(OCTheme.mono(11))
                .foregroundStyle(OCTheme.textPrimary)
                .lineLimit(1)
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(OCTheme.mono(11))
            .foregroundStyle(OCTheme.amber)
            .multilineTextAlignment(.center)
            .padding(18)
    }

    // MARK: - Acciones

    private func startCamera() async {
        var allowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized

        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            allowed = await AVCaptureDevice.requestAccess(for: .video)
        }

        cameraDenied = !allowed
        if allowed {
            scanner.start()
        }
    }

    private func handle(_ code: String) {
        guard pairing == nil else { return }

        guard let found = ServerPairing.parse(code) else {
            Haptics.warning()
            message = "Ese enlace no sirve para conectar. Copia el enlace entero, con el código que va después de /auth/connect/, o genera otro con make v2-pair."
            return
        }

        Haptics.success()
        scanner.stop()
        message = nil
        pairing = found
    }

    private func readPhoto(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }

        guard let data = try? await item.loadTransferable(type: Data.self) else {
            message = "No se pudo leer la foto."
            return
        }

        guard let code = QRPhotoDecoder.decode(data) else {
            Haptics.warning()
            message = "No he encontrado ningún QR en esa foto."
            return
        }

        handle(code)
    }

    private func pasteFromClipboard() {
        let text = UIPasteboard.general.string ?? ""

        guard let found = ServerPairing.parse(text) else {
            Haptics.warning()
            message = "El portapapeles no tiene un enlace de OpenCode."
            return
        }

        Haptics.success()
        scanner.stop()
        message = nil
        pairing = found
    }

    private func reviewManual() {
        guard let found = ServerPairing.manual(
            url: manualURL,
            username: manualUser,
            password: manualPassword,
            directory: manualDirectory
        ) else {
            message = "La dirección no es válida. Escribe algo como http://192.168.1.10:4096."
            return
        }

        message = nil
        pairing = found
    }

    private func reset() {
        pairing = nil
        message = nil

        if mode == .scan {
            Task { await startCamera() }
        }
    }

    private func connect(_ server: ServerPairing) async {
        connecting = true
        message = nil

        await model.addServer(server)

        connecting = false

        if case .connected = model.connection {
            Haptics.success()
            dismiss()
        } else {
            Haptics.warning()
            message = "El servidor quedó guardado, pero no responde: \(model.connection.summary)"
        }
    }
}
