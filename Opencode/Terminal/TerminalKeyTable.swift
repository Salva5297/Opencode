import Foundation

struct TerminalKeyChord: Hashable {
    var key: String
    var control: Bool
    var option: Bool
    var shift: Bool
    var command: Bool

    init(
        key: String,
        control: Bool = false,
        option: Bool = false,
        shift: Bool = false,
        command: Bool = false
    ) {
        self.key = key.lowercased()
        self.control = control
        self.option = option
        self.shift = shift
        self.command = command
    }
}

/// Tabla pura de teclas para la pestaña de terminal: qué secuencia recibe el
/// PTY para cada combinación. Sirve para Ctrl+C, Ctrl+D, limpiar pantalla y
/// las teclas especiales.
enum TerminalKeyTable {
    static let hardwareChords: [TerminalKeyChord] = [
        .init(key: "c", control: true),
        .init(key: "d", control: true),
        .init(key: "z", control: true),
        .init(key: "l", control: true),
        .init(key: "a", control: true),
        .init(key: "e", control: true),
        .init(key: "u", control: true),
        .init(key: "w", control: true),
        .init(key: "r", control: true),
        .init(key: "k", control: true),
        .init(key: "k", command: true)
    ]

    static func sequence(for chord: TerminalKeyChord) -> String? {
        let key = chord.key.lowercased()

        if chord.control,
           key.count == 1,
           let scalar = key.uppercased().unicodeScalars.first,
           scalar.value >= 64,
           scalar.value <= 95,
           let mapped = UnicodeScalar(scalar.value - 64)
        {
            return String(Character(mapped))
        }

        if chord.command && !chord.control && !chord.option && key == "k" {
            // Limpiar pantalla: mismo efecto que Ctrl+L en la mayoría de shells.
            return "\u{0C}"
        }

        switch key {
        case "tab":
            return "\t"
        case "escape", "esc":
            return "\u{1B}"
        case "return", "enter":
            return "\r"
        case "backspace", "delete":
            return "\u{7F}"
        case "up":
            return "\u{1B}[A"
        case "down":
            return "\u{1B}[B"
        case "right":
            return "\u{1B}[C"
        case "left":
            return "\u{1B}[D"
        case "home":
            return "\u{1B}[H"
        case "end":
            return "\u{1B}[F"
        case "pageup", "page up":
            return "\u{1B}[5~"
        case "pagedown", "page down":
            return "\u{1B}[6~"
        default:
            return nil
        }
    }
}
