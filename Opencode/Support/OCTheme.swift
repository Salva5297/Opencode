import SwiftUI

/// Identidad visual tomada de la web de OpenCode v2: lienzo casi negro,
/// una sola tipografía monoespaciada, reglas de 1 px en vez de sombras,
/// esquinas casi rectas y un acento azul usado con moderación.
enum OCTheme {
    // Superficies (escala neutral del sitio)
    static let canvas = Color(hex: 0x0A0A0A)
    static let surface = Color(hex: 0x121212)
    static let surfaceRaised = Color(hex: 0x171717)
    static let surfaceButton = Color(hex: 0x1F1F1F)
    static let chip = Color(hex: 0x262626)

    // Texto
    static let textBright = Color(hex: 0xFAFAFA)
    static let textPrimary = Color(hex: 0xEDEDED)
    static let textSecondary = Color(hex: 0xA3A3A3)
    static let textMuted = Color(hex: 0x737373)
    static let textFaint = Color(hex: 0x525252)

    // Bordes
    static let border = Color(hex: 0x262626)
    static let borderSoft = Color(hex: 0x1F1F1F)

    // Acentos funcionales
    static let accent = Color(hex: 0x3B82F6)
    static let amber = Color(hex: 0xC9A227)
    static let green = Color(hex: 0x22C55E)
    static let red = Color(hex: 0xEF4444)

    // Radios
    static let radiusChip: CGFloat = 3
    static let radiusControl: CGFloat = 4
    static let radiusPanel: CGFloat = 6

    // Tipografía: todo el UI del sitio es monoespaciado
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static let body = mono(14)
    static let bodySmall = mono(12)
    static let caption = mono(10)
    static let title = mono(19, weight: .medium)
    static let headline = mono(15, weight: .medium)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

// MARK: - Componentes compartidos

/// Etiqueta superior en mayúsculas con tracking, como en la web.
struct OCEyebrow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(OCTheme.mono(10, weight: .semibold))
            .textCase(.uppercase)
            .tracking(1.3)
            .foregroundStyle(OCTheme.textMuted)
    }
}

/// El glifo de OpenCode: un rectángulo contorneado con la mitad inferior maciza.
struct OCMark: View {
    var size: CGFloat = 15

    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .stroke(OCTheme.textBright, lineWidth: 1.3)
                .frame(width: size * 0.72, height: size)

            RoundedRectangle(cornerRadius: 0.5, style: .continuous)
                .fill(OCTheme.textBright)
                .frame(width: size * 0.4, height: size * 0.52)
                .padding(.bottom, size * 0.14)
        }
        .frame(width: size * 0.72, height: size)
        .accessibilityHidden(true)
    }
}

struct OCStatusDot: View {
    var color: Color = OCTheme.green
    var size: CGFloat = 5

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
    }
}

struct OCDivider: View {
    var body: some View {
        Rectangle()
            .fill(OCTheme.borderSoft)
            .frame(height: 1)
    }
}

/// Panel con borde de 1 px, sin sombra.
struct OCPanel<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: OCTheme.radiusPanel, style: .continuous)
                    .fill(OCTheme.surfaceRaised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OCTheme.radiusPanel, style: .continuous)
                    .stroke(OCTheme.border, lineWidth: 1)
            )
    }
}

struct OCPrimaryButtonStyle: ButtonStyle {
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(OCTheme.mono(12, weight: .medium))
            .foregroundStyle(OCTheme.canvas)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                    .fill(OCTheme.textBright)
            )
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

struct OCSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(OCTheme.mono(12, weight: .medium))
            .foregroundStyle(OCTheme.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                    .fill(configuration.isPressed ? OCTheme.chip : OCTheme.surfaceButton)
            )
    }
}

struct OCGhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(OCTheme.mono(10, weight: .semibold))
            .textCase(.uppercase)
            .tracking(0.8)
            .foregroundStyle(configuration.isPressed ? OCTheme.textBright : OCTheme.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                    .fill(configuration.isPressed ? OCTheme.surfaceButton : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                    .stroke(OCTheme.border, lineWidth: 1)
            )
    }
}

/// Pantalla de ajustes con la misma retícula de la web: secciones con
/// etiqueta en mayúsculas y paneles con borde.
struct OCFormSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            OCEyebrow(text: title)

            VStack(alignment: .leading, spacing: 10) {
                content
            }
            .padding(12)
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
    }
}

/// Campo de texto del sitio: relleno #171717, radio 4, sin borde.
struct OCTextField: View {
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var secure = false

    var body: some View {
        Group {
            if secure {
                SecureField(placeholder, text: $text)
            } else {
                TextField(placeholder, text: $text)
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .keyboardType(keyboard)
        .font(OCTheme.mono(13))
        .foregroundStyle(OCTheme.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                .fill(OCTheme.surfaceRaised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                .stroke(OCTheme.borderSoft, lineWidth: 1)
        )
    }
}
