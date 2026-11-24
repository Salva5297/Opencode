import SwiftUI

/// Dice si el iPhone está dentro de una red de Tailscale y permite volver a
/// comprobarlo. Con Tailscale activo, el servidor se alcanza sin usuario ni
/// contraseña: la VPN ya cifra y autentica la conexión.
struct TailscaleStatusRow: View {
    @State private var report = TailscaleStatus.current()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                OCStatusDot(color: report.connected ? OCTheme.green : OCTheme.textFaint, size: 4)

                Text(statusText)
                    .font(OCTheme.mono(11))
                    .foregroundStyle(OCTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer()
            }

            Button("Comprobar Tailscale") {
                report = TailscaleStatus.current()
                if report.connected {
                    Haptics.success()
                } else {
                    Haptics.warning()
                }
            }
            .buttonStyle(OCSecondaryButtonStyle())
        }
        .onAppear {
            report = TailscaleStatus.current()
        }
    }

    private var statusText: String {
        if let address = report.address {
            return "Tailscale: conectado (\(address))"
        }
        return "Tailscale: no conectado. Activa la VPN de Tailscale en el iPhone."
    }
}
