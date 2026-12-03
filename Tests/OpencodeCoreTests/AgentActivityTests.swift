import XCTest
@testable import OpencodeCore

/// The turn reducer is tested with server events exactly as they arrive over
/// `/api/event`, with no server and no network.
final class AgentActivityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func apply(
        _ json: String,
        _ activity: inout AgentActivity,
        _ parts: inout [LivePart],
        at time: Date? = nil
    ) {
        guard let event = ServerEvent(json: json) else {
            return XCTFail("evento inválido: \(json)")
        }
        AgentActivityReducer.apply(event, to: &activity, parts: &parts, now: time ?? now)
    }

    func testExecutionStartedClearsThePreviousTurn() {
        var activity = AgentActivity()
        var parts = [LivePart(id: "viejo", kind: .tool, text: "x")]

        apply(#"{"type":"session.execution.started","data":{"sessionID":"s","agent":"build"}}"#,
              &activity, &parts)

        XCTAssertEqual(activity.phase, .starting)
        XCTAssertEqual(activity.agent, "build")
        XCTAssertEqual(activity.startedAt, now)
        XCTAssertTrue(parts.isEmpty)
        XCTAssertTrue(activity.isActive)
    }

    func testStepStartedShowsThinking() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.step.started","data":{"sessionID":"s","agent":"plan","model":{"id":"m","providerID":"p"}}}"#,
              &activity, &parts)

        XCTAssertEqual(activity.phase, .thinking)
        XCTAssertEqual(activity.agent, "plan")
        XCTAssertEqual(activity.model?.id, "m")
    }

    func testTextDeltasAccumulateIntoOnePart() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.text.started","data":{"sessionID":"s","messageID":"m1"}}"#, &activity, &parts)
        apply(#"{"type":"session.text.delta","data":{"sessionID":"s","messageID":"m1","text":"hola "}}"#, &activity, &parts)
        apply(#"{"type":"session.text.delta","data":{"sessionID":"s","messageID":"m1","text":"mundo"}}"#, &activity, &parts)

        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(parts.first?.text, "hola mundo")
        XCTAssertEqual(parts.first?.kind, .text)
        XCTAssertEqual(activity.phase, .writing)
    }

    func testRepeatedChunkIsNotDuplicated() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.text.delta","data":{"text":"lista"}}"#, &activity, &parts)
        apply(#"{"type":"session.text.delta","data":{"text":"lista"}}"#, &activity, &parts)

        XCTAssertEqual(parts.first?.text, "lista")
    }

    func testOlderOrdinalIsIgnored() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.text.delta","data":{"ordinal":2,"text":"dos"}}"#, &activity, &parts)
        apply(#"{"type":"session.text.delta","data":{"ordinal":1,"text":"uno"}}"#, &activity, &parts)

        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(parts.first?.text, "dos")
    }

    func testTextEndedTakesTheWholeText() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.text.delta","data":{"ordinal":0,"text":"uno"}}"#, &activity, &parts)
        apply(#"{"type":"session.text.ended","data":{"ordinal":0,"text":"uno dos"}}"#, &activity, &parts)

        XCTAssertEqual(parts.first?.text, "uno dos")
        XCTAssertEqual(parts.first?.status, .done)
        XCTAssertEqual(parts.first?.isFinal, true)
    }

    func testReasoningKeepsThinking() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.reasoning.delta","data":{"text":"pienso"}}"#, &activity, &parts)

        XCTAssertEqual(activity.phase, .thinking)
        XCTAssertEqual(parts.first?.kind, .reasoning)
    }

    func testToolPreparingThenCalled() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.tool.input.started","data":{"sessionID":"s","tool":"bash","callID":"c1"}}"#,
              &activity, &parts)
        XCTAssertEqual(activity.phase, .preparingTool("bash"))
        XCTAssertEqual(parts.first?.title, "bash")
        XCTAssertEqual(parts.first?.status, .running)

        apply(#"{"type":"session.tool.input.delta","data":{"sessionID":"s","callID":"c1","text":"{\"command\":\"slee"}}"#,
              &activity, &parts)
        XCTAssertTrue(activity.detail.contains("slee"))

        apply(#"{"type":"session.tool.called","data":{"sessionID":"s","tool":"bash","callID":"c1","input":{"command":"sleep 5"}}}"#,
              &activity, &parts)

        XCTAssertEqual(activity.phase, .runningTool("bash"))
        XCTAssertEqual(activity.detail, "$ sleep 5")
        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(parts.first?.text, "$ sleep 5")
    }

    func testToolSuccessClosesTheStep() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.tool.called","data":{"tool":"bash","callID":"c1","input":{"command":"ls"}}}"#,
              &activity, &parts)
        apply(#"{"type":"session.tool.success","data":{"callID":"c1","output":"a\nb"}}"#, &activity, &parts)

        XCTAssertEqual(parts.first?.status, .done)
        XCTAssertEqual(parts.first?.isFinal, true)
        XCTAssertEqual(parts.first?.text.contains("a\nb"), true)
        XCTAssertNil(activity.phase.toolName)
    }

    func testToolFailureCarriesItsMessage() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.tool.called","data":{"tool":"bash","callID":"c1","input":{"command":"ls"}}}"#,
              &activity, &parts)
        apply(#"{"type":"session.tool.failed","data":{"callID":"c1","error":{"message":"boom"}}}"#,
              &activity, &parts)

        XCTAssertEqual(parts.first?.status, .failed("boom"))
        XCTAssertEqual(activity.detail, "boom")
        XCTAssertNil(activity.phase.toolName)
    }

    func testPermissionRaisesAndFallsBack() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.step.started","data":{"agent":"build"}}"#, &activity, &parts)
        apply(#"{"type":"permission.asked","data":{"id":"p1","action":"bash","resources":["rm -rf build"]}}"#,
              &activity, &parts)

        XCTAssertEqual(activity.phase, .waitingPermission("bash"))
        XCTAssertEqual(activity.detail, "rm -rf build")

        apply(#"{"type":"permission.replied","data":{"id":"p1"}}"#, &activity, &parts)
        XCTAssertEqual(activity.phase, .thinking)
    }

    func testFormPhase() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"form.created","data":{"id":"f1","title":"¿Qué proyecto?"}}"#, &activity, &parts)
        XCTAssertEqual(activity.phase, .waitingForm)
        XCTAssertEqual(activity.detail, "¿Qué proyecto?")

        apply(#"{"type":"form.replied","data":{"id":"f1"}}"#, &activity, &parts)
        XCTAssertFalse(activity.phase.isWaitingForm)
    }

    func testRetryKeepsTheAttemptAndTheMoment() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.retry.scheduled","data":{"attempt":2,"delay":5000,"error":{"message":"límite"}}}"#,
              &activity, &parts)

        guard case let .retrying(attempt, at, message) = activity.phase else {
            return XCTFail("la fase debería ser un reintento")
        }
        XCTAssertEqual(attempt, 2)
        XCTAssertEqual(message, "límite")
        XCTAssertEqual(at.timeIntervalSince(now), 5, accuracy: 0.01)
        XCTAssertTrue(activity.isActive)
    }

    func testCompactionPhase() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.compaction.started","data":{}}"#, &activity, &parts)
        XCTAssertEqual(activity.phase, .compacting)

        apply(#"{"type":"session.compaction.delta","data":{"text":"resumiendo"}}"#, &activity, &parts)
        XCTAssertEqual(activity.progress, "resumiendo")

        apply(#"{"type":"session.compaction.ended","data":{}}"#, &activity, &parts)
        XCTAssertNil(activity.progress)
    }

    func testStepEndedCarriesTokensAndFinishes() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply("""
        {"type":"session.step.ended","data":{"tokens":{"input":100,"output":20},"files":["a.swift"]}}
        """, &activity, &parts)

        XCTAssertEqual(activity.tokens, 120)
        XCTAssertEqual(activity.filesChanged, ["a.swift"])
        XCTAssertEqual(activity.phase, .finishing)
    }

    func testExecutionFailedIsTerminal() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.execution.failed","data":{"error":{"message":"sin cuota"}}}"#,
              &activity, &parts)

        XCTAssertEqual(activity.phase, .failed("sin cuota"))
        XCTAssertFalse(activity.isActive)
    }

    func testIdleDropsTheTurn() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.step.started","data":{}}"#, &activity, &parts)
        apply(#"{"type":"session.idle","data":{}}"#, &activity, &parts)

        XCTAssertEqual(activity.phase, .idle)
        XCTAssertFalse(activity.isActive)
    }

    func testUnknownEventOnlyMovesTheClock() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.step.started","data":{}}"#, &activity, &parts)
        let before = activity.signals
        apply(#"{"type":"session.whatever","data":{}}"#, &activity, &parts)

        XCTAssertEqual(activity.signals, before)
        XCTAssertEqual(activity.lastEventAt, now)
    }
}

/// Mixing the thread with the stream: the server message always wins.
final class ChatOverlayTests: XCTestCase {
    private func messages(_ json: String) -> [ChatMessage] {
        ChatMessageParser.messages(from: Data(json.utf8))
    }

    func testOpenMessageTakesTheLiveTool() {
        let server = messages("""
        {"data":[{"id":"m","type":"assistant","time":{"created":1},"content":[
          {"id":"p1","type":"text","text":"voy"}
        ]}]}
        """)

        let live = [
            LivePart(id: "live-text-0", kind: .text, text: "voy"),
            LivePart(id: "c1", kind: .tool, title: "bash", text: "$ sleep 5")
        ]

        let merged = ChatOverlay.merge(server, live: live, active: true)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.blocks.map(\.kind), [.text, .tool])
        XCTAssertEqual(merged.first?.blocks.last?.title, "bash")
        XCTAssertEqual(merged.first?.blocks.last?.status, .running)
    }

    func testTextPartIsNotDuplicated() {
        let server = messages("""
        {"data":[{"id":"m","type":"assistant","time":{"created":1},"content":[
          {"id":"p1","type":"text","text":"uno"}
        ]}]}
        """)

        let live = [LivePart(id: "live-text-0", kind: .text, text: "uno dos")]
        let merged = ChatOverlay.merge(server, live: live, active: true)

        XCTAssertEqual(merged.first?.blocks.count, 1)
        XCTAssertEqual(merged.first?.blocks.first?.body, "uno dos")
    }

    func testFinishedMessageIgnoresTheOverlay() {
        let server = messages("""
        {"data":[{"id":"m","type":"assistant","time":{"created":1,"completed":2},"content":[
          {"id":"p1","type":"text","text":"listo"}
        ]}]}
        """)

        let live = [LivePart(id: "c1", kind: .tool, title: "bash", text: "$ ls")]

        XCTAssertEqual(ChatOverlay.merge(server, live: live, active: true), server)
        XCTAssertTrue(ChatOverlay.isSettled(server))
    }

    func testInactiveTurnShowsOnlyTheServer() {
        let server = messages("""
        {"data":[{"id":"m","type":"assistant","time":{"created":1},"content":[
          {"id":"p1","type":"text","text":"voy"}
        ]}]}
        """)

        let live = [LivePart(id: "c1", kind: .tool, title: "bash", text: "$ ls")]

        XCTAssertEqual(ChatOverlay.merge(server, live: live, active: false), server)
    }

    /// The end notice may arrive before the final message: what the stream
    /// already shows stays instead of vanishing with the turn.
    func testInactiveTurnKeepsTheLiveAnswerUntilTheThreadHasIt() {
        let server = messages("""
        {"data":[{"id":"u","type":"user","text":"hazlo","time":{"created":1}}]}
        """)

        let live = [LivePart(id: "a-text-0", kind: .text, text: "listo")]
        let merged = ChatOverlay.merge(server, live: live, active: false, messageID: "a")

        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.last?.role, .assistant)
        XCTAssertEqual(merged.last?.answer, "listo")
    }

    /// Once the server has it, the thread rules and the stream adds nothing.
    func testSettledThreadWinsOverTheLiveAnswer() {
        let server = messages("""
        {"data":[{"id":"u","type":"user","text":"hazlo","time":{"created":1}},
          {"id":"a","type":"assistant","time":{"created":2,"completed":3},"content":[
            {"type":"text","text":"listo"}
          ]}]}
        """)

        let live = [LivePart(id: "a-text-0", kind: .text, text: "listo de más")]

        XCTAssertEqual(
            ChatOverlay.merge(server, live: live, active: false, messageID: "a"),
            server
        )
    }

    /// The turn ended and the stream missed the notice of a step: the closed
    /// thread rules, and the result is not left under an «execute» still going.
    func testClosedThreadIgnoresTheStreamAtTheEnd() {
        let server = messages("""
        {"data":[{"id":"u","type":"user","text":"hazlo","time":{"created":1}},
          {"id":"m","type":"assistant","time":{"created":2,"completed":3},"content":[
            {"id":"t1","type":"tool","tool":"execute","state":{"status":"completed","input":{"command":"ls"},"output":"a"}},
            {"id":"p1","type":"text","text":"listo"}
          ]}]}
        """)

        let live = [
            LivePart(id: "t1", kind: .tool, title: "execute", text: "$ ls\nb", status: .running)
        ]

        XCTAssertEqual(
            ChatOverlay.merge(server, live: live, active: true, messageID: "m"),
            server
        )
    }

    /// A step the thread already has finished is not added again behind it as
    /// if it were still working.
    func testLiveStepIsNotAddedAgainBehindTheServerStep() {
        let server = messages("""
        {"data":[{"id":"m","type":"assistant","time":{"created":1},"content":[
          {"id":"t1","type":"tool","tool":"execute","state":{"status":"completed","input":{"command":"ls"},"output":"a"}}
        ]}]}
        """)

        let live = [LivePart(id: "t2", kind: .tool, title: "execute", text: "$ ls\nb", status: .running)]
        let merged = ChatOverlay.merge(server, live: live, active: true, messageID: "m")

        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.blocks.count, 1)
        XCTAssertEqual(merged.first?.blocks.first?.body, "$ ls\na")
        XCTAssertFalse(merged.first?.blocks.first?.isRunning ?? true)
    }
}

/// The thread parser: a tool the server is still writing is not a finished step.
final class StreamingToolParserTests: XCTestCase {
    func testStreamingToolIsRunning() throws {
        let messages = ChatMessageParser.messages(from: Data("""
        {"data":[{"id":"m","type":"assistant","time":{"created":1},"content":[
          {"id":"t1","type":"tool","tool":"bash","state":{"status":"streaming","input":"{\\"command\\":\\"bun te"}}
        ]}]}
        """.utf8))

        let block = try XCTUnwrap(messages.first?.blocks.first)
        XCTAssertEqual(block.status, .running)
        XCTAssertTrue(block.isStreaming)
        XCTAssertTrue(block.isRunning)
        XCTAssertFalse(block.isFinished)
        XCTAssertTrue(block.body.contains("bun te"))
    }

    func testCompletedToolIsDone() throws {
        let messages = ChatMessageParser.messages(from: Data("""
        {"data":[{"id":"m","type":"assistant","time":{"created":1,"completed":2},"content":[
          {"id":"t1","type":"tool","tool":"bash","state":{"status":"completed","input":{"command":"ls"}}}
        ]}]}
        """.utf8))

        let block = try XCTUnwrap(messages.first?.blocks.first)
        XCTAssertEqual(block.status, .done)
        XCTAssertEqual(block.body, "$ ls")
    }

    func testPartialInputStringIsShown() throws {
        let messages = ChatMessageParser.messages(from: Data("""
        {"data":[{"id":"m","type":"assistant","time":{"created":1},"content":[
          {"id":"t1","type":"tool","tool":"read","state":{"status":"streaming","input":"{\\"filePath\\":\\"/tmp/a"}}
        ]}]}
        """.utf8))

        let block = try XCTUnwrap(messages.first?.blocks.first)
        XCTAssertTrue(block.body.contains("/tmp/a"))
    }

    func testToolWithoutKnownStatusInAnOpenMessageIsRunning() throws {
        let messages = ChatMessageParser.messages(from: Data("""
        {"data":[{"id":"m","type":"assistant","time":{"created":1},"content":[
          {"id":"t1","type":"tool","tool":"bash","state":{"input":{"command":"ls"}}}
        ]}]}
        """.utf8))

        XCTAssertEqual(messages.first?.blocks.first?.status, .running)
    }
}
