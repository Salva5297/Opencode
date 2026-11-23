import SwiftUI
import SwiftTerm
import UIKit

/// Botones de teclas para cuando no hay teclado físico, y puente para que
/// Cmd/Ctrl+tecla en un teclado Mac lleguen al PTY de la pestaña activa.
struct TerminalPane: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var session: TerminalSession

    var body: some View {
        VStack(spacing: 0) {
            TerminalViewRepresentable(session: session)
                .background(Color(red: 0.05, green: 0.06, blue: 0.08))

            if let error = session.lastError, session.status.isLive {
                Text(error)
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.amber)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(OCTheme.canvas)
            }

            if !session.status.isLive {
                finishedBar
            }

            TerminalAccessoryBar(session: session)
        }
    }

    /// Cuando el PTY termina no hay nada que reconectar: se ofrece abrir otra
    /// terminal en la misma carpeta.
    private var finishedBar: some View {
        HStack(spacing: 8) {
            Text(session.status.label)
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textMuted)

            Spacer()

            Button("Nueva terminal") {
                Task { await app.newTerminal(cwd: session.cwd) }
            }
            .buttonStyle(OCGhostButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(OCTheme.canvas)
        .overlay(alignment: .top) { OCDivider() }
    }
}

struct TerminalViewRepresentable: UIViewRepresentable {
    let session: TerminalSession

    func makeUIView(context: Context) -> KeyCommandTerminalView {
        let view = session.makeTerminalView()
        view.terminalDelegate = context.coordinator
        view.hardwareKeyHandler = { [weak session] chord in
            session?.send(chord: chord)
        }
        return view
    }

    func updateUIView(_ uiView: KeyCommandTerminalView, context: Context) {
        uiView.terminalDelegate = context.coordinator
        uiView.hardwareKeyHandler = { [weak session] chord in
            session?.send(chord: chord)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    final class Coordinator: NSObject, TerminalViewDelegate {
        let session: TerminalSession

        init(session: TerminalSession) {
            self.session = session
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            Task { @MainActor in
                session.resize(cols: newCols, rows: newRows)
            }
        }

        func setTerminalTitle(source: TerminalView, title: String) {
            Task { @MainActor in
                session.updateTitleFromTerminal(title)
            }
        }

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            Task { @MainActor in
                session.send(Data(data))
            }
        }

        func scrolled(source: TerminalView, position: Double) {}

        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}

        func bell(source: TerminalView) {}

        func clipboardCopy(source: TerminalView, content: Data) {}

        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}

        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}

/// TerminalView con un puente de teclado: añade Ctrl+tecla y Cmd+K a los
/// comandos propios (Ctrl+C, Ctrl+D, Ctrl+Z, Ctrl+L, Ctrl+K...). En chats y
/// navegador no se registra nada, así que Cmd+letra sigue yendo al sistema.
final class KeyCommandTerminalView: TerminalView {
    var hardwareKeyHandler: ((TerminalKeyChord) -> Void)?

    private var chordCommands: [UIKeyCommand] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildCommands()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        buildCommands()
    }

    private func buildCommands() {
        var commands: [UIKeyCommand] = []

        for chord in TerminalKeyTable.hardwareChords {
            let command = UIKeyCommand(
                input: chord.key,
                modifierFlags: chord.modifierFlags,
                action: #selector(keyCommandFired(_:))
            )
            command.wantsPriorityOverSystemBehavior = true
            commands.append(command)
        }

        chordCommands = commands
    }

    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + chordCommands
    }

    @objc private func keyCommandFired(_ sender: UIKeyCommand) {
        guard let input = sender.input else { return }

        var chord = TerminalKeyChord(key: input)
        let flags = sender.modifierFlags
        chord.control = flags.contains(.control)
        chord.option = flags.contains(.alternate)
        chord.shift = flags.contains(.shift)
        chord.command = flags.contains(.command)

        hardwareKeyHandler?(chord)
    }
}

extension TerminalKeyChord {
    var modifierFlags: UIKeyModifierFlags {
        var flags: UIKeyModifierFlags = []
        if control { flags.insert(.control) }
        if option { flags.insert(.alternate) }
        if shift { flags.insert(.shift) }
        if command { flags.insert(.command) }
        return flags
    }
}

struct TerminalAccessoryBar: View {
    @ObservedObject var session: TerminalSession

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                keyButton("Esc") { session.send(Data("\u{1B}".utf8)) }
                keyButton("Tab") { session.send(Data("\t".utf8)) }
                keyButton("Ctrl+C") { session.send(chord: TerminalKeyChord(key: "c", control: true)) }
                keyButton("Ctrl+D") { session.send(chord: TerminalKeyChord(key: "d", control: true)) }
                keyButton("Ctrl+Z") { session.send(chord: TerminalKeyChord(key: "z", control: true)) }
                keyButton("Ctrl+L") { session.send(chord: TerminalKeyChord(key: "l", control: true)) }
                keyButton("Cmd+K") { session.send(chord: TerminalKeyChord(key: "k", command: true)) }
                keyButton("←") { session.send(Data("\u{1B}[D".utf8)) }
                keyButton("↑") { session.send(Data("\u{1B}[A".utf8)) }
                keyButton("↓") { session.send(Data("\u{1B}[B".utf8)) }
                keyButton("→") { session.send(Data("\u{1B}[C".utf8)) }
                keyButton("Intro") { session.send(Data("\r".utf8)) }
                keyButton("Pegar") {
                    if let text = UIPasteboard.general.string, !text.isEmpty {
                        session.send(Data(text.utf8))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(OCTheme.canvas)
    }

    private func keyButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: OCTheme.radiusChip, style: .continuous)
                        .fill(OCTheme.chip)
                )
        }
        .buttonStyle(.plain)
    }
}
