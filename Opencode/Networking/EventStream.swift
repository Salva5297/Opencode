import Foundation

/// Un evento del stream `/api/event`. Todos los eventos de sesión llevan al
/// menos su `sessionID` en algún nivel; el enrutado es lo que alimenta a cada
/// pestaña de chat.
struct ServerEvent {
    let type: String
    let sessionID: String?
    let payload: JSONValue

    init?(json: String) {
        guard let data = json.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data)
        else {
            return nil
        }
        self.init(value: value)
    }

    init?(value: JSONValue) {
        guard let type = value["type"]?.stringValue else { return nil }
        self.type = type
        self.payload = value
        self.sessionID = EventRouter.sessionID(in: value)
    }
}

enum EventRouter {
    static func sessionID(in event: JSONValue) -> String? {
        if let direct = event["sessionID"]?.stringValue { return direct }

        let data = event["data"]
        if let value = data?["sessionID"]?.stringValue { return value }
        if let value = data?["session"]?["id"]?.stringValue { return value }
        if let value = data?["info"]?["id"]?.stringValue { return value }
        if let value = data?["session"]?["info"]?["id"]?.stringValue { return value }

        if let value = event["properties"]?["sessionID"]?.stringValue { return value }
        return nil
    }

    static func ptyID(in event: JSONValue) -> String? {
        if let direct = event["ptyID"]?.stringValue { return direct }

        let data = event["data"]
        if let value = data?["ptyID"]?.stringValue { return value }
        if let value = data?["pty"]?["id"]?.stringValue { return value }
        if let value = data?["info"]?["id"]?.stringValue { return value }

        return nil
    }
}

/// Una sola conexión SSE para toda la app. Si se cae, reintenta con espera
/// exponencial; al reconectar el modelo resincroniza la pestaña activa.
@MainActor
final class EventStream {
    private var task: Task<Void, Never>?

    func start(
        request: URLRequest,
        onEvent: @escaping (ServerEvent) -> Void,
        onState: @escaping (Bool, String?) -> Void
    ) {
        stop()

        task = Task { [weak self] in
            var attempt = 0

            while !Task.isCancelled {
                var cleanEnd = true

                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)

                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                        throw OpenCodeClientError.http(code, "No se pudo abrir el flujo de eventos.")
                    }
                    onState(true, nil)
                    attempt = 0

                    var buffer: [String] = []

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }

                        if line.isEmpty {
                            if !buffer.isEmpty {
                                let text = buffer.joined(separator: "\n")
                                buffer.removeAll()
                                if let event = ServerEvent(json: text) {
                                    onEvent(event)
                                }
                            }
                            continue
                        }

                        if line.hasPrefix("data:") {
                            var payload = String(line.dropFirst(5))
                            if payload.hasPrefix(" ") {
                                payload.removeFirst()
                            }
                            buffer.append(payload)
                        }
                    }
                } catch is CancellationError {
                    break
                } catch {
                    cleanEnd = false
                    if Task.isCancelled { break }

                    if case let OpenCodeClientError.http(code, _) = error,
                       code == 401 || code == 403
                    {
                        onState(false, "No autorizado. Revisa la contraseña en Ajustes.")
                        break
                    }

                    onState(false, error.localizedDescription)
                }

                if Task.isCancelled { break }
                if cleanEnd {
                    onState(false, nil)
                }

                attempt += 1
                let delay = min(10.0, pow(2.0, Double(attempt)))
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
