import XCTest
@testable import OpencodeCore

final class TabTests: XCTestCase {
    func testRoundTrip() throws {
        let tabs: [Tab] = [
            .chat(sessionID: "ses_1"),
            .terminal(ptyID: "pty_1", cwd: "/tmp"),
            .browser(url: "http://192.168.1.10:3000", title: "REST"),
            .file(path: "Sources/App.swift", directory: "/Users/ana/proyecto")
        ]

        for tab in tabs {
            let data = try JSONEncoder().encode(tab)
            XCTAssertEqual(try JSONDecoder().decode(Tab.self, from: data), tab)
        }
    }

    func testDecodesOlderPayloadWithoutOptionalKeys() throws {
        let browser = try JSONDecoder().decode(
            Tab.self,
            from: Data(#"{"kind":"browser","url":"http://x"}"#.utf8)
        )
        XCTAssertEqual(browser, .browser(url: "http://x", title: ""))

        let terminal = try JSONDecoder().decode(
            Tab.self,
            from: Data(#"{"kind":"terminal","ptyID":"pty_1"}"#.utf8)
        )
        XCTAssertEqual(terminal, .terminal(ptyID: "pty_1", cwd: ""))

        let file = try JSONDecoder().decode(
            Tab.self,
            from: Data(#"{"kind":"file","path":"a.swift"}"#.utf8)
        )
        XCTAssertEqual(file, .file(path: "a.swift", directory: ""))
    }

    func testDecodingUnknownKindThrows() {
        XCTAssertThrowsError(
            try JSONDecoder().decode(Tab.self, from: Data(#"{"kind":"dibujo"}"#.utf8))
        )
    }

    func testKindAndIcon() {
        XCTAssertEqual(Tab.chat(sessionID: "a").kind, .chat)
        XCTAssertEqual(Tab.terminal(ptyID: "a", cwd: "").kind, .terminal)
        XCTAssertEqual(Tab.browser(url: "http://x", title: "").kind, .browser)
        XCTAssertEqual(Tab.file(path: "a", directory: "").kind, .file)

        let icons = [
            Tab.chat(sessionID: "a").iconName,
            Tab.terminal(ptyID: "a", cwd: "").iconName,
            Tab.browser(url: "http://x", title: "").iconName,
            Tab.file(path: "a", directory: "").iconName
        ]
        XCTAssertEqual(Set(icons).count, 4)
        XCTAssertEqual(TabKind.chat.label, "Chat")
        XCTAssertEqual(TabKind.file.label, "Archivo")
    }

    func testAccessorsOnlyMatchTheirCase() {
        let chat = Tab.chat(sessionID: "ses_1")
        XCTAssertEqual(chat.chatSessionID, "ses_1")
        XCTAssertNil(chat.terminalPtyID)
        XCTAssertNil(chat.terminalCwd)

        let terminal = Tab.terminal(ptyID: "pty_1", cwd: "/tmp")
        XCTAssertEqual(terminal.terminalPtyID, "pty_1")
        XCTAssertEqual(terminal.terminalCwd, "/tmp")
        XCTAssertNil(terminal.chatSessionID)

        let file = Tab.file(path: "a.swift", directory: "/repo")
        XCTAssertNil(file.chatSessionID)
        XCTAssertNil(file.terminalPtyID)
        XCTAssertNil(file.terminalCwd)
    }

    func testEqualityAndHashing() {
        XCTAssertEqual(Tab.chat(sessionID: "a"), Tab.chat(sessionID: "a"))
        XCTAssertNotEqual(Tab.chat(sessionID: "a"), Tab.chat(sessionID: "b"))
        XCTAssertEqual(Set([Tab.chat(sessionID: "a"), .chat(sessionID: "a")]).count, 1)
    }

    func testTabItemRoundTrip() throws {
        let item = TabItem(tab: .chat(sessionID: "ses_1"), titleOverride: "Login")
        let data = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(TabItem.self, from: data)

        XCTAssertEqual(decoded.id, item.id)
        XCTAssertEqual(decoded.tab, item.tab)
        XCTAssertEqual(decoded.titleOverride, "Login")
        XCTAssertNil(decoded.customTitle)
    }

    func testTabItemKeepsTheUsersOwnTitle() throws {
        let item = TabItem(
            tab: .chat(sessionID: "ses_1"),
            titleOverride: "Login",
            customTitle: "Mi login"
        )
        let decoded = try JSONDecoder().decode(TabItem.self, from: JSONEncoder().encode(item))

        XCTAssertEqual(decoded.customTitle, "Mi login")
        XCTAssertEqual(decoded.titleOverride, "Login")
    }

    func testTabItemDecodesWorkspaceWithoutCustomTitle() throws {
        let json = """
        {"id":"\(UUID().uuidString)","tab":{"kind":"chat","sessionID":"ses_1"},"titleOverride":"Login"}
        """
        let item = try JSONDecoder().decode(TabItem.self, from: Data(json.utf8))

        XCTAssertNil(item.customTitle)
        XCTAssertEqual(item.titleOverride, "Login")
    }
}

final class WorkspaceTests: XCTestCase {
    func testStateRoundTripKeepsOrderAndActiveTab() throws {
        let first = TabItem(tab: .chat(sessionID: "a"))
        let second = TabItem(tab: .terminal(ptyID: "b", cwd: "/tmp"))
        let state = WorkspaceState(
            tabs: [first, second],
            activeTabID: second.id,
            splitTabID: first.id,
            bottomTabID: nil
        )

        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WorkspaceState.self, from: data)

        XCTAssertEqual(decoded.tabs.map(\.tab), state.tabs.map(\.tab))
        XCTAssertEqual(decoded.activeTabID, second.id)
        XCTAssertEqual(decoded.splitTabID, first.id)
        XCTAssertNil(decoded.bottomTabID)
    }

    func testStorageUsesPerServerKeys() {
        let id = UUID()
        XCTAssertEqual(WorkspaceStorage.key(for: nil), "opencode.workspace.v1")
        XCTAssertEqual(WorkspaceStorage.key(for: id), "opencode.workspace.\(id.uuidString)")
    }

    func testStorageSaveLoadAndRemove() {
        let defaults = Fixture.defaults()
        let id = UUID()
        let state = WorkspaceState(tabs: [TabItem(tab: .chat(sessionID: "ses_1"))])

        XCTAssertNil(WorkspaceStorage.load(for: id, defaults: defaults))

        WorkspaceStorage.save(state, for: id, defaults: defaults)
        XCTAssertEqual(WorkspaceStorage.load(for: id, defaults: defaults)?.tabs.count, 1)

        WorkspaceStorage.remove(for: id, defaults: defaults)
        XCTAssertNil(WorkspaceStorage.load(for: id, defaults: defaults))
    }

    func testWorkspacesDoNotLeakBetweenServers() {
        let defaults = Fixture.defaults()
        let one = UUID()
        let two = UUID()

        WorkspaceStorage.save(WorkspaceState(tabs: [TabItem(tab: .chat(sessionID: "uno"))]), for: one, defaults: defaults)
        WorkspaceStorage.save(WorkspaceState(tabs: [TabItem(tab: .chat(sessionID: "dos"))]), for: two, defaults: defaults)

        XCTAssertEqual(WorkspaceStorage.load(for: one, defaults: defaults)?.tabs.first?.tab, .chat(sessionID: "uno"))
        XCTAssertEqual(WorkspaceStorage.load(for: two, defaults: defaults)?.tabs.first?.tab, .chat(sessionID: "dos"))
    }
}
