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

    func testPromptComesBeforeTheAnswerWhenTimesMatch() {
        // The server may return the answer glued to the same time as the prompt;
        // prompt; the thread is sorted by time and, if they match, the prompt goes first.
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"a","type":"assistant","content":[{"type":"text","text":"listo"}],"time":{"created":2000}}"#),
            Fixture.json(#"{"id":"u","type":"user","text":"hazlo","time":{"created":2000}}"#)
        ])

        XCTAssertEqual(messages.map(\.role), [.user, .assistant])
    }

    func testServerOrderNewestFirstIsReversed() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"a2","type":"assistant","content":[{"type":"text","text":"dos"}],"time":{"created":3000}}"#),
            Fixture.json(#"{"id":"u2","type":"user","text":"segundo","time":{"created":2000}}"#),
            Fixture.json(#"{"id":"a1","type":"assistant","content":[{"type":"text","text":"uno"}],"time":{"created":1000}}"#)
        ])

        XCTAssertEqual(messages.map(\.id), ["a1", "u2", "a2"])
    }

    func testMessagesWithoutTimeKeepTheirPlace() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"u","type":"user","text":"hola"}"#),
            Fixture.json(#"{"id":"a","type":"assistant","content":[{"type":"text","text":"voy"}]}"#)
        ])

        XCTAssertEqual(messages.map(\.id), ["u", "a"])
    }

    func testAssistantBlocksSplitProcessAndAnswer() throws {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json("""
            {"id":"m","type":"assistant","time":{"created":1,"completed":2},"content":[
              {"id":"p1","type":"reasoning","text":"pienso"},
              {"id":"p2","type":"tool","tool":"bash","state":{"status":"completed","input":{"command":"ls"},"output":"a"}},
              {"id":"p3","type":"text","text":"hecho"}
            ]}
            """)
        ])

        let message = try XCTUnwrap(messages.first)
        XCTAssertEqual(message.blocks.map(\.kind), [.reasoning, .tool, .text])
        XCTAssertEqual(message.answer, "hecho")
        XCTAssertEqual(message.steps.count, 2)
        XCTAssertEqual(message.blocks[1].title, "bash")
        XCTAssertTrue(message.blocks[1].body.contains("$ ls"))
        XCTAssertTrue(message.blocks[1].body.contains("a"))
        XCTAssertTrue(message.isFinished)
        XCTAssertFalse(message.hasRunningStep)
    }

    func testRunningToolIsKeptAsAnOpenStep() throws {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json("""
            {"id":"m","type":"assistant","content":[
              {"type":"tool","tool":"bash","state":{"status":"running","input":{"command":"bun test"}}}
            ]}
            """)
        ])

        let message = try XCTUnwrap(messages.first)
        XCTAssertEqual(message.role, .assistant)
        XCTAssertEqual(message.blocks.first?.status, .running)
        XCTAssertTrue(message.hasRunningStep)
        XCTAssertFalse(message.isFinished)
        XCTAssertEqual(message.steps.count, 1)
        XCTAssertTrue(message.answer.isEmpty)
    }

    func testFailedToolCarriesItsMessage() throws {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json("""
            {"id":"m","type":"assistant","content":[
              {"type":"tool","tool":"bash","state":{"status":"error","error":{"message":"boom"}}}
            ]}
            """)
        ])

        let block = try XCTUnwrap(messages.first?.blocks.first)
        XCTAssertEqual(block.status, .failed("boom"))
        XCTAssertTrue(block.isFailed)
        XCTAssertTrue(block.isFinished)
    }

    func testShellMessageBecomesAFinishedBlock() throws {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"sh","type":"shell","command":"ls","output":{"content":"a"}}"#)
        ])

        let block = try XCTUnwrap(messages.first?.blocks.first)
        XCTAssertEqual(block.kind, .shell)
        XCTAssertEqual(block.body, "ls\na")
        XCTAssertTrue(block.isFinished)
    }
}

final class ChatRunStateTests: XCTestCase {
    func testTurnIsFinishedWhenTheAgentClosedItsMessage() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"u","type":"user","text":"hazlo","time":{"created":1}}"#),
            Fixture.json(#"{"id":"a","type":"assistant","content":[{"type":"text","text":"listo"}],"time":{"created":2,"completed":3}}"#)
        ])

        XCTAssertTrue(ChatRunState.isFinished(messages))
    }

    func testTurnIsRunningWhileTheAgentMessageIsOpen() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"a","type":"assistant","content":[{"type":"text","text":"voy"}],"time":{"created":2}}"#)
        ])

        XCTAssertFalse(ChatRunState.isFinished(messages))
    }

    func testTurnIsRunningWhileAToolIsInFlight() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"u","type":"user","text":"hazlo","time":{"created":1}}"#),
            Fixture.json("""
            {"id":"a","type":"assistant","time":{"created":2},"content":[
              {"type":"tool","tool":"bash","state":{"status":"running","input":{"command":"bun test"}}}
            ]}
            """)
        ])

        XCTAssertFalse(ChatRunState.isFinished(messages))
    }

    func testPromptWithoutAnswerIsNotFinished() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"u","type":"user","text":"hazlo","time":{"created":1}}"#)
        ])

        XCTAssertFalse(ChatRunState.isFinished(messages))
    }

    func testEmptyTranscriptIsNotFinished() {
        XCTAssertFalse(ChatRunState.isFinished([]))
    }

    /// A message that has arrived with nothing written yet does not close the
    /// turn: the chat was left «en espera» with no answer to show.
    func testClosedMessageWithoutAnswerIsNotFinished() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"u","type":"user","text":"hazlo","time":{"created":1}}"#),
            Fixture.json(#"{"id":"a","type":"assistant","content":[],"time":{"created":2,"completed":3}}"#)
        ])

        XCTAssertFalse(ChatRunState.isFinished(messages))
        XCTAssertFalse(ChatRunState.hasResult(messages))
    }

    /// A turn that only ran a tool is a result too.
    func testTurnWithAToolOnlyIsFinished() throws {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"u","type":"user","text":"hazlo","time":{"created":1}}"#),
            Fixture.json("""
            {"id":"a","type":"assistant","time":{"created":2,"completed":3},"content":[
              {"type":"tool","tool":"bash","state":{"status":"completed","input":{"command":"ls"},"output":"a"}}
            ]}
            """)
        ])

        XCTAssertTrue(ChatRunState.hasResult(messages))
        XCTAssertTrue(ChatRunState.isFinished(messages))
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
         "status":"active","enabled":true,"limit":{"context":200000,"output":8192}}
        """)))

        XCTAssertEqual(model.id, "claude-sonnet-4")
        XCTAssertEqual(model.modelID, "sonnet")
        XCTAssertEqual(model.providerID, "anthropic")
        XCTAssertEqual(model.name, "Claude Sonnet 4")
        XCTAssertEqual(model.variants, ["low", "high"])
        XCTAssertEqual(model.contextLimit, 200_000)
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
        XCTAssertNil(model.contextLimit)
        XCTAssertNil(ModelInfo.parse(Fixture.json(#"{"id":"m","limit":{"context":0}}"#))?.contextLimit)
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
        XCTAssertTrue(sub.isVisible)
        XCTAssertTrue(sub.isSubagent)

        let hidden = try XCTUnwrap(AgentInfo.parse(Fixture.json(#"{"id":"x","hidden":true}"#)))
        XCTAssertFalse(hidden.isSelectable)
        XCTAssertFalse(hidden.isVisible)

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


final class ChatCompactionTests: XCTestCase {
    func testRunningCompactionIsShownWhileItSummarises() throws {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"u","type":"user","text":"compacta","time":{"created":1}}"#),
            Fixture.json("""
            {"id":"c","type":"compaction","status":"running","reason":"manual",
             "summary":"","time":{"created":2}}
            """)
        ])

        let message = try XCTUnwrap(messages.last)
        XCTAssertEqual(message.role, .system)
        XCTAssertEqual(message.compaction, .running)
        XCTAssertEqual(message.blocks.first?.status, .running)
        XCTAssertFalse(message.isFinished)
        XCTAssertFalse(ChatRunState.isFinished(messages))
        XCTAssertEqual(message.text, "Compactando la conversación…")
    }

    func testFailedCompactionSaysWhy() throws {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json("""
            {"id":"c","type":"compaction","status":"failed","reason":"manual",
             "error":{"type":"provider","message":"sin cuota"},"time":{"created":2}}
            """)
        ])

        let message = try XCTUnwrap(messages.first)
        XCTAssertEqual(message.compaction, .failed("sin cuota"))
        XCTAssertEqual(message.blocks.first?.status, .failed("sin cuota"))
        XCTAssertEqual(message.blocks.first?.body, "La compactación falló: sin cuota")
        XCTAssertEqual(message.text, "La compactación falló: sin cuota")
    }

    func testCompletedCompactionWithoutSummaryStillShows() throws {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"c","type":"compaction","status":"completed","reason":"manual","summary":"","time":{"created":2}}"#)
        ])

        let message = try XCTUnwrap(messages.first)
        XCTAssertEqual(message.compaction, .completed)
        XCTAssertEqual(message.text, "Conversación compactada")
    }

    func testFinishedCompactionEndsTheTurn() {
        let messages = ChatMessageParser.messages(from: [
            Fixture.json(#"{"id":"u","type":"user","text":"hazlo","time":{"created":1}}"#),
            Fixture.json(#"{"id":"a","type":"assistant","content":[{"type":"text","text":"listo"}],"time":{"created":2,"completed":3}}"#),
            Fixture.json(#"{"id":"c","type":"compaction","status":"completed","reason":"manual","summary":"resumen","time":{"created":4}}"#)
        ])

        XCTAssertTrue(ChatRunState.isFinished(messages))
    }
}


final class ChatContextTests: XCTestCase {
    func testUsedTokensComeFromTheLastTurn() {
        let values = [
            Fixture.json(#"{"id":"u","type":"user","text":"hazlo","time":{"created":1}}"#),
            Fixture.json("""
            {"id":"a","type":"assistant","content":[{"type":"text","text":"listo"}],
             "time":{"created":2,"completed":3},
             "tokens":{"input":1000,"output":250,"reasoning":10,"cache":{"read":3000,"write":500}}}
            """)
        ]

        XCTAssertEqual(ChatContextReader.usedTokens(from: values), 4_250)
    }

    func testCompactionRestartsTheContext() {
        let values = [
            Fixture.json("""
            {"id":"a1","type":"assistant","content":[{"type":"text","text":"antes"}],
             "time":{"created":2,"completed":3},
             "tokens":{"input":90000,"output":1000,"reasoning":0,"cache":{"read":0,"write":0}}}
            """),
            Fixture.json("""
            {"id":"c","type":"compaction","status":"completed","reason":"manual",
             "summary":"resumen","time":{"created":5}}
            """),
            Fixture.json("""
            {"id":"a2","type":"assistant","content":[{"type":"text","text":"después"}],
             "time":{"created":6,"completed":7},
             "tokens":{"input":10,"output":2,"reasoning":0,"cache":{"read":0,"write":0}}}
            """)
        ]

        XCTAssertEqual(ChatContextReader.usedTokens(from: values), 12)
    }

    func testRightAfterCompactingTheSummaryIsEstimated() {
        let summary = String(repeating: "a", count: 400)
        let values = [
            Fixture.json(#"{"id":"c","type":"compaction","status":"completed","reason":"manual","summary":"\#(summary)","time":{"created":5}}"#)
        ]

        XCTAssertEqual(ChatContextReader.usedTokens(from: values), 100)
    }

    func testWithoutTokensThereIsNothingToShow() {
        let values = [Fixture.json(#"{"id":"u","type":"user","text":"hola","time":{"created":1}}"#)]
        XCTAssertNil(ChatContextReader.usedTokens(from: values))
        XCTAssertNil(ChatContextReader.usedTokens(from: []))
    }

    func testUsageRemainingAndPercent() {
        let usage = ChatContextUsage(used: 50_000, limit: 200_000)
        XCTAssertEqual(usage.remaining, 150_000)
        XCTAssertEqual(usage.percent, 25)

        let full = ChatContextUsage(used: 260_000, limit: 200_000)
        XCTAssertEqual(full.remaining, 0)
        XCTAssertEqual(full.percent, 100)

        let unknown = ChatContextUsage(used: 10, limit: nil)
        XCTAssertNil(unknown.remaining)
        XCTAssertNil(unknown.percent)
    }

    func testShortNumbers() {
        withLanguage(.spanish) {
            XCTAssertEqual(ChatContextUsage.short(816), "816")
            XCTAssertEqual(ChatContextUsage.short(24_300), "24,3k")
            XCTAssertEqual(ChatContextUsage.short(200_000), "200k")
        }

        withLanguage(.english) {
            XCTAssertEqual(ChatContextUsage.short(24_300), "24.3k")
        }
    }
}
