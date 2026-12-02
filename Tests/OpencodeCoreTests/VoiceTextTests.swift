import XCTest
@testable import OpencodeCore

/// What dictation writes in the composer: the recognizer returns the prompt
/// with its own line breaks and its own spacing, and it has to end up joined
/// to what was already written, with no word stuck to the previous one.
final class VoiceTextTests: XCTestCase {
    func testCleanedKeepsOneLineAndCollapsesSpaces() {
        XCTAssertEqual(VoiceText.cleaned("Add  rate\nlimits\tto login\r\n"), "Add rate limits to login")
        XCTAssertEqual(VoiceText.cleaned("\n\n  \t\n"), "")
        XCTAssertEqual(VoiceText.cleaned("Abre la terminal"), "Abre la terminal")
    }

    func testInsertOnEmptyDraftIsTheTranscript() {
        XCTAssertEqual(VoiceText.insert("Add rate limiting", into: ""), "Add rate limiting")
        XCTAssertEqual(VoiceText.insert("  \n ", into: ""), "")
    }

    func testInsertLeavesTheDraftUntouchedWhenThereIsNoTranscript() {
        XCTAssertEqual(VoiceText.insert("", into: "Write tests"), "Write tests")
        XCTAssertEqual(VoiceText.insert(" \n ", into: "Write tests"), "Write tests")
    }

    func testInsertJoinsWordsWithOneSpace() {
        XCTAssertEqual(
            VoiceText.insert("and cover it with tests", into: "Add rate limiting"),
            "Add rate limiting and cover it with tests"
        )
        XCTAssertEqual(
            VoiceText.insert("and cover it", into: "Add rate limiting "),
            "Add rate limiting and cover it"
        )
        XCTAssertEqual(
            VoiceText.insert("línea nueva", into: "Primera\n"),
            "Primera\nlínea nueva"
        )
    }

    func testInsertNeverBreaksAWordInTwo() {
        XCTAssertEqual(VoiceText.insert("tests", into: "Add"), "Add tests")
        XCTAssertEqual(VoiceText.insert("tests", into: "Add "), "Add tests")
    }
}
