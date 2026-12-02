import SwiftUI
import UIKit

/// Modifiers of the terminal's own keyboard.
enum TerminalKeyboardModifier: Hashable, CaseIterable {
    case control
    case option
    case shift
    case command

    var symbol: String {
        switch self {
        case .control: return "⌃"
        case .option: return "⌥"
        case .shift: return "⇧"
        case .command: return "⌘"
        }
    }

    var label: String {
        switch self {
        case .control: return "control"
        case .option: return "alt"
        case .shift: return "shift"
        case .command: return "command"
        }
    }
}

/// Action of each key of the own keyboard.
enum TerminalKeyboardCommand: Hashable {
    case chord(TerminalKeyChord)
    case modifier(TerminalKeyboardModifier)
    case arrow(String)
    case function(Int)
    case paste
    case system
}

/// One key of the own keyboard: label, relative weight and action.
struct TerminalKeyboardKey: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let weight: CGFloat
    let command: TerminalKeyboardCommand

    init(title: String, weight: CGFloat = 1, command: TerminalKeyboardCommand) {
        self.title = title
        self.weight = weight
        self.command = command
    }
}

/// A row of the own keyboard.
struct TerminalKeyboardRow: Identifiable, Hashable {
    let id = UUID()
    let height: CGFloat
    let keys: [TerminalKeyboardKey]
}

/// Layout of the own keyboard. It is the same one the app draws: a function
/// strip, the modifier row and the QWERTY with symbols.
enum TerminalKeyboardLayout {
    static let spacing: CGFloat = 4
    static let rowHeight: CGFloat = 38

    static var functionKeys: [TerminalKeyboardKey] {
        (1...12).map { index in
            TerminalKeyboardKey(title: "F\(index)", command: .function(index))
        }
    }

    static var rows: [TerminalKeyboardRow] {
        let chord: (String) -> TerminalKeyboardCommand = { .chord(TerminalKeyChord(key: $0)) }

        func letters(_ text: String) -> [TerminalKeyboardKey] {
            text.map { character in
                TerminalKeyboardKey(title: String(character), command: chord(String(character)))
            }
        }

        return [
            TerminalKeyboardRow(height: rowHeight, keys: [
                TerminalKeyboardKey(title: "esc", command: chord("esc")),
                TerminalKeyboardKey(title: "tab", command: chord("tab")),
                TerminalKeyboardKey(title: "inicio", command: chord("home")),
                TerminalKeyboardKey(title: "fin", command: chord("end")),
                TerminalKeyboardKey(title: "re pág", command: chord("pageup")),
                TerminalKeyboardKey(title: "av pág", command: chord("pagedown"))
            ]),
            TerminalKeyboardRow(height: rowHeight, keys: [
                TerminalKeyboardKey(title: "⌃", command: .modifier(.control)),
                TerminalKeyboardKey(title: "⌥", command: .modifier(.option)),
                TerminalKeyboardKey(title: "⇧", command: .modifier(.shift)),
                TerminalKeyboardKey(title: "⌘", command: .modifier(.command)),
                TerminalKeyboardKey(title: "←", command: .arrow("left")),
                TerminalKeyboardKey(title: "↑", command: .arrow("up")),
                TerminalKeyboardKey(title: "↓", command: .arrow("down")),
                TerminalKeyboardKey(title: "→", command: .arrow("right"))
            ]),
            TerminalKeyboardRow(height: rowHeight, keys: letters("1234567890-=")),
            TerminalKeyboardRow(height: rowHeight, keys: letters("qwertyuiop[]")),
            TerminalKeyboardRow(height: rowHeight, keys: letters("asdfghjkl;'\\")),
            TerminalKeyboardRow(height: rowHeight, keys: letters("zxcvbnm,./") + [
                TerminalKeyboardKey(title: "⌫", command: chord("backspace"))
            ]),
            TerminalKeyboardRow(height: 44, keys: [
                TerminalKeyboardKey(title: "⌨ sistema", weight: 2, command: .system),
                TerminalKeyboardKey(title: "pegar", weight: 1.4, command: .paste),
                TerminalKeyboardKey(title: "espacio", weight: 4, command: chord("space")),
                TerminalKeyboardKey(title: "⏎", weight: 2, command: chord("return"))
            ])
        ]
    }
}

/// Applies a key of the own keyboard to the PTY. Armed modifiers apply to the
/// next key and are released on their own, as with a held physical key.
@MainActor
enum TerminalKeyboardInput {
    static func handle(
        _ command: TerminalKeyboardCommand,
        armed: inout Set<TerminalKeyboardModifier>,
        session: TerminalSession?,
        onSystemKeyboard: @escaping () -> Void
    ) {
        switch command {
        case .modifier(let modifier):
            if armed.contains(modifier) {
                armed.remove(modifier)
            } else {
                armed.insert(modifier)
            }

        case .paste:
            if let text = UIPasteboard.general.string, !text.isEmpty {
                session?.send(Data(text.utf8))
            }
            armed.removeAll()

        case .system:
            armed.removeAll()
            onSystemKeyboard()

        case .function(let index):
            if let sequence = TerminalKeyTable.functionKey(index) {
                session?.send(Data(sequence.utf8))
            }
            armed.removeAll()

        case .arrow(let direction):
            var chord = TerminalKeyChord(key: direction)
            chord.shift = armed.contains(.shift)
            if let sequence = TerminalKeyTable.keyboardSequence(for: chord) {
                session?.send(Data(sequence.utf8))
            }
            armed.removeAll()

        case .chord(let base):
            var chord = base
            chord.control = chord.control || armed.contains(.control)
            chord.option = chord.option || armed.contains(.option)
            chord.shift = chord.shift || armed.contains(.shift)
            chord.command = chord.command || armed.contains(.command)

            if let sequence = TerminalKeyTable.keyboardSequence(for: chord) {
                session?.send(Data(sequence.utf8))
            }
            armed.removeAll()
        }
    }
}

// MARK: - Views

/// Key bar that is always visible under the terminal: modifiers, Esc, Tab,
/// arrows, Home/End, Page Up/Page Down, F1–F12, paste and the way into the
/// full own keyboard.
struct TerminalKeyBar: View {
    let session: TerminalSession
    @Binding var armed: Set<TerminalKeyboardModifier>
    @Binding var showKeyboard: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: TerminalKeyboardLayout.spacing) {
                ForEach(TerminalKeyboardModifier.allCases, id: \.self) { modifier in
                    key(
                        modifier.symbol,
                        weight: 1,
                        active: armed.contains(modifier),
                        command: .modifier(modifier)
                    )
                }

                divider

                ForEach(Self.barKeys) { item in
                    key(item.title, weight: item.weight, command: item.command)
                }

                divider

                Button {
                    showKeyboard.toggle()
                } label: {
                    keyLabel(
                        showKeyboard ? "⌨ ocultar" : "⌨ propio",
                        active: showKeyboard
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
        }
        .background(OCTheme.canvas)
        .overlay(alignment: .top) { OCDivider() }
    }

    private static var barKeys: [TerminalKeyboardKey] {
        let chord: (String) -> TerminalKeyboardCommand = { .chord(TerminalKeyChord(key: $0)) }
        return [
            TerminalKeyboardKey(title: "esc", command: chord("esc")),
            TerminalKeyboardKey(title: "tab", command: chord("tab")),
            TerminalKeyboardKey(title: "←", command: .arrow("left")),
            TerminalKeyboardKey(title: "↑", command: .arrow("up")),
            TerminalKeyboardKey(title: "↓", command: .arrow("down")),
            TerminalKeyboardKey(title: "→", command: .arrow("right")),
            TerminalKeyboardKey(title: "⌫", command: chord("backspace")),
            TerminalKeyboardKey(title: "⏎", command: chord("return")),
            TerminalKeyboardKey(title: "pegar", command: .paste)
        ] + TerminalKeyboardLayout.functionKeys
    }

    private var divider: some View {
        Rectangle()
            .fill(OCTheme.borderSoft)
            .frame(width: 1, height: 20)
            .padding(.horizontal, 2)
    }

    private func key(
        _ title: String,
        weight: CGFloat = 1,
        active: Bool = false,
        command: TerminalKeyboardCommand
    ) -> some View {
        Button {
            TerminalKeyboardInput.handle(
                command,
                armed: &armed,
                session: session,
                onSystemKeyboard: {}
            )
        } label: {
            keyLabel(title, active: active, weight: weight)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func keyLabel(_ title: String, active: Bool = false, weight: CGFloat = 1) -> some View {
        Text(title)
            .font(OCTheme.mono(12, weight: .medium))
            .foregroundStyle(active ? OCTheme.canvas : OCTheme.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(minWidth: 30 * weight, minHeight: 30)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                    .fill(active ? OCTheme.accent : OCTheme.canvas)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                    .stroke(active ? OCTheme.accent : OCTheme.border, lineWidth: 1)
            )
    }
}

/// Full own keyboard: the QWERTY with symbols and the modifier row, to type
/// without the system keyboard.
struct TerminalKeyboardPanel: View {
    let session: TerminalSession
    @Binding var armed: Set<TerminalKeyboardModifier>
    @Binding var showKeyboard: Bool

    var body: some View {
        VStack(spacing: TerminalKeyboardLayout.spacing) {
            functionStrip

            ForEach(TerminalKeyboardLayout.rows) { row in
                weightedRow(row)
            }
        }
        .padding(6)
        .background(OCTheme.canvas)
        .overlay(alignment: .top) { OCDivider() }
    }

    private var functionStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: TerminalKeyboardLayout.spacing) {
                ForEach(TerminalKeyboardLayout.functionKeys) { item in
                    Button {
                        send(item.command)
                    } label: {
                        keyLabel(item.title, width: 46, height: 34)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: 34)
    }

    private func weightedRow(_ row: TerminalKeyboardRow) -> some View {
        GeometryReader { proxy in
            let total = row.keys.reduce(0) { $0 + $1.weight }
            let available = proxy.size.width
                - TerminalKeyboardLayout.spacing * CGFloat(max(row.keys.count - 1, 0))

            HStack(spacing: TerminalKeyboardLayout.spacing) {
                ForEach(row.keys) { item in
                    let width = total > 0 ? available * item.weight / total : 0
                    Button {
                        send(item.command)
                    } label: {
                        keyLabel(item.title, active: isActive(item.command), width: width)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: row.height)
    }

    private func keyLabel(_ title: String, active: Bool = false, width: CGFloat) -> some View {
        keyLabel(title, active: active, width: width, height: TerminalKeyboardLayout.rowHeight)
    }

    private func keyLabel(
        _ title: String,
        active: Bool = false,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        Text(title)
            .font(OCTheme.mono(13, weight: .medium))
            .foregroundStyle(active ? OCTheme.canvas : OCTheme.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(active ? OCTheme.accent : OCTheme.canvas)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(active ? OCTheme.accent : OCTheme.border, lineWidth: 1)
            )
    }

    private func isActive(_ command: TerminalKeyboardCommand) -> Bool {
        if case .modifier(let modifier) = command {
            return armed.contains(modifier)
        }
        return false
    }

    private func send(_ command: TerminalKeyboardCommand) {
        TerminalKeyboardInput.handle(
            command,
            armed: &armed,
            session: session,
            onSystemKeyboard: { showKeyboard = false }
        )
    }
}
