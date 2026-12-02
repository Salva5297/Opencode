import XCTest
@testable import OpencodeCore

final class EventRouterTests: XCTestCase {
    func testSessionIDShapes() {
        let cases: [(String, String)] = [
            (#"{"sessionID":"ses_1"}"#, "ses_1"),
            (#"{"data":{"sessionID":"ses_2"}}"#, "ses_2"),
            (#"{"data":{"session":{"id":"ses_3"}}}"#, "ses_3"),
            (#"{"data":{"info":{"id":"ses_4"}}}"#, "ses_4"),
            (#"{"data":{"session":{"info":{"id":"ses_5"}}}}"#, "ses_5"),
            (#"{"properties":{"sessionID":"ses_6"}}"#, "ses_6")
        ]

        for (json, expected) in cases {
            XCTAssertEqual(EventRouter.sessionID(in: Fixture.json(json)), expected, "para \(json)")
        }
    }

    func testSessionIDAbsent() {
        XCTAssertNil(EventRouter.sessionID(in: Fixture.json(#"{"data":{}}"#)))
        XCTAssertNil(EventRouter.sessionID(in: Fixture.json("[1,2]")))
    }

    func testPtyIDShapes() {
        XCTAssertEqual(EventRouter.ptyID(in: Fixture.json(#"{"ptyID":"pty_1"}"#)), "pty_1")
        XCTAssertEqual(EventRouter.ptyID(in: Fixture.json(#"{"data":{"ptyID":"pty_2"}}"#)), "pty_2")
        XCTAssertEqual(EventRouter.ptyID(in: Fixture.json(#"{"data":{"pty":{"id":"pty_3"}}}"#)), "pty_3")
        XCTAssertEqual(EventRouter.ptyID(in: Fixture.json(#"{"data":{"info":{"id":"pty_4"}}}"#)), "pty_4")
        XCTAssertNil(EventRouter.ptyID(in: Fixture.json(#"{"data":{}}"#)))
    }

    func testServerEventParsing() throws {
        let event = try XCTUnwrap(ServerEvent(json: #"{"type":"session.idle","data":{"sessionID":"ses_9"}}"#))
        XCTAssertEqual(event.type, "session.idle")
        XCTAssertEqual(event.sessionID, "ses_9")
        XCTAssertEqual(event.payload["type"]?.stringValue, "session.idle")
    }

    func testServerEventRejectsBadInput() {
        XCTAssertNil(ServerEvent(json: "no es json"))
        XCTAssertNil(ServerEvent(json: #"{"data":{}}"#))
    }
}

final class BrowserURLTests: XCTestCase {
    func testAddsHTTPScheme() {
        XCTAssertEqual(BrowserURL.normalize("192.168.1.10:3000")?.absoluteString, "http://192.168.1.10:3000")
        XCTAssertEqual(BrowserURL.normalize("localhost:3000")?.absoluteString, "http://localhost:3000")
        XCTAssertEqual(BrowserURL.normalize("  mac.local  ")?.absoluteString, "http://mac.local")
    }

    func testKeepsHTTPSScheme() {
        let url = BrowserURL.normalize("https://mac.ts.net/login")
        XCTAssertEqual(url?.scheme, "https")
        XCTAssertEqual(url?.host, "mac.ts.net")
        XCTAssertEqual(url?.path, "/login")
    }

    func testKeepsQueryAndPath() {
        XCTAssertEqual(
            BrowserURL.normalize("192.168.1.10:3000/path?x=1")?.absoluteString,
            "http://192.168.1.10:3000/path?x=1"
        )
    }

    func testRejectsNonWebSchemes() {
        XCTAssertNil(BrowserURL.normalize("ftp://192.168.1.10"))
        XCTAssertNil(BrowserURL.normalize("file:///etc/passwd"))
    }

    func testRejectsEmptyAndSpacedInput() {
        XCTAssertNil(BrowserURL.normalize(""))
        XCTAssertNil(BrowserURL.normalize("   "))
        XCTAssertNil(BrowserURL.normalize("dos palabras"))
    }
}

final class AddressTextTests: XCTestCase {
    func testSchemePrefix() {
        XCTAssertEqual(AddressText.schemePrefix("ftp://10.0.0.2"), "ftp")
        XCTAssertEqual(AddressText.schemePrefix("HTTP://x"), "http")
        XCTAssertEqual(AddressText.schemePrefix("a+b-c.d://x"), "a+b-c.d")
        XCTAssertNil(AddressText.schemePrefix("localhost:3000"))
        XCTAssertNil(AddressText.schemePrefix("mailto:ana@mac.local"))
        XCTAssertNil(AddressText.schemePrefix(""))
    }

    func testWebScheme() {
        XCTAssertTrue(AddressText.isWebScheme("http"))
        XCTAssertTrue(AddressText.isWebScheme("https"))
        XCTAssertFalse(AddressText.isWebScheme("ftp"))
        XCTAssertFalse(AddressText.isWebScheme(""))
    }
}

final class TailscaleStatusTests: XCTestCase {
    func testIPv4Range() {
        XCTAssertTrue(TailscaleStatus.isTailscaleAddress("100.64.0.1"))
        XCTAssertTrue(TailscaleStatus.isTailscaleAddress("100.101.102.103"))
        XCTAssertTrue(TailscaleStatus.isTailscaleAddress("100.127.255.254"))
        XCTAssertFalse(TailscaleStatus.isTailscaleAddress("100.128.0.1"))
        XCTAssertFalse(TailscaleStatus.isTailscaleAddress("100.63.0.1"))
        XCTAssertFalse(TailscaleStatus.isTailscaleAddress("192.168.1.10"))
        XCTAssertFalse(TailscaleStatus.isTailscaleAddress("1.2.3"))
    }

    func testIPv6Prefix() {
        XCTAssertTrue(TailscaleStatus.isTailscaleAddress("fd7a:115c:a1e0::1"))
        XCTAssertFalse(TailscaleStatus.isTailscaleAddress("fd00::1"))
    }

    func testMagicDNSHosts() {
        XCTAssertTrue(TailscaleStatus.isTailscaleHost("mac.tailnet.ts.net"))
        XCTAssertTrue(TailscaleStatus.isTailscaleHost("MAC.TAILNET.TS.NET"))
        XCTAssertTrue(TailscaleStatus.isTailscaleHost("100.64.0.1"))
        XCTAssertFalse(TailscaleStatus.isTailscaleHost("mac.local"))
        XCTAssertFalse(TailscaleStatus.isTailscaleHost("192.168.1.10"))
    }

    func testCurrentReportIsConsistent() {
        // Without a VPN, the report says "not connected" and does not invent an address.
        let report = TailscaleStatus.current()
        if !report.connected {
            XCTAssertNil(report.address)
        }
    }
}

final class PairingHandshakeTests: XCTestCase {
    func testHasCode() throws {
        XCTAssertTrue(PairingHandshake.hasCode(
            try XCTUnwrap(URL(string: "https://mac.ts.net/auth/connect/abc123"))
        ))
        XCTAssertTrue(PairingHandshake.hasCode(
            try XCTUnwrap(URL(string: "https://mac.ts.net/AUTH/CONNECT/abc123"))
        ))
        XCTAssertFalse(PairingHandshake.hasCode(
            try XCTUnwrap(URL(string: "https://mac.ts.net/auth/connect/"))
        ))
        XCTAssertFalse(PairingHandshake.hasCode(
            try XCTUnwrap(URL(string: "https://mac.ts.net/health"))
        ))
        XCTAssertFalse(PairingHandshake.hasCode(
            try XCTUnwrap(URL(string: "https://mac.ts.net/auth/other/abc"))
        ))
    }

    func testFailureMessages() {
        let messages = [
            PairingHandshake.Failure.missingCode,
            .expired,
            .rejected(500),
            .unreachable("sin red")
        ]

        for failure in messages {
            XCTAssertFalse(failure.errorDescription?.isEmpty ?? true)
        }

        XCTAssertTrue(
            PairingHandshake.Failure.rejected(500).errorDescription?.contains("500") ?? false
        )
    }
}

final class OpenCodeClientTests: XCTestCase {
    private func client(
        _ baseURL: String = "http://127.0.0.1:4096",
        username: String = "opencode",
        password: String = ""
    ) throws -> OpenCodeClient {
        let settings = ConnectionSettings(baseURL: baseURL, username: username)
        return try XCTUnwrap(OpenCodeClient(settings: settings, password: password))
    }

    func testInitRejectsInvalidURL() {
        XCTAssertNil(OpenCodeClient(settings: ConnectionSettings(baseURL: "ftp://x"), password: ""))
        XCTAssertNil(OpenCodeClient(settings: ConnectionSettings(baseURL: ""), password: ""))
    }

    func testInitDefaultsUsernameAndNormalizesURL() throws {
        let empty = try client(username: "   ")
        XCTAssertEqual(empty.username, "opencode")

        let trailing = try client("http://10.0.0.2:4096/")
        XCTAssertEqual(trailing.baseURL.absoluteString, "http://10.0.0.2:4096")
    }

    func testEventStreamRequest() throws {
        let request = try XCTUnwrap(try client(password: "secreto").eventStreamRequest(types: ["session", "pty"]))

        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/event-stream")

        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, "/api/event")
        XCTAssertEqual(
            components.queryItems?.map(\.name),
            ["types", "types"]
        )
        XCTAssertEqual(
            components.queryItems?.compactMap(\.value),
            ["session", "pty"]
        )

        let expected = Data("opencode:secreto".utf8).base64EncodedString()
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic \(expected)")
    }

    func testRequestWithoutPasswordHasNoAuthorizationHeader() throws {
        let request = try XCTUnwrap(try client().eventStreamRequest(types: []))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testPtySocketRequestIsWebSocket() throws {
        let request = try XCTUnwrap(
            try client().ptySocketRequest(id: "pty_1", directory: "/tmp", cursor: 5, ticket: "abc")
        )
        let url = try XCTUnwrap(request.url)

        XCTAssertEqual(url.scheme, "ws")
        XCTAssertEqual(url.path, "/api/pty/pty_1/connect")

        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(values["location[directory]"], "/tmp")
        XCTAssertEqual(values["cursor"], "5")
        XCTAssertEqual(values["ticket"], "abc")
    }

    func testPtySocketRequestWithoutOptionalParameters() throws {
        let request = try XCTUnwrap(
            try client().ptySocketRequest(id: "pty_2", directory: "", cursor: nil)
        )
        let url = try XCTUnwrap(request.url)

        XCTAssertEqual(url.path, "/api/pty/pty_2/connect")
        XCTAssertNil(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    }

    func testSecureServerUsesWSS() throws {
        let request = try XCTUnwrap(
            try client("https://mac.ts.net").ptySocketRequest(id: "pty_1", directory: "", cursor: nil)
        )
        XCTAssertEqual(request.url?.scheme, "wss")
    }

    func testPersistentPtySocketRequest() throws {
        let request = try XCTUnwrap(
            try client().persistentPTYSocketRequest(id: "pty_persistent_1", cursor: 12, ticket: "t")
        )
        let url = try XCTUnwrap(request.url)

        XCTAssertEqual(url.scheme, "ws")
        XCTAssertEqual(url.path, "/api/experimental/persistent-pty/pty_persistent_1/connect")

        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(values["cursor"], "12")
        XCTAssertEqual(values["ticket"], "t")
        XCTAssertNil(values["location[directory]"])
    }

    func testCompactPayloadOnlyCarriesDelivery() throws {
        // The endpoint only allows `id` and `delivery`: with a boolean `steer`
        // it answered 400 and `/compact` never reached the server.
        let payload = OpenCodeClient.compactPayload()
        XCTAssertEqual(Set(payload.keys), ["delivery"])
        XCTAssertEqual(payload["delivery"] as? String, "steer")

        let data = try JSONValue.data(from: payload)
        let json = try XCTUnwrap(JSONValue.parse(data))
        XCTAssertEqual(json["delivery"]?.stringValue, "steer")
        XCTAssertNil(json["steer"])
    }

    func testErrorMessages() {
        XCTAssertTrue(
            OpenCodeClientError.http(401, "").localizedDescription.contains("contraseña")
        )
        XCTAssertTrue(
            OpenCodeClientError.http(404, "").localizedDescription.contains("404")
        )
        XCTAssertTrue(
            OpenCodeClientError.http(500, "").localizedDescription.contains("500")
        )
        XCTAssertEqual(
            OpenCodeClientError.http(418, "teapot").localizedDescription,
            "El servidor respondió 418. teapot"
        )
        XCTAssertEqual(
            OpenCodeClientError.http(418, "  ").localizedDescription,
            "El servidor respondió 418."
        )
        XCTAssertEqual(OpenCodeClientError.transport("sin red").localizedDescription, "sin red")
        XCTAssertEqual(
            OpenCodeClientError.malformed("no es JSON").localizedDescription,
            "Respuesta inesperada: no es JSON"
        )
        XCTAssertEqual(
            OpenCodeClientError.invalidConfiguration("URL mala").localizedDescription,
            "URL mala"
        )
    }
}
