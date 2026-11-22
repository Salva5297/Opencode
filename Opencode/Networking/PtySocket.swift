import Foundation

/// WebSocket de una PTY. El protocolo del servidor manda los trozos de
/// terminal como texto UTF-8 y usa un único frame de control: un byte `0x00`
/// seguido de JSON con el cursor absoluto de salida, para poder reconectar sin
/// perder lo que se escribió mientras la app estaba cerrada.
@MainActor
final class PtySocket {
    private var task: URLSessionWebSocketTask?
    private let session: URLSession

    var onData: ((String) -> Void)?
    var onCursor: ((Int) -> Void)?
    var onClosed: ((String?) -> Void)?
    var onError: ((String) -> Void)?
    var onConnected: (() -> Void)?

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        self.session = URLSession(configuration: configuration)
    }

    func connect(request: URLRequest) {
        disconnect(report: false)

        let task = session.webSocketTask(with: request)
        self.task = task
        task.resume()
        onConnected?()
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
            onData?(text)

        case .data(let data):
            guard let first = data.first else { return }

            if first == 0x00 {
                let body = data.dropFirst()
                if let value = JSONValue.parse(Data(body)),
                   let cursor = value["cursor"]?.intValue {
                    onCursor?(cursor)
                }
                return
            }

            if let text = String(data: data, encoding: .utf8) {
                onData?(text)
            }

        @unknown default:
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

    func send(_ text: String) {
        task?.send(.string(text)) { [weak self] error in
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
