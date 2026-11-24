import XCTest
@testable import OpencodeCore

final class TerminalKeyTableTests: XCTestCase {
    func testControlKeysGoToThePTY() {
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "c", control: true)), "\u{03}")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "d", control: true)), "\u{04}")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "a", control: true)), "\u{01}")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "z", control: true)), "\u{1A}")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "l", control: true)), "\u{0C}")
    }

    func testCommandKClearsTheScreen() {
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "k", command: true)), "\u{0C}")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "k", command: true)), "\u{0C}")
    }

    func testSpecialKeys() {
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "tab")), "\t")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "esc")), "\u{1B}")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "enter")), "\r")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "delete")), "\u{7F}")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "up")), "\u{1B}[A")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "down")), "\u{1B}[B")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "right")), "\u{1B}[C")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "left")), "\u{1B}[D")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "home")), "\u{1B}[H")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "end")), "\u{1B}[F")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "page up")), "\u{1B}[5~")
        XCTAssertEqual(TerminalKeyTable.sequence(for: .init(key: "page down")), "\u{1B}[6~")
    }

    func testUnmappedChordIsNotSent() {
        XCTAssertNil(TerminalKeyTable.sequence(for: .init(key: "q", option: true)))
        XCTAssertNil(TerminalKeyTable.sequence(for: .init(key: "hola")))
    }

    func testFunctionKeys() {
        XCTAssertEqual(TerminalKeyTable.functionKey(1), "\u{1B}OP")
        XCTAssertEqual(TerminalKeyTable.functionKey(4), "\u{1B}OS")
        XCTAssertEqual(TerminalKeyTable.functionKey(5), "\u{1B}[15~")
        XCTAssertEqual(TerminalKeyTable.functionKey(12), "\u{1B}[24~")
        XCTAssertNil(TerminalKeyTable.functionKey(0))
        XCTAssertNil(TerminalKeyTable.functionKey(13))
    }

    func testHardwareChordsAreUnique() {
        let chords = TerminalKeyTable.hardwareChords
        XCTAssertEqual(Set(chords).count, chords.count)
        XCTAssertTrue(chords.contains(.init(key: "c", control: true)))
        XCTAssertTrue(chords.contains(.init(key: "k", command: true)))
    }

    func testKeyboardSequenceLettersAndShift() {
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "a")), "a")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "A")), "a")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "1", shift: true)), "!")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "2", shift: true)), "@")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "/", shift: true)), "?")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "q", shift: true)), "q")
    }

    func testKeyboardSequenceMeta() {
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "b", option: true)), "\u{1B}b")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "b", command: true)), "\u{1B}b")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "b", control: true)), "\u{02}")
    }

    func testKeyboardSequenceSpecialKeys() {
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "tab")), "\t")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "tab", shift: true)), "\u{1B}[Z")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "escape")), "\u{1B}")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "return")), "\r")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "backspace")), "\u{7F}")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "space")), " ")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "up")), "\u{1B}[A")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "f1")), "\u{1B}OP")
        XCTAssertEqual(TerminalKeyTable.keyboardSequence(for: .init(key: "f12")), "\u{1B}[24~")
    }

    func testKeyboardSequenceRejectsUnknownKeys() {
        XCTAssertNil(TerminalKeyTable.keyboardSequence(for: .init(key: "f13")))
        XCTAssertNil(TerminalKeyTable.keyboardSequence(for: .init(key: "hola")))
    }

    func testControlKeyMapCoversSymbols() {
        XCTAssertEqual(TerminalKeyTable.controlKeys["@"], "\u{0}")
        XCTAssertEqual(TerminalKeyTable.controlKeys["["], "\u{1B}")
        XCTAssertEqual(TerminalKeyTable.controlKeys["?"], "\u{7F}")
        XCTAssertEqual(TerminalKeyTable.controlKeys["8"], "\u{7F}")
    }
}

final class PtyModelTests: XCTestCase {
    func testParseDefaults() throws {
        let info = try XCTUnwrap(PtyInfo.parse(Fixture.json(#"{"id":"pty_1"}"#)))
        XCTAssertEqual(info.id, "pty_1")
        XCTAssertEqual(info.title, "Terminal")
        XCTAssertEqual(info.cwd, "")
        XCTAssertEqual(info.status, "running")
        XCTAssertNil(info.exitCode)
        XCTAssertTrue(info.isRunning)
    }

    func testParseFinishedProcess() throws {
        let info = try XCTUnwrap(PtyInfo.parse(Fixture.json("""
        {"id":"pty_persistent_1","title":"repo","cwd":"/repo","status":"exited","exitCode":2}
        """)))
        XCTAssertFalse(info.isRunning)
        XCTAssertEqual(info.exitCode, 2)
        XCTAssertEqual(info.backend, .persistent)
    }

    func testParseListFromWrapperAndBareArray() {
        let wrapped = PtyInfo.parseList(Fixture.json(#"{"data":[{"id":"a"},{"id":"b"}]}"#))
        XCTAssertEqual(wrapped.map(\.id), ["a", "b"])

        let bare = PtyInfo.parseList(Fixture.json(#"[{"id":"c"}]"#))
        XCTAssertEqual(bare.map(\.id), ["c"])

        XCTAssertTrue(PtyInfo.parseList(Fixture.json("{}")).isEmpty)
    }

    func testParseListSkipsEntriesWithoutID() {
        let list = PtyInfo.parseList(Fixture.json(#"{"data":[{"title":"sin id"},{"id":"ok"}]}"#))
        XCTAssertEqual(list.map(\.id), ["ok"])
    }

    func testBackendDetection() {
        XCTAssertEqual(TerminalBackend.detect(ptyID: "pty_persistent_123"), .persistent)
        XCTAssertEqual(TerminalBackend.detect(ptyID: "pty_2094"), .classic)
        XCTAssertTrue(TerminalBackend.persistent.isPersistent)
        XCTAssertFalse(TerminalBackend.classic.isPersistent)
    }

    func testControlFrameAttached() {
        let control = PtyControl.parse("""
        {"type":"attached","info":{"id":"pty_persistent_1","title":"x","cwd":"/tmp","status":"running"},
         "replay":{"requestedOffset":0,"availableOffset":0,"endOffset":80,"truncated":false}}
        """)

        guard case .attached(let info, let endOffset) = control else {
            return XCTFail("No se leyó el frame «attached»")
        }
        XCTAssertEqual(info?.id, "pty_persistent_1")
        XCTAssertEqual(endOffset, 80)
    }

    func testControlFrameExitedAndUnknown() {
        XCTAssertEqual(PtyControl.parse(#"{"type":"exited","exitCode":2,"finalOffset":118}"#), .exited(2))
        XCTAssertEqual(PtyControl.parse(#"{"type":"controller_changed","generation":3}"#), .unknown("controller_changed"))
        XCTAssertEqual(PtyControl.parse(#"{"type":"exited"}"#), .exited(nil))
    }

    func testControlFrameInvalid() {
        XCTAssertNil(PtyControl.parse("no es json"))
        XCTAssertNil(PtyControl.parse(#"{"no":"type"}"#))
    }
}
