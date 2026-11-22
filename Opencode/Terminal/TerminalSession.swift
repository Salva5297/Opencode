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
@MainActor
final class TerminalSession: ObservableObject {
    let ptyID: String
    let cwd: String

    @Published var title: String
    @Published var status: TerminalStatus
    @Published var lastError: String?

    private(set) var cursor: Int?

    private var socket: PtySocket?
    private var client: OpenCodeClient?
    private var pendingOutput: [String] = []
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    private var isClosed = false
    private var terminalView: KeyCommandTerminalView?
    private var lastSize: (cols: Int, rows: Int)?

    init(ptyID: String, cwd: String, title: String, info: PtyInfo?) {
        self.ptyID = ptyID
        self.cwd = cwd
        self.title = title

        if let info, !info.isRunning {
            self.status = .exited(info.exitCode)
        } else {
            self.status = .connecting
        }
    }

    /// La misma vista se reutiliza al cambiar de pestaña o de disposición, así
    /// que el scrollback y el cursor sobreviven.
    func makeTerminalView() -> KeyCommandTerminalView {
        if let terminalView { return terminalView }

        let view = KeyCommandTerminalView(frame: .zero)
        view.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.nativeBackgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1)
        view.nativeForegroundColor = UIColor(red: 0.90, green: 0.91, blue: 0.93, alpha: 1)
        view.caretColor = UIColor(red: 0.99, green: 0.46, blue: 0.35, alpha: 1)

        self.terminalView = view

        for chunk in pendingOutput {
            view.feed(text: chunk)
        }
        pendingOutput.removeAll()

        return view
    }

    func connect(client: OpenCodeClient) {
        guard !isClosed else { return }
        if case .exited = status { return }
        guard socket == nil else { return }

        guard let request = client.ptySocketRequest(id: ptyID, directory: cwd, cursor: cursor) else {
            status = .disconnected("La URL de la terminal no es válida.")
            return
        }

        self.client = client
        status = .connecting

        let socket = PtySocket()
        self.socket = socket

        socket.onConnected = { [weak self] in
            guard let self else { return }
            self.reconnectAttempt = 0
            self.status = .running
            self.lastError = nil
        }

        socket.onData = { [weak self] text in
            self?.receive(text)
        }

        socket.onCursor = { [weak self] value in
            self?.cursor = value
        }

        socket.onClosed = { [weak self] message in
            self?.handleClosed(message)
        }

        socket.onError = { [weak self] message in
            self?.lastError = message
        }

        socket.connect(request: request)
    }

    private func receive(_ text: String) {
        if let terminalView {
            terminalView.feed(text: text)
        } else {
            pendingOutput.append(text)
            if pendingOutput.count > 400 {
                pendingOutput.removeFirst(200)
            }
        }
    }

    private func handleClosed(_ message: String?) {
        if let socket {
            socket.onData = nil
            socket.onCursor = nil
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

    private func scheduleReconnect() {
        guard !isClosed else { return }

        reconnectTask?.cancel()
        reconnectAttempt += 1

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
            try? await client.resizePTY(id: ptyID, directory: cwd, cols: cols, rows: rows)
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
                try? await client.deletePTY(id: ptyID, directory: cwd)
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
