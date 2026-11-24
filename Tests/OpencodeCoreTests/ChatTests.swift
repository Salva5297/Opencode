import XCTest
@testable import OpencodeCore

final class ChatMessageParserTests: XCTestCase {
    func testUserMessage() {
        let messages = ChatMessageParser.messages(from: Data("""
        {"data":[{"id":"m1","type":"user","text":"hola"}]}
        """.utf8))

        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.role, .user)
        XCTAssertEqual(messages.first?.text, "hola")
        XCTAssertEqual(messages.first?.id, "m1")
    }

    func testBareArrayResponse() {
        let messages = ChatMessageParser.messages(from: Data("""
        [{"id":"m1","type":"user","text":"hola"}]
        """.utf8))
        XCTAssertEqual(messages.count, 1)
    }

    func testSyntheticMessageCountsAsUser() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"m","type":"synthetic","text":"contexto"}"#)
        ])
        XCTAssertEqual(messages.first?.role, .user)
    }

    func testAssistantPartsJoinWithBlankLine() {
        let messages = ChatMessageParser.messages(from: Data("""
        {"data":[{"id":"m2","type":"assistant","content":[{"type":"text","text":"uno"},{"type":"text","text":"dos"}]}]}
        """.utf8))

        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.role, .assistant)
        XCTAssertEqual(messages.first?.text, "uno\n\ndos")
    }

    func testAssistantObjectContent() {
        let text = ChatMessageParser.assistantText(
            Fixture.json(#"{"type":"text","text":"sola"}"#)
        )
        XCTAssertEqual(text, "sola")
    }

    func testAssistantReasoningAndToolParts() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json("""
            {"id":"m","type":"assistant","content":[
              {"type":"reasoning","text":"pienso"},
              {"type":"tool","name":"bash","state":{"input":{"command":"ls"}}},
              {"type":"tool","name":"bash","state":{"status":"error","error":{"message":"boom"}}},
              {"type":"tool","name":"bash"}
            ]}
            """)
        ])

        let text = messages.first?.text ?? ""
        XCTAssertTrue(text.contains("Razonamiento: pienso"))
        XCTAssertTrue(text.contains("Herramienta bash: ls"))
        XCTAssertTrue(text.contains("Herramienta bash falló: boom"))
        XCTAssertTrue(text.contains("Herramienta bash"))
    }

    func testSystemShellAndCompaction() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"s","type":"system","text":"aviso"}"#),
            Fixture.json(#"{"id":"sh","type":"shell","command":"ls","output":{"content":"a\nb"}}"#),
            Fixture.json(#"{"id":"c","type":"compaction","summary":"resumen"}"#)
        ])

        XCTAssertEqual(messages.map(\.role), [.system, .tool, .system])
        XCTAssertEqual(messages[0].text, "aviso")
        XCTAssertEqual(messages[1].text, "ls\na\nb")
        XCTAssertEqual(messages[2].text, "Compactación: resumen")
    }

    func testShellOutputAsPlainString() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"sh","type":"shell","command":"pwd","output":"/tmp"}"#)
        ])
        XCTAssertEqual(messages.first?.text, "pwd\n/tmp")
    }

    func testControlAndEmptyMessagesAreDropped() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"a","type":"idle"}"#),
            Fixture.json(#"{"id":"b","type":"agent-switched"}"#),
            Fixture.json(#"{"id":"c","type":"user","text":""}"#),
            Fixture.json(#"{"type":"user","text":"sin id"}"#),
            Fixture.json(#"{"id":"d","type":"assistant","content":[]}"#)
        ])
        XCTAssertTrue(messages.isEmpty)
    }

    func testTimestampFromMilliseconds() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"m","type":"user","text":"x","time":{"created":1700000000000}}"#)
        ])
        XCTAssertEqual(messages.first?.timestamp, Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testMissingTimestampIsNil() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"m","type":"system","text":"x"}"#)
        ])
        XCTAssertNil(messages.first?.timestamp)
    }

    func testInvalidPayloadReturnsNoMessages() {
        XCTAssertTrue(ChatMessageParser.messages(from: Data("nada".utf8)).isEmpty)
    }
}

final class ServerSessionTests: XCTestCase {
    func testParseWithSelectionAndMetadata() throws {
        let session = try XCTUnwrap(ServerSession.parse(Fixture.json("""
        {"id":"ses_1","title":"Login","time":{"updated":1700000000},"agent":"plan",
         "model":{"id":"gpt-5","providerID":"openai","variant":"high"},
         "metadata":{"kind":"terminal"}}
        """)))

        XCTAssertEqual(session.id, "ses_1")
        XCTAssertEqual(session.title, "Login")
        XCTAssertEqual(session.updated, 1_700_000_000)
        XCTAssertEqual(session.selection.agent, "plan")
        XCTAssertEqual(session.selection.model?.id, "gpt-5")
        XCTAssertEqual(session.selection.model?.providerID, "openai")
        XCTAssertEqual(session.selection.model?.variant, "high")
        XCTAssertTrue(session.isTerminalHost)
    }

    func testParseWithoutOptionals() throws {
        let session = try XCTUnwrap(ServerSession.parse(Fixture.json(#"{"id":"ses_2"}"#)))
        XCTAssertNil(session.title)
        XCTAssertEqual(session.updated, 0)
        XCTAssertNil(session.selection.agent)
        XCTAssertNil(session.selection.model)
        XCTAssertFalse(session.isTerminalHost)
    }

    func testParseRequiresID() {
        XCTAssertNil(ServerSession.parse(Fixture.json(#"{"title":"x"}"#)))
    }

    func testSelectionParse() {
        let selection = SessionSelection.parse(Fixture.json(#"{"agent":"build","model":{"id":"m","providerID":"p"}}"#))
        XCTAssertEqual(selection.agent, "build")
        XCTAssertEqual(selection.model?.variant, nil)

        let empty = SessionSelection.parse(Fixture.json("{}"))
        XCTAssertNil(empty.agent)
        XCTAssertNil(empty.model)
    }

    func testPermissionParse() throws {
        let permission = try XCTUnwrap(PermissionRequest.parse(
            Fixture.json(#"{"id":"perm_1","action":"bash","resources":["a","b"],"message":"¿sigo?"}"#),
            sessionID: "ses_1"
        ))

        XCTAssertEqual(permission.id, "perm_1")
        XCTAssertEqual(permission.sessionID, "ses_1")
        XCTAssertEqual(permission.action, "bash")
        XCTAssertEqual(permission.resources, ["a", "b"])
        XCTAssertEqual(permission.message, "¿sigo?")
    }

    func testPermissionDefaultsAndFallbacks() throws {
        let permission = try XCTUnwrap(PermissionRequest.parse(
            Fixture.json(#"{"requestID":"perm_2","sessionID":"ses_9"}"#),
            sessionID: "ses_1"
        ))

        XCTAssertEqual(permission.id, "perm_2")
        XCTAssertEqual(permission.sessionID, "ses_9")
        XCTAssertEqual(permission.action, "acción")
        XCTAssertTrue(permission.resources.isEmpty)
        XCTAssertNil(permission.message)

        XCTAssertNil(PermissionRequest.parse(Fixture.json("{}"), sessionID: "ses_1"))
    }

    func testChatStatusLabels() {
        XCTAssertEqual(ChatStatus.unknown.label, "Sin estado")
        XCTAssertEqual(ChatStatus.idle.label, "En espera")
        XCTAssertEqual(ChatStatus.running.label, "Ejecutando")
        XCTAssertEqual(ChatStatus.awaitingPermission.label, "Pide permiso")
        XCTAssertEqual(ChatStatus.failed("roto").label, "Error: roto")

        XCTAssertTrue(ChatStatus.running.isRunning)
        XCTAssertFalse(ChatStatus.idle.isRunning)
        XCTAssertTrue(ChatStatus.awaitingPermission.isAwaitingPermission)
        XCTAssertFalse(ChatStatus.idle.isAwaitingPermission)
    }
}

final class ServerCatalogTests: XCTestCase {
    func testModelParse() throws {
        let model = try XCTUnwrap(ModelInfo.parse(Fixture.json("""
        {"id":"claude-sonnet-4","modelID":"sonnet","providerID":"anthropic",
         "name":"Claude Sonnet 4","variants":[{"id":"low"},{"id":"high"}],
         "status":"active","enabled":true}
        """)))

        XCTAssertEqual(model.id, "claude-sonnet-4")
        XCTAssertEqual(model.modelID, "sonnet")
        XCTAssertEqual(model.providerID, "anthropic")
        XCTAssertEqual(model.name, "Claude Sonnet 4")
        XCTAssertEqual(model.variants, ["low", "high"])
        XCTAssertTrue(model.isAvailable)
    }

    func testModelVariantsAsStringsAndBlanksDropped() throws {
        let model = try XCTUnwrap(ModelInfo.parse(Fixture.json("""
        {"id":"m","variants":["low","  ","high"]}
        """)))
        XCTAssertEqual(model.variants, ["low", "high"])
    }

    func testModelDefaults() throws {
        let model = try XCTUnwrap(ModelInfo.parse(Fixture.json(#"{"id":"solo"}"#)))
        XCTAssertEqual(model.modelID, "solo")
        XCTAssertEqual(model.name, "solo")
        XCTAssertEqual(model.providerID, "")
        XCTAssertEqual(model.status, "active")
        XCTAssertTrue(model.enabled)
        XCTAssertTrue(model.variants.isEmpty)
    }

    func testModelFallsBackToModelIDAndAvailability() throws {
        let model = try XCTUnwrap(ModelInfo.parse(Fixture.json(#"{"modelID":"m2"}"#)))
        XCTAssertEqual(model.id, "m2")

        let deprecated = try XCTUnwrap(ModelInfo.parse(Fixture.json(#"{"id":"m","status":"deprecated"}"#)))
        XCTAssertFalse(deprecated.isAvailable)

        let disabled = try XCTUnwrap(ModelInfo.parse(Fixture.json(#"{"id":"m","enabled":false}"#)))
        XCTAssertFalse(disabled.isAvailable)

        XCTAssertNil(ModelInfo.parse(Fixture.json(#"{"name":"sin id"}"#)))
    }

    func testModelRefPayload() {
        let ref = ModelRef(id: "gpt-5", providerID: "openai", variant: "high")
        let payload = ref.payload
        XCTAssertEqual(payload["id"] as? String, "gpt-5")
        XCTAssertEqual(payload["providerID"] as? String, "openai")
        XCTAssertEqual(payload["variant"] as? String, "high")

        let plain = ModelRef(id: "gpt-5", providerID: "openai", variant: "").payload
        XCTAssertNil(plain["variant"])
    }

    func testModelRefFromModelAndParse() throws {
        let model = try XCTUnwrap(ModelInfo.parse(Fixture.json(#"{"id":"m","providerID":"p"}"#)))
        XCTAssertEqual(ModelRef(model: model, variant: nil)?.id, "m")
        XCTAssertEqual(ModelRef(model: model, variant: "max")?.variant, "max")

        let empty = ModelInfo(id: "", modelID: "", providerID: "", name: "", variants: [], status: "", enabled: true)
        XCTAssertNil(ModelRef(model: empty, variant: nil))

        XCTAssertEqual(ModelRef.parse(Fixture.json(#"{"id":"m","providerID":"p"}"#))?.providerID, "p")
        XCTAssertNil(ModelRef.parse(Fixture.json(#"{"providerID":"p"}"#)))
        XCTAssertNil(ModelRef.parse(Fixture.json(#"{"id":""}"#)))
        XCTAssertNil(ModelRef.parse(nil))
    }

    func testAgentParseAndSelectability() throws {
        let primary = try XCTUnwrap(AgentInfo.parse(Fixture.json(#"{"id":"build","name":"build","mode":"primary"}"#)))
        XCTAssertTrue(primary.isSelectable)
        XCTAssertEqual(primary.displayName, "build")

        let sub = try XCTUnwrap(AgentInfo.parse(Fixture.json(#"{"id":"explore","mode":"subagent"}"#)))
        XCTAssertFalse(sub.isSelectable)

        let hidden = try XCTUnwrap(AgentInfo.parse(Fixture.json(#"{"id":"x","hidden":true}"#)))
        XCTAssertFalse(hidden.isSelectable)

        let defaults = try XCTUnwrap(AgentInfo.parse(Fixture.json(#"{"id":"plan"}"#)))
        XCTAssertEqual(defaults.mode, "primary")
        XCTAssertEqual(defaults.displayName, "plan")

        let blank = try XCTUnwrap(AgentInfo.parse(Fixture.json(#"{"id":"a","name":"   "}"#)))
        XCTAssertEqual(blank.displayName, "a")

        XCTAssertNil(AgentInfo.parse(Fixture.json(#"{"name":"sin id"}"#)))
    }

    func testSlashCommandParse() throws {
        let command = try XCTUnwrap(SlashCommand.parse(Fixture.json(#"{"name":"/init","description":" Crea AGENTS.md "}"#)))
        XCTAssertEqual(command.name, "init")
        XCTAssertEqual(command.description, "Crea AGENTS.md")
        XCTAssertEqual(command.displayName, "/init")

        let blank = try XCTUnwrap(SlashCommand.parse(Fixture.json(#"{"name":"compact","description":"  "}"#)))
        XCTAssertEqual(blank.name, "compact")
        XCTAssertNil(blank.description)
        XCTAssertEqual(blank.displayName, "/compact")

        XCTAssertNil(SlashCommand.parse(Fixture.json(#"{"name":"/"}"#)))
        XCTAssertNil(SlashCommand.parse(Fixture.json(#"{"description":"x"}"#)))
    }

    func testSlashCommandMatch() {
        let commands = [
            SlashCommand(name: "init", description: nil),
            SlashCommand(name: "compact", description: nil)
        ]

        XCTAssertEqual(SlashCommand.match(draft: "/init ahora", commands: commands)?.name, "init")
        XCTAssertEqual(SlashCommand.match(draft: "  /INIT", commands: commands)?.name, "init")
        XCTAssertEqual(SlashCommand.match(draft: "/compact", commands: commands)?.name, "compact")
        XCTAssertNil(SlashCommand.match(draft: "/iniciar", commands: commands))
        XCTAssertNil(SlashCommand.match(draft: "hola /init", commands: commands))
        XCTAssertNil(SlashCommand.match(draft: "/", commands: commands))
        XCTAssertNil(SlashCommand.match(draft: "sin barra", commands: commands))
    }
}
