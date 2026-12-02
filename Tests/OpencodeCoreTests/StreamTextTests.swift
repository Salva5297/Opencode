import XCTest
@testable import OpencodeCore

/// The turn is built piece by piece: every delta is added in place so a long
/// answer does not copy the whole text on each one, and what the activity bar
/// and the steps show is cut to a bounded window, because a tool's output can
/// reach megabytes. These tests check that the in-place rule is exactly the one
/// `merge` applies and that the slices stay bounded.
final class StreamTextTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func apply(
        _ json: String,
        _ activity: inout AgentActivity,
        _ parts: inout [LivePart]
    ) {
        guard let event = ServerEvent(json: json) else {
            return XCTFail("evento inválido: \(json)")
        }
        AgentActivityReducer.apply(event, to: &activity, parts: &parts, now: now)
    }

    func testAppendMatchesMerge() {
        let pairs: [(String, String)] = [
            ("", ""),
            ("", "hola"),
            ("hola", ""),
            ("hola", " mundo"),
            ("hola", "hola"),
            ("hola", "hola mundo"),
            ("hola mundo", " mundo"),
            ("uno\ndos", "tres")
        ]

        for (existing, chunk) in pairs {
            var text = existing
            AgentActivityReducer.append(chunk, to: &text)
            XCTAssertEqual(
                text,
                AgentActivityReducer.merge(existing, chunk),
                "añadir «\(chunk)» a «\(existing)»"
            )
        }
    }

    func testDeltasAreGatheredInOrder() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.text.started","data":{"sessionID":"s","messageID":"m1"}}"#,
              &activity, &parts)
        apply(#"{"type":"session.text.delta","data":{"sessionID":"s","messageID":"m1","delta":"Hola"}}"#,
              &activity, &parts)
        apply(#"{"type":"session.text.delta","data":{"sessionID":"s","messageID":"m1","delta":", "}}"#,
              &activity, &parts)
        apply(#"{"type":"session.text.delta","data":{"sessionID":"s","messageID":"m1","delta":"mundo"}}"#,
              &activity, &parts)

        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(parts.first?.text, "Hola, mundo")
        XCTAssertEqual(parts.first?.status, .running)
    }

    func testRepeatedDeltaIsNotAddedTwice() {
        var activity = AgentActivity()
        var parts: [LivePart] = []

        apply(#"{"type":"session.text.delta","data":{"sessionID":"s","messageID":"m","delta":"eco"}}"#,
              &activity, &parts)
        apply(#"{"type":"session.text.delta","data":{"sessionID":"s","messageID":"m","delta":"eco"}}"#,
              &activity, &parts)

        XCTAssertEqual(parts.first?.text, "eco")
    }

    func testTailKeepsTheLastLinesOfAHugeOutput() {
        let lines = (1...5_000).map { "línea \($0)" }
        let text = lines.joined(separator: "\n")

        let tail = ToolPresentation.tail(text, lines: 12)
        let kept = tail.split(separator: "\n", omittingEmptySubsequences: false)

        XCTAssertEqual(kept.count, 12)
        XCTAssertEqual(kept.last.map(String.init), "línea 5000")
    }

    func testTailKeepsAShortOutputWhole() {
        let text = "uno\ndos\ntres"
        XCTAssertEqual(ToolPresentation.tail(text, lines: 12), text)
        XCTAssertEqual(ToolPresentation.tail(text, lines: 0), "")
    }

    func testCollapsedHeadStaysBounded() {
        let text = String(repeating: "visor ubicuo\n", count: 2_000)
        let head = ToolPresentation.collapsedHead(text, limit: 400)

        XCTAssertLessThanOrEqual(head.utf8.count, 400)
        XCTAssertTrue(head.hasPrefix("visor ubicuo"))
    }

    func testCollapsedHeadKeepsAShortInput() {
        let text = "{\n  \"command\": \"ls\"\n}"
        XCTAssertEqual(
            ToolPresentation.collapsedHead(text, limit: 400),
            ToolPresentation.collapsed(text)
        )
    }
}
