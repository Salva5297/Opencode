import Foundation
import SwiftTerm
import UIKit

enum TerminalStatus: Equatable {
    case connecting
    case running
    case exited(Int?)
    case disconnected(String)

    var label: String {
        switch self {
        case .connecting:
            return "Conectando"
        case .running:
            return "En marcha"
        case .exited(let code):
            if let code {
                return "Salió (\(code))"
            }
            return "Salió"
        case .disconnected(let message):
            return message.isEmpty ? "Desconectada" : "Desconectada"
        }
    }

    var isLive: Bool {
        switch self {
        case .connecting, .running:
            return true
        case .exited, .disconnected:
            return false
        }
    }
}

/// Una terminal del servidor: el PTY vive allí y esta clase mantiene el
/// WebSocket, el búfer local y el estado que se muestra en la pestaña.
///
/// OpenCode 2.2 tiene dos implementaciones. La clásica (`POST /api/pty`) está
/// rota en 2.2 (responde 500), así que la app usa la persistente
/// (`POST /api/experimental/session/{id}/terminal`), que vive dentro de una
/// sesión del servidor. El prefijo del identificador dice cuál es cuál.
@MainActor
final class TerminalSession: ObservableObject {
    let ptyID: String
    let cwd: String
    let backend: TerminalBackend

    @Published var title: String
    @Published var status: TerminalStatus
    @Published var lastError: String?

    /// Teclado propio de la app a la vista.
    @Published var showsKeyboard = false
    /// Teclado del sistema a la vista (la terminal tiene el foco).
    @Published var systemKeyboardVisible = false

    private(set) var cursor: Int?

    private var socket: PtySocket?
    private var client: OpenCodeClient?
    private var pendingData = Data()
    private var carriedBytes = Data()
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    private var isClosed = false
    private var isConnecting = false
    private var terminalView: KeyCommandTerminalView?
    private var lastSize: (cols: Int, rows: Int)?

    init(
        ptyID: String,
        cwd: String,
        title: String,
        info: PtyInfo?,
        backend: TerminalBackend? = nil
    ) {
        self.ptyID = ptyID
        self.cwd = cwd
        self.title = title
        self.backend = backend ?? TerminalBackend.detect(ptyID: ptyID)

        if let info, !info.isRunning {
            self.status = .exited(info.exitCode)
        } else {
            self.status = .connecting
        }
    }

    var isPersistent: Bool { backend == .persistent }

    /// `true` si se ve algún teclado en la terminal (el del sistema o el de la
    /// app).
    var isKeyboardVisible: Bool {
        showsKeyboard || systemKeyboardVisible
    }

    /// Muestra u oculta el teclado de la terminal desde la barra.
    func toggleKeyboard() {
        if isKeyboardVisible {
            hideKeyboard()
        } else {
            showKeyboard()
        }
    }

    /// Enseña el teclado propio de la app: no depende del foco de la terminal
    /// y funciona siempre, también tras cerrar el del sistema.
    func showKeyboard() {
        hideSystemKeyboard()
        showsKeyboard = true
    }

    /// Cierra el teclado propio y el del sistema.
    func hideKeyboard() {
        showsKeyboard = false
        systemKeyboardVisible = false
        hideSystemKeyboard()
    }

    /// Fuerza a la terminal a soltar el foco. `endEditing` remata el cierre
    /// cuando `resignFirstResponder` no basta.
    func hideSystemKeyboard() {
        _ = terminalView?.resignFirstResponder()
        terminalView?.window?.endEditing(true)
        dismissKeyboard()
    }

    /// La misma vista se reutiliza al cambiar de pestaña o de disposición, así
    /// que el scrollback y el cursor sobreviven.
    @discardableResult
    func makeTerminalView() -> KeyCommandTerminalView {
        if let terminalView { return terminalView }

        let view = KeyCommandTerminalView(frame: .zero)
        view.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.nativeBackgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1)
        view.nativeForegroundColor = UIColor(red: 0.90, green: 0.91, blue: 0.93, alpha: 1)
        view.caretColor = UIColor(red: 0.99, green: 0.46, blue: 0.35, alpha: 1)
        // SwiftTerm trae su propio teclado auxiliar (esc, tab, ctrl, flechas…)
        // encima del del sistema. La app ya tiene su barra con el estilo de la
        // casa, así que se quita para no apilar dos teclados distintos.
        view.inputAccessoryView = nil

        self.terminalView = view

        let replay = pendingData
        pendingData.removeAll()
        if !replay.isEmpty {
            feed(replay, into: view)
        }

        return view
    }

    func connect(client: OpenCodeClient) {
        guard !isClosed else { return }
        if case .exited = status { return }
        guard socket == nil, !isConnecting else { return }

        self.client = client
        isConnecting = true
        status = .connecting

        Task { [weak self] in
            guard let self else { return }

            if self.isPersistent {
                // El ticket es opcional (la cookie basta), pero el servidor lo
                // emite y lo acepta: se usa cuando está disponible.
                let ticket = await client.persistentPTYTicket(id: self.ptyID)
                guard !self.isClosed else {
                    self.isConnecting = false
                    return
                }
                self.openSocket(client: client, ticket: ticket)
            } else {
                // El WebSocket clásico necesita un ticket de un solo uso. Se
                // pide primero y, si el servidor es antiguo y no tiene la ruta,
                // se conecta sin él.
                let ticket = await client.ptyConnectTicket(id: self.ptyID, directory: self.cwd)
                guard !self.isClosed else {
                    self.isConnecting = false
                    return
                }
                self.openSocket(client: client, ticket: ticket)
            }
        }
    }

    private func openSocket(client: OpenCodeClient, ticket: String?) {
        isConnecting = false

        guard !isClosed else { return }
        if case .exited = status { return }
        guard socket == nil else { return }

        let request: URLRequest?
        if isPersistent {
            request = client.persistentPTYSocketRequest(
                id: ptyID,
                cursor: cursor,
                ticket: ticket
            )
        } else {
            request = client.ptySocketRequest(
                id: ptyID,
                directory: cwd,
                cursor: cursor,
                ticket: ticket
            )
        }

        guard let request else {
            status = .disconnected("La URL de la terminal no es válida.")
            return
        }

        let socket = PtySocket(mode: isPersistent ? .persistent : .classic)
        self.socket = socket

        socket.onConnected = { [weak self] in
            guard let self else { return }
            self.reconnectAttempt = 0
            if !self.status.isLive {
                self.status = .running
            }
            self.lastError = nil
        }

        socket.onData = { [weak self] data in
            guard let self else { return }
            if self.isPersistent, let cursor = self.cursor {
                self.cursor = cursor + data.count
            }
            self.receive(data)
        }

        socket.onCursor = { [weak self] value in
            self?.cursor = value
        }

        socket.onAttached = { [weak self] info, endOffset in
            guard let self else { return }
            if let endOffset {
                self.cursor = endOffset
            }
            if let info {
                self.apply(info)
            }
        }

        socket.onExit = { [weak self] code in
            guard let self else { return }
            self.status = .exited(code)
        }

        socket.onClosed = { [weak self] message in
            self?.handleClosed(message)
        }

        socket.onError = { [weak self] message in
            self?.lastError = message
        }

        socket.connect(request: request)
    }

    private func apply(_ info: PtyInfo) {
        let value = info.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty, value != title {
            title = value
        }

        if info.isRunning {
            if !status.isLive {
                status = .running
            }
        } else {
            status = .exited(info.exitCode)
        }
    }

    private func receive(_ data: Data) {
        if let terminalView {
            feed(data, into: terminalView)
        } else {
            pendingData.append(data)
            let limit = 400 * 1024
            if pendingData.count > limit {
                pendingData.removeFirst(pendingData.count - limit)
            }
        }
    }

    /// Alimenta SwiftTerm con texto válido y guarda el final incompleto de un
    /// carácter UTF-8 para el trozo siguiente.
    private func feed(_ data: Data, into view: KeyCommandTerminalView) {
        carriedBytes.append(data)
        drainIntoView()
    }

    private func drainIntoView() {
        guard let view = terminalView, !carriedBytes.isEmpty else { return }

        if let text = String(data: carriedBytes, encoding: .utf8) {
            carriedBytes.removeAll(keepingCapacity: true)
            view.feed(text: text)
            return
        }

        // Quita hasta 3 bytes finales que forman un carácter incompleto.
        var cut = min(3, carriedBytes.count)
        while cut > 0 {
            let head = carriedBytes.prefix(carriedBytes.count - cut)
            if !head.isEmpty, let text = String(data: head, encoding: .utf8) {
                carriedBytes = Data(carriedBytes.suffix(cut))
                view.feed(text: text)
                return
            }
            cut -= 1
        }

        // Secuencia inválida: se descarta un byte y se reintenta.
        carriedBytes = Data(carriedBytes.dropFirst())
        drainIntoView()
    }

    private func handleClosed(_ message: String?) {
        if let socket {
            socket.onData = nil
            socket.onCursor = nil
            socket.onAttached = nil
            socket.onExit = nil
            socket.onClosed = nil
            socket.onError = nil
        }
        self.socket = nil

        guard !isClosed else { return }
        if case .exited = status { return }

        // Antes de reconectar, pregunta al servidor si el PTY sigue vivo: si
        // terminó, la pestaña muestra su código de salida en vez de reintentar.
        Task { [weak self] in
            guard let self, let client = self.client else { return }

            if self.isPersistent {
                do {
                    let info = try await client.persistentPTY(id: self.ptyID)
                    if info.isRunning {
                        self.scheduleReconnect()
                    } else {
                        self.status = .exited(info.exitCode)
                    }
                } catch let error as OpenCodeClientError {
                    // El servidor borra el PTY persistente al terminar: un 404
                    // significa que el proceso salió, no que haya red caída.
                    if case .http(let code, _) = error, code == 404 || code == 400 {
                        self.status = .exited(nil)
                    } else {
                        self.status = .disconnected(message ?? "La conexión se cerró.")
                        self.scheduleReconnect()
                    }
                } catch {
                    self.status = .disconnected(message ?? "La conexión se cerró.")
                    self.scheduleReconnect()
                }
                return
            }

            do {
                let info = try await client.pty(id: self.ptyID, directory: self.cwd)
                if info.isRunning {
                    self.scheduleReconnect()
                } else {
                    self.status = .exited(info.exitCode)
                }
            } catch {
                self.status = .disconnected(message ?? "La conexión se cerró.")
                self.scheduleReconnect()
            }
        }
    }

    /// Vuelve a conectar a mano, con un presupuesto nuevo de reintentos.
    func reconnect(client: OpenCodeClient) {
        reconnectAttempt = 0
        lastError = nil
        disconnect()
        connect(client: client)
    }

    private func scheduleReconnect() {
        guard !isClosed else { return }

        reconnectTask?.cancel()
        reconnectAttempt += 1

        // Tras varios intentos se deja de reintentar y se muestra el motivo:
        // un bucle infinito de conexiones no arregla nada y oculta el error.
        guard reconnectAttempt <= 6 else {
            status = .disconnected(lastError ?? "No se pudo conectar con la terminal.")
            return
        }

        let delay = min(10.0, pow(2.0, Double(reconnectAttempt)))
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !self.isClosed else { return }
            if let client = self.client {
                self.connect(client: client)
            }
        }
    }

    func send(_ data: Data) {
        socket?.send(data)
    }

    func send(_ text: String) {
        guard let sequence = TerminalKeyTable.sequence(for: TerminalKeyChord(key: text)) else { return }
        send(Data(sequence.utf8))
    }

    func send(chord: TerminalKeyChord) {
        guard let sequence = TerminalKeyTable.sequence(for: chord) else { return }
        send(Data(sequence.utf8))
    }

    func resize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0 else { return }
        if let lastSize, lastSize.cols == cols, lastSize.rows == rows { return }
        lastSize = (cols, rows)

        guard let client else { return }
        Task {
            if isPersistent {
                try? await client.resizePersistentPTY(id: ptyID, cols: cols, rows: rows)
            } else {
                try? await client.resizePTY(id: ptyID, directory: cwd, cols: cols, rows: rows)
            }
        }
    }

    func updateTitleFromTerminal(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != title else { return }
        title = trimmed
    }

    func close(terminate: Bool, client: OpenCodeClient?) {
        isClosed = true
        disconnect()

        if terminate, let client {
            Task {
                if isPersistent {
                    try? await client.deletePersistentPTY(id: ptyID)
                } else {
                    try? await client.deletePTY(id: ptyID, directory: cwd)
                }
            }
        }
    }

    func disconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
        socket?.disconnect(report: false)
        socket = nil
    }
}
