import Foundation

/// An event of the `/api/event` stream. Every session event carries at least
/// its `sessionID` at some level; routing is what feeds each chat tab.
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

/// A single SSE connection for the whole app. If it drops, it retries with
/// exponential backoff; on reconnect the model resynchronises the open tabs.
@MainActor
final class EventStream {
    private var task: Task<Void, Never>?

    /// Starts the stream. `fallback` is the request without a filter, used once
    /// if the server refuses the filtered one: a `types` value it does not know
    /// answers 400 and, without the fallback, the app was left with no events
    /// at all ("No se pudo abrir el flujo de eventos").
    func start(
        request: URLRequest,
        fallback: URLRequest? = nil,
        onEvent: @escaping (ServerEvent) -> Void,
        onState: @escaping (Bool, String?) -> Void
    ) {
        stop()

        task = Task {
            var attempt = 0
            var current = request
            var usingFallback = false

            while !Task.isCancelled {
                var cleanEnd = true

                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: current)

                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        let code = (response as? HTTPURLResponse)?.statusCode ?? 0

                        // El servidor no acepta la lista de `types`: se abre
                        // el flujo con todos los eventos, que la app ya
                        // ordena al recibirlos.
                        if code == 400, !usingFallback, let fallback {
                            usingFallback = true
                            current = fallback
                            continue
                        }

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
