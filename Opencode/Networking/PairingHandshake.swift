import Foundation

/// Canjea un enlace de conexión de OpenCode
/// (`https://…/auth/connect/<código>`) por la cookie de sesión del servidor.
///
/// El enlace es de un solo uso y caduca en cinco minutos. El canje se hace con
/// la sesión compartida, así que la cookie queda en `HTTPCookieStorage.shared`
/// y la envían tanto las peticiones HTTP como los WebSocket de la app.
enum PairingHandshake {
    enum Failure: LocalizedError {
        case missingCode
        case expired
        case rejected(Int)
        case unreachable(String)

        var errorDescription: String? {
            switch self {
            case .missingCode:
                return "El enlace no lleva el código de conexión. Copia el enlace entero, con lo que viene después de /auth/connect/."
            case .expired:
                return "El código de conexión ha caducado o no es válido. Genera otro con «make v2-pair» y ábrelo al momento."
            case .rejected(let status):
                return "El servidor rechazó la conexión (\(status))."
            case .unreachable(let message):
                return "No se pudo canjear el enlace: \(message)"
            }
        }
    }

    /// Canjea el enlace y deja la cookie guardada. Lanza `Failure` si el código
    /// no vale o el servidor no responde.
    static func redeem(_ raw: String) async throws {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw Failure.missingCode
        }

        guard hasCode(url) else {
            throw Failure.missingCode
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue("text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) OpenCode/1.0", forHTTPHeaderField: "User-Agent")

        let response: URLResponse
        do {
            (_, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw Failure.unreachable(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw Failure.unreachable("sin respuesta HTTP")
        }

        switch http.statusCode {
        case 200..<400:
            // El servidor fijó la cookie de sesión en la respuesta (o tras sus
            // redirecciones) y queda en el almacén compartido.
            return
        case 401, 403:
            throw Failure.expired
        case 404:
            throw Failure.missingCode
        default:
            throw Failure.rejected(http.statusCode)
        }
    }

    /// El enlace debe llevar al menos un segmento después de `/auth/connect/`.
    static func hasCode(_ url: URL) -> Bool {
        let segments = url.path.split(separator: "/").filter { !$0.isEmpty }
        guard segments.count >= 3,
              segments[0].lowercased() == "auth",
              segments[1].lowercased() == "connect"
        else {
            return false
        }
        return true
    }
}
