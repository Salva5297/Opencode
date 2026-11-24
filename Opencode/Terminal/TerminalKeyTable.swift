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

    /// Secuencia para el teclado propio de la app: cualquier tecla legible, con
    /// o sin modificadores. ⌥ y ⌘ se envían como meta (ESC + tecla), porque un
    /// PTY remoto no recibe Cmd; ⌘K limpia la pantalla, como en macOS.
    static func keyboardSequence(for chord: TerminalKeyChord) -> String? {
        let key = chord.key.lowercased()

        switch key {
        case "escape", "esc":
            return "\u{1B}"
        case "tab":
            return chord.shift ? "\u{1B}[Z" : "\t"
        case "return", "enter":
            return "\r"
        case "backspace", "delete":
            return "\u{7F}"
        case "space", "spacebar":
            return " "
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
            break
        }

        if key.hasPrefix("f"),
           let index = Int(key.dropFirst()),
           (1...12).contains(index) {
            return functionKey(index)
        }

        guard key.count == 1, let character = key.first else { return nil }

        var value = character
        if chord.shift, let shifted = shiftedKeys[character] {
            value = shifted
        }

        if chord.control {
            return controlKeys[value] ?? controlKeys[character]
        }

        if chord.command && !chord.option && character == "k" {
            // Limpiar pantalla: mismo efecto que Ctrl+L en la mayoría de shells.
            return "\u{0C}"
        }

        if chord.option || chord.command {
            return "\u{1B}" + String(value)
        }

        return String(value)
    }

    /// Mapa de teclas con Ctrl, como en un terminal: las letras dan 0x01–0x1A
    /// y los símbolos sus códigos de control habituales.
    static let controlKeys: [Character: String] = {
        var map: [Character: String] = [:]

        for scalar in 97...122 {
            guard let letter = UnicodeScalar(scalar),
                  let code = UnicodeScalar(scalar - 96)
            else {
                continue
            }
            map[Character(letter)] = String(Character(code))
        }

        map["@"] = "\u{0}"
        map["["] = "\u{1B}"
        map["\\"] = "\u{1C}"
        map["]"] = "\u{1D}"
        map["^"] = "\u{1E}"
        map["_"] = "\u{1F}"
        map["?"] = "\u{7F}"

        // Los dígitos con Shift llegan como sus símbolos equivalentes.
        map["2"] = "\u{0}"
        map["3"] = "\u{1B}"
        map["4"] = "\u{1C}"
        map["5"] = "\u{1D}"
        map["6"] = "\u{1E}"
        map["7"] = "\u{1F}"
        map["8"] = "\u{7F}"

        return map
    }()

    /// Cada tecla sin Shift con el símbolo que produce al pulsar Shift.
    static let shiftedKeys: [Character: Character] = [
        "1": "!", "2": "@", "3": "#", "4": "$", "5": "%",
        "6": "^", "7": "&", "8": "*", "9": "(", "0": ")",
        "-": "_", "=": "+", "[": "{", "]": "}", "\\": "|",
        ";": ":", "'": "\"", ",": "<", ".": ">", "/": "?", "`": "~"
    ]

    /// Secuencias F1–F12 compatibles con xterm.
    static func functionKey(_ index: Int) -> String? {
        let sequences = [
            "\u{1B}OP", "\u{1B}OQ", "\u{1B}OR", "\u{1B}OS",
            "\u{1B}[15~", "\u{1B}[17~", "\u{1B}[18~", "\u{1B}[19~",
            "\u{1B}[20~", "\u{1B}[21~", "\u{1B}[23~", "\u{1B}[24~"
        ]

        guard index >= 1, index <= sequences.count else { return nil }
        return sequences[index - 1]
    }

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
