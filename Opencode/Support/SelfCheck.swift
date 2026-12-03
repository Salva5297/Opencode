import Foundation

struct SelfCheckResult: Identifiable {
    let id = UUID()
    let name: String
    let passed: Bool
    let detail: String
}

/// Pure-logic checks (serialisation, routing, keys and parsers) that can run
/// without a server or a simulator. The project uses a single app target, so
/// they live here instead of in a test target.
enum SelfCheck {
    static func run() -> [SelfCheckResult] {
        [
            check("Permisos: aviso, decisión y respuesta") {
                var store = PermissionAlertStore()
                let alert = PendingPermissionAlert(
                    id: "perm_1",
                    sessionID: "ses_1",
                    action: "bash",
                    resources: ["rm -rf build"],
                    message: "¿Permitir?",
                    chatTitle: "Refactor",
                    serverName: "Mac"
                )
                store.add(alert)
                guard !store.add(alert), store.alert(id: "perm_1") != nil else { return false }

                guard PermissionAlerts.requestID(fromNotificationID: alert.notificationID) == "perm_1",
                      PermissionDecision(actionID: PermissionDecision.always.actionID) == .always,
                      PermissionDecision(actionID: "otra.cosa") == nil
                else {
                    return false
                }

                let body = PermissionAlerts.body(alert)
                guard body.contains("bash"), body.contains("rm -rf build"), body.contains("Refactor")
                else {
                    return false
                }

                let decoded = PermissionAlertStore.decode(store.encoded())
                guard decoded == store else { return false }

                store.remove(id: "perm_1")
                return store.isEmpty
            },
            check("Pestaña de chat: ida y vuelta") {
                try roundTrip(Tab.chat(sessionID: "ses_1"))
            },
            check("Pestaña de terminal: ida y vuelta") {
                try roundTrip(Tab.terminal(ptyID: "pty_1", cwd: "/tmp"))
            },
            check("Pestaña de navegador: ida y vuelta") {
                try roundTrip(Tab.browser(url: "http://192.168.1.10:3000", title: "REST"))
            },
            check("Pestaña de archivo: ida y vuelta") {
                try roundTrip(Tab.file(path: "Sources/App.swift", directory: "/Users/ana/proyecto"))
            },
            check("Archivo: hijo directo de la ruta") {
                FileEntry(path: "Sources/App.swift", isDirectory: false).isChild(of: "Sources")
                    && !FileEntry(path: "Sources/Deep/App.swift", isDirectory: false).isChild(of: "Sources")
                    && FileEntry(path: "README.md", isDirectory: false).isChild(of: "")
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
            check("Teclado propio: letra y Shift") {
                TerminalKeyTable.keyboardSequence(for: TerminalKeyChord(key: "a")) == "a"
                    && TerminalKeyTable.keyboardSequence(for: TerminalKeyChord(key: "1", shift: true)) == "!"
            },
            check("Teclado propio: ⌥ y ⌘ son meta") {
                TerminalKeyTable.keyboardSequence(for: TerminalKeyChord(key: "b", option: true)) == "\u{1B}b"
                    && TerminalKeyTable.keyboardSequence(for: TerminalKeyChord(key: "b", command: true)) == "\u{1B}b"
            },
            check("Teclado propio: ⌘K limpia la pantalla") {
                TerminalKeyTable.keyboardSequence(for: TerminalKeyChord(key: "k", command: true)) == "\u{0C}"
            },
            check("Teclado propio: F1 y flechas") {
                TerminalKeyTable.keyboardSequence(for: TerminalKeyChord(key: "f1")) == "\u{1B}OP"
                    && TerminalKeyTable.keyboardSequence(for: TerminalKeyChord(key: "up")) == "\u{1B}[A"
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
            check("El prompt va antes que la respuesta") {
                let data = Data("""
                {"data":[
                  {"id":"a","type":"assistant","content":[{"type":"text","text":"listo"}],"time":{"created":2000}},
                  {"id":"u","type":"user","text":"hazlo","time":{"created":2000}}
                ]}
                """.utf8)
                return ChatMessageParser.messages(from: data).map(\.role) == [.user, .assistant]
            },
            check("El proceso del agente va en bloques") {
                let data = Data("""
                {"data":[{"id":"m","type":"assistant","time":{"completed":2},"content":[
                  {"type":"tool","tool":"bash","state":{"status":"completed","input":{"command":"ls"}}},
                  {"type":"text","text":"hecho"}
                ]}]}
                """.utf8)
                guard let message = ChatMessageParser.messages(from: data).first else { return false }
                return message.steps.count == 1
                    && message.blocks.first?.title == "bash"
                    && message.answer == "hecho"
            },
            check("El hilo dice cuándo terminó el turno") {
                let finished = Data("""
                {"data":[
                  {"id":"u","type":"user","text":"hazlo","time":{"created":1}},
                  {"id":"a","type":"assistant","content":[{"type":"text","text":"listo"}],"time":{"created":2,"completed":3}}
                ]}
                """.utf8)
                let running = Data("""
                {"data":[
                  {"id":"u","type":"user","text":"hazlo","time":{"created":1}},
                  {"id":"a","type":"assistant","content":[{"type":"text","text":"voy"}],"time":{"created":2}}
                ]}
                """.utf8)
                return ChatRunState.isFinished(ChatMessageParser.messages(from: finished))
                    && !ChatRunState.isFinished(ChatMessageParser.messages(from: running))
            },
            check("El hilo no da el turno por terminado sin respuesta") {
                let prompt = Data("""
                {"data":[{"id":"u","type":"user","text":"hazlo","time":{"created":1}}]}
                """.utf8)
                let empty = Data("""
                {"data":[
                  {"id":"u","type":"user","text":"hazlo","time":{"created":1}},
                  {"id":"a","type":"assistant","content":[],"time":{"created":2,"completed":3}}
                ]}
                """.utf8)
                return !ChatRunState.isFinished(ChatMessageParser.messages(from: prompt))
                    && !ChatRunState.isFinished(ChatMessageParser.messages(from: empty))
            },
            check("La respuesta del flujo llega al hilo al terminar el turno") {
                let server = ChatMessageParser.messages(from: Data("""
                {"data":[{"id":"u","type":"user","text":"hazlo","time":{"created":1}}]}
                """.utf8))
                let live = [LivePart(id: "a-text-0", kind: .text, text: "listo")]

                let merged = ChatOverlay.merge(
                    server,
                    live: live,
                    active: false,
                    messageID: "a"
                )
                return merged.count == 2
                    && merged.last?.role == .assistant
                    && merged.last?.answer == "listo"
            },
            check("La respuesta del hilo manda sobre el flujo") {
                let server = ChatMessageParser.messages(from: Data("""
                {"data":[
                  {"id":"u","type":"user","text":"hazlo","time":{"created":1}},
                  {"id":"a","type":"assistant","content":[{"type":"text","text":"listo"}],"time":{"created":2,"completed":3}}
                ]}
                """.utf8))
                let live = [LivePart(id: "a-text-0", kind: .text, text: "listo de más")]

                let merged = ChatOverlay.merge(
                    server,
                    live: live,
                    active: false,
                    messageID: "a"
                )
                return merged == server
            },
            check("Modelo: variantes y proveedor") {
                let value = JSONValue.parse(Data("""
                {"id":"claude-sonnet-4","modelID":"sonnet","providerID":"anthropic","name":"Claude Sonnet 4","variants":[{"id":"low"},{"id":"high"}],"status":"active","enabled":true}
                """.utf8))
                guard let model = value.flatMap(ModelInfo.parse) else { return false }
                return model.id == "claude-sonnet-4"
                    && model.providerID == "anthropic"
                    && model.name == "Claude Sonnet 4"
                    && model.variants == ["low", "high"]
                    && model.isAvailable
            },
            check("Agente: los subagentes se listan aparte") {
                let primary = JSONValue.parse(Data("""
                {"id":"build","name":"build","mode":"primary","hidden":false}
                """.utf8)).flatMap(AgentInfo.parse)
                let sub = JSONValue.parse(Data("""
                {"id":"explore","name":"explore","mode":"subagent","hidden":false}
                """.utf8)).flatMap(AgentInfo.parse)
                let hidden = JSONValue.parse(Data("""
                {"id":"title","mode":"primary","hidden":true}
                """.utf8)).flatMap(AgentInfo.parse)
                return primary?.isSelectable == true
                    && primary?.isVisible == true
                    && sub?.isSelectable == false
                    && sub?.isVisible == true
                    && hidden?.isSelectable == false
                    && hidden?.isVisible == false
            },
            check("Agente: la lista se lee en cualquier respuesta") {
                let wrapped = JSONValue.parse(Data("""
                {"location":{"directory":"/tmp"},"data":[{"id":"build","mode":"primary"}]}
                """.utf8)).map(OpenCodeClient.agentList)
                let plain = JSONValue.parse(Data("""
                {"agents":[{"id":"reviewer","mode":"primary"}]}
                """.utf8)).map(OpenCodeClient.agentList)
                return wrapped?.map(\.id) == ["build"] && plain?.map(\.id) == ["reviewer"]
            },
            check("Comando de barra: nombre y descripción") {
                let value = JSONValue.parse(Data("""
                {"name":"/init","description":"Crea AGENTS.md"}
                """.utf8))
                guard let command = value.flatMap(SlashCommand.parse) else { return false }
                return command.name == "init"
                    && command.description == "Crea AGENTS.md"
                    && command.displayName == "/init"
            },
            check("Comando de barra: se reconoce en el compositor") {
                let commands = [SlashCommand(name: "init", description: nil)]
                return SlashCommand.match(draft: "/init ahora", commands: commands)?.name == "init"
                    && SlashCommand.match(draft: "  /INIT", commands: commands)?.name == "init"
                    && SlashCommand.match(draft: "/iniciar", commands: commands) == nil
                    && SlashCommand.match(draft: "hola /init", commands: commands) == nil
            },
            check("Sesión: agente y modelo elegidos") {
                let value = JSONValue.parse(Data("""
                {"id":"ses_1","agent":"plan","model":{"id":"gpt-5","providerID":"openai","variant":"high"}}
                """.utf8))
                guard let session = value.flatMap(ServerSession.parse) else { return false }
                return session.selection.agent == "plan"
                    && session.selection.model?.id == "gpt-5"
                    && session.selection.model?.variant == "high"
            },
            check("Permiso: la respuesta viaja como decision") {
                let data = try JSONValue.data(from: ["decision": "once"])
                let json = JSONValue.parse(data)
                return json?["decision"]?.stringValue == "once" && json?["reply"] == nil
            },
            check("Fichero grande: troceado por debajo de 300 ms") {
                let text = String(repeating: "línea de código con palabras\n", count: 12_000)
                let started = Date()
                let table = TextLayout.table(text, limit: 4000)
                let elapsed = Date().timeIntervalSince(started)
                return table.totalLines == 12_001
                    && table.lines.count == 4000
                    && table.truncated
                    && table.numbers.hasPrefix("   1")
                    && elapsed < 0.3
            },
            check("Números de línea: alineados y sin recorte") {
                let column = TextLayout.numberColumn(upTo: 9)
                let wide = TextLayout.numberColumn(upTo: 120)
                return column.components(separatedBy: "\n").count == 9
                    && wide.components(separatedBy: "\n").count == 120
                    && wide.hasPrefix("  1\n  2")
                    && TextLayout.gutterWidth(for: 120) > TextLayout.gutterWidth(for: 9)
            },
            check("QR: enlace opencode://pair") {
                let pairing = ServerPairing.parse("opencode://pair?url=http%3A%2F%2F192.168.1.10%3A4096&password=secreto")
                return pairing?.baseURL == "http://192.168.1.10:4096" && pairing?.password == "secreto"
            },
            check("QR: enlace /auth/connect con su código") {
                let link = "https://spark-d645.tail1c8043.ts.net/auth/connect/KuWXvK3pq2G1qGxiaEoq3g"
                let pairing = ServerPairing.parse(link)
                return pairing?.baseURL == "https://spark-d645.tail1c8043.ts.net"
                    && pairing?.connectURL == link
                    && pairing?.hasConnectCode == true
            },
            check("QR: /auth/connect sin código se descarta") {
                ServerPairing.parse("https://spark-d645.tail1c8043.ts.net/auth/connect/") == nil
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
            },
            check("Tailscale: dirección 100.x reconocida") {
                TailscaleStatus.isTailscaleAddress("100.101.102.103")
                    && !TailscaleStatus.isTailscaleAddress("100.128.0.1")
                    && !TailscaleStatus.isTailscaleAddress("192.168.1.10")
            },
            check("Tailscale: dirección IPv6 reconocida") {
                TailscaleStatus.isTailscaleAddress("fd7a:115c:a1e0::1")
                    && !TailscaleStatus.isTailscaleAddress("fd00::1")
            },
            check("Tailscale: nombre MagicDNS reconocido") {
                TailscaleStatus.isTailscaleHost("mac.tailnet.ts.net")
                    && !TailscaleStatus.isTailscaleHost("mac.local")
            },
            check("Terminal: PTY persistente por su id") {
                PtyInfo.parse(JSONValue.parse(Data("""
                {"id":"pty_persistent_123","title":"t","cwd":"/tmp","status":"running","exitCode":0}
                """.utf8))!)?.backend == .persistent
                    && TerminalBackend.detect(ptyID: "pty_2094") == .classic
            },
            check("Terminal: frame «attached» con cursor") {
                let control = PtyControl.parse("""
                {"type":"attached","info":{"id":"pty_persistent_1","title":"x","cwd":"/tmp","status":"running"},"replay":{"requestedOffset":0,"availableOffset":0,"endOffset":80,"truncated":false}}
                """)
                guard case .attached(let info, let endOffset) = control else { return false }
                return info?.id == "pty_persistent_1" && endOffset == 80
            },
            check("Terminal: frame «exited» con código") {
                PtyControl.parse(#"{"type":"exited","exitCode":2,"finalOffset":118}"#) == .exited(2)
            },
            check("Terminal: frame de control desconocido") {
                PtyControl.parse(#"{"type":"controller_changed","generation":3}"#) == .unknown("controller_changed")
            },
            check("Sesión: la de terminal se marca aparte") {
                let value = JSONValue.parse(Data("""
                {"id":"ses_1","title":"Terminal","metadata":{"app":"opencode-ios","kind":"terminal"}}
                """.utf8))
                let chat = JSONValue.parse(Data("""
                {"id":"ses_2","title":"Chat"}
                """.utf8))
                return value.flatMap(ServerSession.parse)?.isTerminalHost == true
                    && chat.flatMap(ServerSession.parse)?.isTerminalHost == false
            },
            check("Árbol: raíz absoluta y sin barra final") {
                FilesTreeModel.absolute("") == "/"
                    && FilesTreeModel.absolute("/home/ana/proyecto/") == "/home/ana/proyecto"
                    && FilesTreeModel.absolute("home/ana") == "/home/ana"
            },
            check("Árbol: clave relativa a la raíz") {
                FilesTreeModel.key("/config/agents/") == "config/agents"
                    && FilesTreeModel.key("config") == "config"
                    && FilesTreeModel.key("/") == ""
            },
            check("Árbol: una entrada anidada cuelga de su carpeta") {
                let entry = FileEntry(path: "config/agents/builder.md", isDirectory: false)
                return entry.isChild(of: "config/agents")
                    && !entry.isChild(of: "config")
                    && entry.name == "builder.md"
            },
            check("Compactación: se ve en marcha y dice por qué falla") {
                let running = Data("""
                {"data":[
                  {"id":"u","type":"user","text":"compacta","time":{"created":1}},
                  {"id":"c","type":"compaction","status":"running","reason":"manual","summary":"","time":{"created":2}}
                ]}
                """.utf8)
                let failed = Data("""
                {"data":[{"id":"c","type":"compaction","status":"failed","reason":"manual","error":{"type":"provider","message":"sin cuota"},"time":{"created":2}}]}
                """.utf8)
                let messages = ChatMessageParser.messages(from: running)
                let broken = ChatMessageParser.messages(from: failed)
                return messages.last?.compaction == .running
                    && !ChatRunState.isFinished(messages)
                    && broken.first?.compaction == .failed("sin cuota")
            },
            check("/compact: el cuerpo solo lleva delivery") {
                let data = try JSONValue.data(from: OpenCodeClient.compactPayload())
                return JSONValue.parse(data)?["delivery"]?.stringValue == "steer"
                    && JSONValue.parse(data)?["steer"] == nil
            },
            check("Contexto: tokens del último turno") {
                let data = Data("""
                {"data":[
                  {"id":"u","type":"user","text":"hola","time":{"created":1}},
                  {"id":"a","type":"assistant","content":[{"type":"text","text":"listo"}],
                   "time":{"created":2,"completed":3},
                   "tokens":{"input":1000,"output":250,"reasoning":0,"cache":{"read":3000,"write":0}}}
                ]}
                """.utf8)
                let values = JSONValue.parse(data)?["data"]?.arrayValue ?? []
                return ChatContextReader.usedTokens(from: values) == 4_250
                    && ChatContextUsage(used: 24_300, limit: 200_000).remaining == 175_700
                    && ChatContextUsage(used: 24_300, limit: 200_000).percent == 12
                    && ChatContextUsage.short(24_300).hasSuffix("k")
            },
            check("Modelo: el tope del contexto se lee de limit") {
                let value = JSONValue.parse(Data(#"{"id":"m","limit":{"context":200000,"output":8192}}"#.utf8))
                return value.flatMap(ModelInfo.parse)?.contextLimit == 200_000
            },
            check("Visor: una línea de Markdown por línea de texto") {
                let text = "# Título\n\n```\ncode\n```\ntexto"
                let all = text.components(separatedBy: "\n")
                let table = TextLayout.table(text, limit: 4000)
                return table.lines.count == all.count
                    && table.lines.first == "# Título"
                    && table.lines.last == "texto"
            },
            check("Herramienta en streaming: se pinta en curso") {
                let data = Data("""
                {"data":[{"id":"m","type":"assistant","time":{"created":1},"content":[
                  {"id":"t1","type":"tool","tool":"bash","state":{"status":"streaming","input":"{\\"command\\":\\"bun te"}}
                ]}]}
                """.utf8)
                guard let block = ChatMessageParser.messages(from: data).first?.blocks.first else {
                    return false
                }
                return block.isRunning && block.isStreaming && block.body.contains("bun te")
            },
            check("Actividad: la herramienta se prepara y luego corre") {
                var activity = AgentActivity()
                var parts: [LivePart] = []

                if let started = ServerEvent(json: """
                {"type":"session.tool.input.started","data":{"sessionID":"s","tool":"bash","callID":"c1"}}
                """) {
                    AgentActivityReducer.apply(started, to: &activity, parts: &parts)
                }
                guard case .preparingTool(let preparing) = activity.phase else { return false }

                if let called = ServerEvent(json: """
                {"type":"session.tool.called","data":{"sessionID":"s","tool":"bash","callID":"c1","input":{"command":"sleep 5"}}}
                """) {
                    AgentActivityReducer.apply(called, to: &activity, parts: &parts)
                }
                guard case .runningTool(let running) = activity.phase else { return false }

                return preparing == "bash"
                    && running == "bash"
                    && activity.detail == "$ sleep 5"
                    && parts.count == 1
                    && parts.first?.status == .running
            },
            check("Mezcla: el mensaje cerrado del servidor gana al flujo") {
                let data = Data("""
                {"data":[{"id":"a","type":"assistant","time":{"created":1,"completed":2},
                  "content":[{"type":"text","text":"listo"}]}]}
                """.utf8)
                let messages = ChatMessageParser.messages(from: data)
                let live = [LivePart(id: "a-0", kind: .text, text: "listo del flujo")]
                return ChatOverlay.isSettled(messages)
                    && ChatOverlay.merge(messages, live: live, active: true) == messages
            },
            check("Markdown: títulos, listas y código") {
                let blocks = MarkdownBlock.parse("""
                # Título
                - uno
                - dos

                ```swift
                let x = 1
                ```
                """)
                return blocks.count == 4
                    && blocks.first == .heading(1, "Título")
                    && blocks[1] == .bullet(0, "uno")
                    && blocks[3] == .code("swift", "let x = 1")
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
