import SwiftUI
import UIKit

/// Muestra el QR del servidor activo para añadirlo en otro dispositivo.
struct ServerQRSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var includePassword = true
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ZStack {
                OCTheme.canvas.ignoresSafeArea()

                VStack(alignment: .leading, spacing: 16) {
                    OCEyebrow(text: "Compartir servidor")

                    Text(model.activeBookmark?.displayName ?? "Servidor")
                        .font(OCTheme.mono(20))
                        .foregroundStyle(OCTheme.textBright)
                        .lineLimit(1)

                    if let pairing = currentPairing, let image = QRCode.image(for: pairing.encoded, scale: 10) {
                        Image(uiImage: image)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .padding(18)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.white)
                            )
                            .frame(maxWidth: 300)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("Código QR del servidor")
                    } else {
                        Text("Este servidor no tiene una dirección válida.")
                            .font(OCTheme.mono(12))
                            .foregroundStyle(OCTheme.amber)
                    }

                    Toggle(isOn: $includePassword) {
                        Text("Incluir contraseña")
                            .font(OCTheme.mono(12))
                            .foregroundStyle(OCTheme.textPrimary)
                    }
                    .tint(OCTheme.accent)

                    Text(includePassword
                         ? "El código contiene la contraseña del servidor. Muéstralo solo a tus dispositivos."
                         : "Quien escanee el código tendrá que escribir la contraseña a mano.")
                        .font(OCTheme.mono(10))
                        .foregroundStyle(OCTheme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button(copied ? "Copiado" : "Copiar enlace") {
                            copyLink()
                        }
                        .buttonStyle(OCSecondaryButtonStyle())
                        .disabled(currentPairing == nil)

                        Spacer()

                        Button("Cerrar") { dismiss() }
                            .buttonStyle(OCGhostButtonStyle())
                    }

                    Spacer()
                }
                .padding(18)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var currentPairing: ServerPairing? {
        guard var pairing = model.activePairing else { return nil }
        if !includePassword {
            pairing.password = ""
        }
        return pairing
    }

    private func copyLink() {
        guard let pairing = currentPairing else { return }
        UIPasteboard.general.string = pairing.encoded
        Haptics.success()
        copied = true
    }
}
