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

/// Pure key table for the terminal tab: which sequence the PTY receives for
/// each combination. It covers Ctrl+C, Ctrl+D, clearing the screen and the
/// special keys.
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

    /// Sequence for the app's own keyboard: any readable key, with or without
    /// modifiers. ⌥ and ⌘ are sent as meta (ESC + key), because a remote PTY
    /// does not receive Cmd; ⌘K clears the screen, as on macOS.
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
            // Clear the screen: same effect as Ctrl+L in most shells.
            return "\u{0C}"
        }

        if chord.option || chord.command {
            return "\u{1B}" + String(value)
        }

        return String(value)
    }

    /// Key map with Ctrl, as in a terminal: letters give 0x01–0x1A and symbols
    /// give their usual control codes.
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

        // Digits with Shift arrive as their equivalent symbols.
        map["2"] = "\u{0}"
        map["3"] = "\u{1B}"
        map["4"] = "\u{1C}"
        map["5"] = "\u{1D}"
        map["6"] = "\u{1E}"
        map["7"] = "\u{1F}"
        map["8"] = "\u{7F}"

        return map
    }()

    /// Each key without Shift with the symbol it produces when Shift is pressed.
    static let shiftedKeys: [Character: Character] = [
        "1": "!", "2": "@", "3": "#", "4": "$", "5": "%",
        "6": "^", "7": "&", "8": "*", "9": "(", "0": ")",
        "-": "_", "=": "+", "[": "{", "]": "}", "\\": "|",
        ";": ":", "'": "\"", ",": "<", ".": ">", "/": "?", "`": "~"
    ]

    /// F1–F12 sequences compatible with xterm.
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
            // Clear the screen: same effect as Ctrl+L in most shells.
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
