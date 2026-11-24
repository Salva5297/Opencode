import Foundation

/// Frame de control de un PTY persistente (`/api/experimental/persistent-pty`).
/// En ese WebSocket los bytes de la terminal viajan en frames binarios y los
/// avisos del servidor (conexión, salida del proceso) como texto JSON.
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

/// WebSocket de una PTY. Hay dos protocolos:
///
/// - **clásico** (`/api/pty/{id}/connect`): el texto son los bytes de la
///   terminal y un frame `0x00` + JSON lleva el `cursor`.
/// - **persistente** (`/api/experimental/persistent-pty/{id}/connect`): los
///   bytes llegan en frames binarios y el texto son frames de control JSON.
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
        // La cookie del enlace de conexión vive en el almacén compartido: el
        // WebSocket la necesita para no recibir un 401/403.
        configuration.httpCookieStorage = HTTPCookieStorage.shared
        configuration.httpShouldSetCookies = true
        self.session = URLSession(configuration: configuration)
    }

    func connect(request: URLRequest) {
        disconnect(report: false)

        let task = session.webSocketTask(with: request)
        self.task = task
        task.resume()

        // Un ping confirma que el WebSocket está realmente abierto: resume()
        // no basta, porque un 403 del ticket también "arranca" la tarea.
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
