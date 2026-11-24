import SwiftUI
import SwiftTerm
import UIKit

/// Pestaña de terminal: la vista de SwiftTerm, la barra de teclas propia y,
/// cuando se pide, el teclado completo de la app.
struct TerminalPane: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var session: TerminalSession

    /// Modificadores armados: se aplican a la siguiente tecla.
    @State private var armed: Set<TerminalKeyboardModifier> = []

    /// El teclado propio vive en la sesión: así el botón de la barra puede
    /// mostrarlo y ocultarlo aunque la vista se vuelva a dibujar.
    private var showKeyboard: Binding<Bool> {
        Binding(
            get: { session.showsKeyboard },
            set: { session.showsKeyboard = $0 }
        )
    }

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

            if showKeyboard.wrappedValue {
                TerminalKeyboardPanel(
                    session: session,
                    armed: $armed,
                    showKeyboard: showKeyboard
                )
                .transition(.move(edge: .bottom))
            } else {
                // Con el teclado propio abierto sobran estas teclas: ya están
                // en el panel, con el mismo estilo negro que en el chat.
                TerminalKeyBar(
                    session: session,
                    armed: $armed,
                    showKeyboard: showKeyboard
                )
                .transition(.opacity)
            }
        }
        // Botón del teclado en la barra (en el iPhone Duo, el rail derecho):
        // oculta el teclado abierto y lo vuelve a mostrar.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    session.toggleKeyboard()
                } label: {
                    Label(
                        session.isKeyboardVisible
                            ? app.t("Ocultar teclado", "Hide keyboard")
                            : app.t("Mostrar teclado", "Show keyboard"),
                        systemImage: session.isKeyboardVisible
                            ? "keyboard.chevron.compact.down"
                            : "keyboard"
                    )
                }
            }
        }
        // La raíz de la app instala el gesto de tocar fuera; aquí solo se
        // escucha el aviso para cerrar también el teclado propio.
        .onReceive(NotificationCenter.default.publisher(for: .dismissTerminalKeyboard)) { _ in
            session.showsKeyboard = false
        }
        .onChange(of: session.showsKeyboard) { _, shown in
            // Con el teclado propio abierto sobra el del sistema: se cierra
            // para no dejar solo un trozo de terminal.
            if shown {
                session.hideSystemKeyboard()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            // Si el usuario toca la terminal y aparece el teclado del sistema,
            // el propio se aparta para no apilar dos teclados.
            session.systemKeyboardVisible = true
            session.showsKeyboard = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            session.systemKeyboardVisible = false
        }
    }

    /// Cuando el PTY termina o la conexión se cae, la pestaña ofrece
    /// reconectar o abrir otra terminal en la misma carpeta.
    private var finishedBar: some View {
        HStack(spacing: 8) {
            Text(session.status.label)
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textMuted)
                .lineLimit(1)

            Spacer()

            if case .disconnected = session.status, let client = app.client {
                Button(app.t("Reconectar", "Reconnect")) {
                    session.reconnect(client: client)
                }
                .buttonStyle(OCSecondaryButtonStyle())
            }

            Button(app.t("Nueva terminal", "New terminal")) {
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
/// comandos propios (Ctrl+C, Ctrl+D, Ctrl+Z, Ctrl+L, Ctrl+K...) para un
/// teclado físico. En chats y navegador no se registra nada, así que Cmd+letra
/// sigue yendo al sistema.
///
/// El teclado en pantalla no vive aquí: lo pinta `TerminalPane` con SwiftUI,
/// así las teclas de ⌘, ⌃ y ⌥ están siempre a la vista.
final class KeyCommandTerminalView: TerminalView {
    var hardwareKeyHandler: ((TerminalKeyChord) -> Void)?

    private var chordCommands: [UIKeyCommand] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildCommands()
        buildDismissGesture()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        buildCommands()
        buildDismissGesture()
    }

    /// Un doble toque en la terminal cierra el teclado (el del sistema y el
    /// propio de la app). SwiftTerm usa el doble toque para seleccionar una
    /// palabra y abrir su menú; como aquí está reservado para cerrar el
    /// teclado, ese menú se oculta justo después.
    private func buildDismissGesture() {
        let tap = UITapGestureRecognizer(
            target: self,
            action: #selector(dismissKeyboardGesture(_:))
        )
        tap.numberOfTapsRequired = 2
        // No se come los toques: el resto de gestos de la terminal (pulsación
        // larga, selección por triple toque, scroll…) siguen funcionando.
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
    }

    @objc private func dismissKeyboardGesture(_ gesture: UITapGestureRecognizer) {
        window?.endEditing(true)
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
        NotificationCenter.default.post(name: .dismissTerminalKeyboard, object: nil)
    }

    private func buildCommands() {
        chordCommands = TerminalKeyTable.hardwareChords.map { chord in
            let command = UIKeyCommand(
                input: chord.key,
                modifierFlags: chord.modifierFlags,
                action: #selector(keyCommandFired(_:))
            )
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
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
