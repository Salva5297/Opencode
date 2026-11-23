import Foundation

struct SelfCheckResult: Identifiable {
    let id = UUID()
    let name: String
    let passed: Bool
    let detail: String
}

/// Comprobaciones de la lógica pura (serialización, enrutado, teclas y
/// parsers) que se pueden ejecutar sin servidor ni simulador. El proyecto usa
/// un único target de app, así que viven aquí en vez de en un target de tests.
enum SelfCheck {
    static func run() -> [SelfCheckResult] {
        [
            check("Pestaña de chat: ida y vuelta") {
                try roundTrip(Tab.chat(sessionID: "ses_1"))
            },
            check("Pestaña de terminal: ida y vuelta") {
                try roundTrip(Tab.terminal(ptyID: "pty_1", cwd: "/tmp"))
            },
            check("Pestaña de navegador: ida y vuelta") {
                try roundTrip(Tab.browser(url: "http://192.168.1.10:3000", title: "REST"))
            },
            check("Espacio de trabajo: orden conservado") {
                let state = WorkspaceState(
                    tabs: [
                        TabItem(tab: .chat(sessionID: "a")),
                        TabItem(tab: .terminal(ptyID: "b", cwd: "/tmp")),
                        TabItem(tab: .browser(url: "http://x", title: "x"))
                    ],
                    activeTabID: nil
                )
                let data = try JSONEncoder().encode(state)
                let decoded = try JSONDecoder().decode(WorkspaceState.self, from: data)
                return decoded.tabs.map(\.tab) == state.tabs.map(\.tab)
            },
            check("Evento: sessionID directo en data") {
                route("""
                {"type":"session.idle","data":{"sessionID":"ses_9"}}
                """) == "ses_9"
            },
            check("Evento: sessionID en info.id") {
                route("""
                {"type":"session.created","data":{"info":{"id":"ses_8"}}}
                """) == "ses_8"
            },
            check("Evento: sessionID anidado en session.id") {
                route("""
                {"type":"session.status","data":{"session":{"id":"ses_7"}}}
                """) == "ses_7"
            },
            check("Evento desconocido: se descarta") {
                ServerEvent(json: #"{"data":{}}"#) == nil
            },
            check("Tecla Ctrl+C") {
                TerminalKeyTable.sequence(for: TerminalKeyChord(key: "c", control: true)) == "\u{03}"
            },
            check("Tecla Ctrl+D") {
                TerminalKeyTable.sequence(for: TerminalKeyChord(key: "d", control: true)) == "\u{04}"
            },
            check("Atajo Cmd+K") {
                TerminalKeyTable.sequence(for: TerminalKeyChord(key: "k", command: true)) == "\u{0C}"
            },
            check("Tecla sin tabla: no se envía") {
                TerminalKeyTable.sequence(for: TerminalKeyChord(key: "q", option: true)) == nil
            },
            check("Navegador añade http://") {
                BrowserURL.normalize("192.168.1.10:3000")?.scheme == "http"
            },
            check("Navegador rechaza ftp") {
                BrowserURL.normalize("ftp://192.168.1.10") == nil
            },
            check("Mensaje de usuario") {
                let data = Data("""
                {"data":[{"id":"m1","type":"user","text":"hola"}]}
                """.utf8)
                let messages = ChatMessageParser.messages(from: data)
                return messages.count == 1 && messages[0].text == "hola"
            },
            check("Mensaje del agente por partes") {
                let data = Data("""
                {"data":[{"id":"m2","type":"assistant","content":[{"type":"text","text":"uno"},{"type":"text","text":"dos"}]}]}
                """.utf8)
                let messages = ChatMessageParser.messages(from: data)
                return messages.count == 1 && messages[0].text == "uno\n\ndos"
            },
            check("QR: enlace opencode://pair") {
                let pairing = ServerPairing.parse("opencode://pair?url=http%3A%2F%2F192.168.1.10%3A4096&password=secreto")
                return pairing?.baseURL == "http://192.168.1.10:4096" && pairing?.password == "secreto"
            },
            check("QR: JSON con usuario y contraseña") {
                let pairing = ServerPairing.parse(#"{"url":"https://mac.local:4096","user":"ana","password":"x"}"#)
                return pairing?.baseURL == "https://mac.local:4096" && pairing?.username == "ana"
            },
            check("QR: solo la dirección") {
                ServerPairing.parse("192.168.1.10:4096")?.baseURL == "http://192.168.1.10:4096"
            },
            check("QR: texto de opencode serve") {
                ServerPairing.parse("Listening on http://127.0.0.1:4096")?.baseURL == "http://127.0.0.1:4096"
            },
            check("QR: texto ajeno se descarta") {
                ServerPairing.parse("hola, esto no es un servidor") == nil
            },
            check("QR: el enlace para compartir vuelve idéntico") {
                let original = ServerPairing(
                    baseURL: "http://10.0.0.2:4096",
                    username: "ana",
                    password: "a b&c",
                    directory: "/Users/ana/proyecto",
                    name: "Mac"
                )
                return ServerPairing.parse(original.encoded) == original
            },
            check("Dirección de servidor: sin barra final") {
                ServerPairing.normalizedBaseURL("http://10.0.0.2:4096/") == "http://10.0.0.2:4096"
            },
            check("Dirección de servidor: rechaza ftp") {
                ServerPairing.normalizedBaseURL("ftp://10.0.0.2") == nil
            },
            check("Navegador: host con puerto sin esquema") {
                BrowserURL.normalize("localhost:3000")?.absoluteString == "http://localhost:3000"
            },
            check("Servidores guardados: ida y vuelta") {
                let bookmark = ServerBookmark(name: "Mac", baseURL: "http://10.0.0.2:4096")
                let data = try JSONEncoder().encode([bookmark])
                let decoded = try JSONDecoder().decode([ServerBookmark].self, from: data)
                return decoded == [bookmark]
            }
        ]
    }

    private static func check(_ name: String, _ body: () throws -> Bool) -> SelfCheckResult {
        do {
            let passed = try body()
            return SelfCheckResult(name: name, passed: passed, detail: passed ? "" : "falló")
        } catch {
            return SelfCheckResult(name: name, passed: false, detail: "error")
        }
    }

    private static func roundTrip(_ tab: Tab) throws -> Bool {
        let data = try JSONEncoder().encode(tab)
        let decoded = try JSONDecoder().decode(Tab.self, from: data)
        return decoded == tab
    }

    private static func route(_ json: String) -> String? {
        guard let value = JSONValue.parse(Data(json.utf8)) else { return nil }
        return EventRouter.sessionID(in: value)
    }
}
