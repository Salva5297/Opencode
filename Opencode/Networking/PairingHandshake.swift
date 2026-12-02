import Foundation

/// Redeems an OpenCode connect link
/// (`https://…/auth/connect/<code>`) for the server's session cookie.
///
/// The link is single-use and expires in five minutes. It is redeemed with the
/// shared session, so the cookie ends up in `HTTPCookieStorage.shared` and is
/// sent by both the app's HTTP requests and its WebSockets.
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

    /// Redeems the link and leaves the cookie saved. Throws `Failure` if the
    /// code is not valid or the server does not answer.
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
            // The server set the session cookie in the response (or after its
            // redirects) and it stays in the shared store.
            return
        case 401, 403:
            throw Failure.expired
        case 404:
            throw Failure.missingCode
        default:
            throw Failure.rejected(http.statusCode)
        }
    }

    /// The link must carry at least one segment after `/auth/connect/`.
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
