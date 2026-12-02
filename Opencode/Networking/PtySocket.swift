import Foundation

/// Control frame of a persistent PTY (`/api/experimental/persistent-pty`).
/// On that WebSocket the terminal's bytes travel in binary frames and the
/// server's notices (connection, process exit) as JSON text.
enum PtyControl: Equatable {
    case attached(info: PtyInfo?, endOffset: Int?)
    case exited(Int?)
    case unknown(String)

    static func parse(_ text: String) -> PtyControl? {
        guard let data = text.data(using: .utf8),
              let value = JSONValue.parse(data),
              let type = value["type"]?.stringValue
        else {
            return nil
        }

        switch type {
        case "attached":
            let info = value["info"].flatMap(PtyInfo.parse)
            let replay = value["replay"]
            return .attached(
                info: info,
                endOffset: replay?["endOffset"]?.intValue
            )
        case "exited":
            return .exited(value["exitCode"]?.intValue)
        default:
            return .unknown(type)
        }
    }
}

/// WebSocket of a PTY. There are two protocols:
///
/// - **classic** (`/api/pty/{id}/connect`): the text is the terminal's bytes
///   and a `0x00` + JSON frame carries the `cursor`.
/// - **persistent** (`/api/experimental/persistent-pty/{id}/connect`): the
///   bytes arrive in binary frames and the text is JSON control frames.
@MainActor
final class PtySocket {
    enum Mode {
        case classic
        case persistent
    }

    private var task: URLSessionWebSocketTask?
    private let session: URLSession
    private let mode: Mode

    var onData: ((Data) -> Void)?
    var onCursor: ((Int) -> Void)?
    var onAttached: ((PtyInfo?, Int?) -> Void)?
    var onExit: ((Int?) -> Void)?
    var onClosed: ((String?) -> Void)?
    var onError: ((String) -> Void)?
    var onConnected: (() -> Void)?

    init(mode: Mode = .classic) {
        self.mode = mode

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        // The connect link's cookie lives in the shared store: the WebSocket
        // needs it so it does not get a 401/403.
        configuration.httpCookieStorage = HTTPCookieStorage.shared
        configuration.httpShouldSetCookies = true
        self.session = URLSession(configuration: configuration)
    }

    func connect(request: URLRequest) {
        disconnect(report: false)

        let task = session.webSocketTask(with: request)
        self.task = task
        task.resume()

        // A ping confirms the WebSocket is really open: resume() is not
        // enough, because a 403 on the ticket also "starts" the task.
        task.sendPing { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.onClosed?(error.localizedDescription)
                } else {
                    self.onConnected?()
                }
            }
        }

        receive()
    }

    private func receive() {
        guard let task else { return }

        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self else { return }

                switch result {
                case .failure(let error):
                    self.onClosed?(error.localizedDescription)

                case .success(let message):
                    self.handle(message)
                    self.receive()
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        switch message {
        case .string(let text):
            if mode == .persistent {
                handleControl(text)
                return
            }
            if let data = text.data(using: .utf8) {
                onData?(data)
            }

        case .data(let data):
            if mode == .persistent {
                onData?(data)
                return
            }

            guard let first = data.first else { return }

            if first == 0x00 {
                let body = data.dropFirst()
                if let value = JSONValue.parse(Data(body)),
                   let cursor = value["cursor"]?.intValue {
                    onCursor?(cursor)
                }
                return
            }

            onData?(data)

        @unknown default:
            break
        }
    }

    private func handleControl(_ text: String) {
        guard let control = PtyControl.parse(text) else { return }

        switch control {
        case .attached(let info, let endOffset):
            onAttached?(info, endOffset)
            onConnected?()

        case .exited(let code):
            onExit?(code)

        case .unknown:
            break
        }
    }

    func send(_ data: Data) {
        task?.send(.data(data)) { [weak self] error in
            guard let error else { return }
            Task { @MainActor in
                self?.onError?(error.localizedDescription)
            }
        }
    }

    func disconnect(report: Bool = true) {
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil

        if report {
            onClosed?(nil)
        }
    }
}
