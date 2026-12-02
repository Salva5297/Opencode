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

/// A server terminal: the PTY lives there and this class keeps the WebSocket,
/// the local buffer and the state shown in the tab.
///
/// OpenCode 2.2 has two implementations. The classic one (`POST /api/pty`) is
/// broken in 2.2 (it answers 500), so the app uses the persistent one
/// (`POST /api/experimental/session/{id}/terminal`), which lives inside a
/// server session. The identifier's prefix tells which one it is.
@MainActor
final class TerminalSession: ObservableObject {
    let ptyID: String
    let cwd: String
    let backend: TerminalBackend

    @Published var title: String
    @Published var status: TerminalStatus
    @Published var lastError: String?

    /// The app's own keyboard in view.
    @Published var showsKeyboard = false
    /// System keyboard in view (the terminal has the focus).
    @Published var systemKeyboardVisible = false

    private(set) var cursor: Int?

    private var socket: PtySocket?
    private var client: OpenCodeClient?
    private var pendingData = Data()
    private var carriedBytes = Data()
    /// What arrived and waits for the next flush into SwiftTerm, and the flush
    /// already scheduled. A command like `yes` sends thousands of frames per
    /// second: they are gathered so the main thread is not kept inside the
    /// terminal, which left the whole app without answering.
    private var feedBuffer = Data()
    private var feedTask: Task<Void, Never>?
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

    /// `true` if any keyboard is visible in the terminal (the system one or the
    /// app's).
    var isKeyboardVisible: Bool {
        showsKeyboard || systemKeyboardVisible
    }

    /// Shows or hides the terminal's keyboard from the bar.
    func toggleKeyboard() {
        if isKeyboardVisible {
            hideKeyboard()
        } else {
            showKeyboard()
        }
    }

    /// Shows the app's own keyboard: it does not depend on the terminal's focus
    /// and always works, also after closing the system one.
    func showKeyboard() {
        hideSystemKeyboard()
        showsKeyboard = true
    }

    /// Closes the app's own keyboard and the system one.
    func hideKeyboard() {
        showsKeyboard = false
        systemKeyboardVisible = false
        hideSystemKeyboard()
    }

    /// Forces the terminal to give up the focus. `endEditing` finishes the job
    /// when `resignFirstResponder` is not enough.
    func hideSystemKeyboard() {
        _ = terminalView?.resignFirstResponder()
        terminalView?.window?.endEditing(true)
        dismissKeyboard()
    }

    /// The same view is reused when switching tab or layout, so the scrollback
    /// and the cursor survive.
    @discardableResult
    func makeTerminalView() -> KeyCommandTerminalView {
        if let terminalView { return terminalView }

        let view = KeyCommandTerminalView(frame: .zero)
        view.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.nativeBackgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1)
        view.nativeForegroundColor = UIColor(red: 0.90, green: 0.91, blue: 0.93, alpha: 1)
        view.caretColor = UIColor(red: 0.99, green: 0.46, blue: 0.35, alpha: 1)
        // SwiftTerm brings its own accessory keyboard (esc, tab, ctrl, arrows…)
        // above the system one. The app already has its own bar in this house
        // style, so it is removed to avoid stacking two different keyboards.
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
                // The ticket is optional (the cookie is enough), but the server
                // issues it and accepts it: it is used when available.
                let ticket = await client.persistentPTYTicket(id: self.ptyID)
                guard !self.isClosed else {
                    self.isConnecting = false
                    return
                }
                self.openSocket(client: client, ticket: ticket)
            } else {
                // The classic WebSocket needs a single-use ticket. It is
                // requested first and, if the server is old and lacks the
                // route, the connection is made without it.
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
        guard terminalView != nil else {
            pendingData.append(data)
            let limit = 400 * 1024
            if pendingData.count > limit {
                pendingData.removeFirst(pendingData.count - limit)
            }
            return
        }

        feedBuffer.append(data)
        let limit = 512 * 1024
        if feedBuffer.count > limit {
            feedBuffer.removeFirst(feedBuffer.count - limit)
        }
        scheduleFeed()
    }

    /// Feeds what has arrived on the next frame, not on every frame.
    private func scheduleFeed() {
        guard feedTask == nil else { return }

        feedTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 16_000_000)
            guard let self, !Task.isCancelled else { return }
            self.feedTask = nil
            self.flushFeed()
        }
    }

    private func flushFeed() {
        guard !feedBuffer.isEmpty, let view = terminalView else { return }

        let data = feedBuffer
        feedBuffer = Data()
        feed(data, into: view)
    }

    /// Feeds SwiftTerm with valid text and keeps the incomplete end of a UTF-8
    /// character for the next chunk.
    private func feed(_ data: Data, into view: KeyCommandTerminalView) {
        carriedBytes.append(data)
        drainIntoView()
    }

    private func drainIntoView() {
        guard let view = terminalView else {
            carriedBytes.removeAll(keepingCapacity: false)
            return
        }

        // A chunk that is not UTF-8 used to drop one byte and call this method
        // again: with a few kilobytes of binary output the tab ended in a stack
        // overflow. It is a loop now, and a chunk that is pure noise is let go
        // instead of being walked byte by byte.
        var dropped = 0

        while !carriedBytes.isEmpty {
            if let text = String(data: carriedBytes, encoding: .utf8) {
                carriedBytes.removeAll(keepingCapacity: true)
                view.feed(text: text)
                return
            }

            // Drops up to 3 trailing bytes that form an incomplete character.
            var cut = min(3, carriedBytes.count)
            var fed = false
            while cut > 0 {
                let head = carriedBytes.prefix(carriedBytes.count - cut)
                if !head.isEmpty, let text = String(data: head, encoding: .utf8) {
                    carriedBytes = Data(carriedBytes.suffix(cut))
                    view.feed(text: text)
                    fed = true
                    break
                }
                cut -= 1
            }
            if fed { return }

            // Invalid sequence: one byte is dropped and it is tried again.
            dropped += 1
            if dropped > 4_096 || carriedBytes.count <= 1 {
                carriedBytes.removeAll(keepingCapacity: false)
                return
            }
            carriedBytes = Data(carriedBytes.dropFirst())
        }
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

        // Before reconnecting, it asks the server whether the PTY is still
        // alive: if it ended, the tab shows its exit code instead of retrying.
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
                    // The server deletes the persistent PTY when it ends: a 404
                    // means the process exited, not that the network is down.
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

    /// Reconnects by hand, with a fresh retry budget.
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

        // After several attempts it stops retrying and shows the reason: an
        // endless loop of connections fixes nothing and hides the error.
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
        feedTask?.cancel()
        feedTask = nil
        feedBuffer.removeAll(keepingCapacity: false)
        socket?.disconnect(report: false)
        socket = nil
    }
}
