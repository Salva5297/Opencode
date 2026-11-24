import XCTest
@testable import OpencodeCore

final class ConnectionSettingsTests: XCTestCase {
    func testDefaults() {
        let settings = ConnectionSettings()
        XCTAssertEqual(settings.baseURL, "http://127.0.0.1:4096")
        XCTAssertEqual(settings.username, "opencode")
        XCTAssertEqual(settings.defaultDirectory, "")
        XCTAssertEqual(settings.filesDirectory, "")
    }

    func testDecodingOldPayloadFillsDefaults() throws {
        let settings = try JSONDecoder().decode(
            ConnectionSettings.self,
            from: Data(#"{"baseURL":"http://10.0.0.2:4096"}"#.utf8)
        )
        XCTAssertEqual(settings.baseURL, "http://10.0.0.2:4096")
        XCTAssertEqual(settings.username, "opencode")
        XCTAssertEqual(settings.filesDirectory, "")
    }

    func testNormalizedFilesDirectory() {
        XCTAssertEqual(ConnectionSettings(filesDirectory: "").normalizedFilesDirectory, "/")
        XCTAssertEqual(ConnectionSettings(filesDirectory: "   ").normalizedFilesDirectory, "/")
        XCTAssertEqual(ConnectionSettings(filesDirectory: "/").normalizedFilesDirectory, "/")
        XCTAssertEqual(ConnectionSettings(filesDirectory: "home/ana").normalizedFilesDirectory, "/home/ana")
        XCTAssertEqual(ConnectionSettings(filesDirectory: "/home/ana/").normalizedFilesDirectory, "/home/ana")
        XCTAssertEqual(ConnectionSettings(filesDirectory: "/home/ana///").normalizedFilesDirectory, "/home/ana")
    }

    func testNormalizedBaseURL() {
        XCTAssertEqual(
            ConnectionSettings(baseURL: "127.0.0.1:4096").normalizedBaseURL?.absoluteString,
            "http://127.0.0.1:4096"
        )
        XCTAssertEqual(
            ConnectionSettings(baseURL: "http://10.0.0.2:4096/").normalizedBaseURL?.absoluteString,
            "http://10.0.0.2:4096"
        )
        XCTAssertEqual(
            ConnectionSettings(baseURL: "  https://mac.ts.net  ").normalizedBaseURL?.absoluteString,
            "https://mac.ts.net"
        )
        XCTAssertNil(ConnectionSettings(baseURL: "").normalizedBaseURL)
        XCTAssertNil(ConnectionSettings(baseURL: "ftp://10.0.0.2").normalizedBaseURL)
    }

    func testBaseURLKeepsItsPathPrefix() {
        // Servidores publicados bajo una ruta (por ejemplo tras un proxy).
        XCTAssertEqual(
            ConnectionSettings(baseURL: "https://mac.ts.net/opencode/").normalizedBaseURL?.absoluteString,
            "https://mac.ts.net/opencode"
        )
    }

    func testSettingsStorageRoundTrip() {
        let defaults = Fixture.defaults()
        XCTAssertNil(SettingsStorage.load(defaults: defaults))

        let settings = ConnectionSettings(
            baseURL: "http://10.0.0.2:4096",
            defaultDirectory: "/repo",
            username: "ana",
            filesDirectory: "/repo"
        )
        SettingsStorage.save(settings, defaults: defaults)

        XCTAssertEqual(SettingsStorage.load(defaults: defaults), settings)
    }
}

final class PairingTests: XCTestCase {
    func testOpencodeLink() {
        let pairing = ServerPairing.parse(
            "opencode://pair?url=http%3A%2F%2F192.168.1.10%3A4096&password=secreto"
        )
        XCTAssertEqual(pairing?.baseURL, "http://192.168.1.10:4096")
        XCTAssertEqual(pairing?.password, "secreto")
    }

    func testConnectLinkKeepsItsCode() {
        let link = "https://spark-d645.tail1c8043.ts.net/auth/connect/KuWXvK3pq2G1qGxiaEoq3g"
        let pairing = ServerPairing.parse(link)

        XCTAssertEqual(pairing?.baseURL, "https://spark-d645.tail1c8043.ts.net")
        XCTAssertEqual(pairing?.connectURL, link)
        XCTAssertEqual(pairing?.hasConnectCode, true)
        XCTAssertEqual(pairing?.name, "spark-d645.tail1c8043.ts.net")
    }

    func testConnectLinkWithoutCodeIsRejected() {
        XCTAssertNil(ServerPairing.parse("https://spark-d645.tail1c8043.ts.net/auth/connect/"))
        XCTAssertNil(ServerPairing.parse("https://spark-d645.tail1c8043.ts.net/auth/connect"))
    }

    func testJSONPayload() {
        let pairing = ServerPairing.parse(#"{"url":"https://mac.local:4096","user":"ana","password":"x"}"#)
        XCTAssertEqual(pairing?.baseURL, "https://mac.local:4096")
        XCTAssertEqual(pairing?.username, "ana")
        XCTAssertEqual(pairing?.password, "x")
    }

    func testJSONPayloadNestedAndWithHostPort() throws {
        let nested = ServerPairing.parse(
            #"{"server":{"url":"http://10.0.0.2:4096","directory":"/repo","name":"Mac"}}"#
        )
        XCTAssertEqual(nested?.baseURL, "http://10.0.0.2:4096")
        XCTAssertEqual(nested?.directory, "/repo")
        XCTAssertEqual(nested?.name, "Mac")

        let hostPort = ServerPairing.parse(#"{"host":"10.0.0.2","port":4096}"#)
        XCTAssertEqual(hostPort?.baseURL, "http://10.0.0.2:4096")
    }

    func testPlainAddresses() {
        XCTAssertEqual(ServerPairing.parse("192.168.1.10:4096")?.baseURL, "http://192.168.1.10:4096")
        XCTAssertEqual(ServerPairing.parse("localhost:3000")?.baseURL, "http://localhost:3000")
        XCTAssertEqual(ServerPairing.parse("mac.local")?.baseURL, "http://mac.local")
    }

    func testServerBanner() {
        XCTAssertEqual(
            ServerPairing.parse("Listening on http://127.0.0.1:4096")?.baseURL,
            "http://127.0.0.1:4096"
        )
    }

    func testGarbageIsRejected() {
        XCTAssertNil(ServerPairing.parse("hola, esto no es un servidor"))
        XCTAssertNil(ServerPairing.parse(""))
        XCTAssertNil(ServerPairing.parse("   "))
        XCTAssertNil(ServerPairing.parse("ftp://10.0.0.2"))
    }

    func testQuotedAndPaddedTextIsCleaned() {
        XCTAssertEqual(ServerPairing.parse("  \"192.168.1.10:4096\"  ")?.baseURL, "http://192.168.1.10:4096")
    }

    func testEncodedLinkRoundTrips() {
        let original = ServerPairing(
            baseURL: "http://10.0.0.2:4096",
            username: "ana",
            password: "a b&c",
            directory: "/Users/ana/proyecto",
            name: "Mac"
        )
        XCTAssertEqual(ServerPairing.parse(original.encoded), original)
    }

    func testEncodedLinkOmitsDefaultUserAndEmptyFields() {
        let encoded = ServerPairing(baseURL: "http://10.0.0.2:4096").encoded
        XCTAssertTrue(encoded.hasPrefix("opencode://pair?url="))
        XCTAssertFalse(encoded.contains("user="))
        XCTAssertFalse(encoded.contains("password="))
    }

    func testManualPairing() {
        let pairing = ServerPairing.manual(
            url: "10.0.0.2:4096",
            username: "  ",
            password: "",
            directory: " /repo "
        )
        XCTAssertEqual(pairing?.baseURL, "http://10.0.0.2:4096")
        XCTAssertEqual(pairing?.username, "opencode")
        XCTAssertEqual(pairing?.directory, "/repo")
    }

    func testManualPairingAcceptsConnectLink() {
        let link = "https://mac.ts.net/auth/connect/abc123"
        XCTAssertEqual(ServerPairing.manual(url: link, username: "", password: "", directory: "")?.connectURL, link)
    }

    func testManualPairingRejectsInvalidInput() {
        XCTAssertNil(ServerPairing.manual(url: "ftp://x", username: "", password: "", directory: ""))
        XCTAssertNil(ServerPairing.manual(url: "https://mac.ts.net/auth/connect/", username: "", password: "", directory: ""))
    }

    func testNormalizedBaseURL() {
        XCTAssertEqual(ServerPairing.normalizedBaseURL("http://10.0.0.2:4096/"), "http://10.0.0.2:4096")
        XCTAssertEqual(ServerPairing.normalizedBaseURL("10.0.0.2:4096"), "http://10.0.0.2:4096")
        XCTAssertEqual(ServerPairing.normalizedBaseURL("https://x.ts.net?a=1"), "https://x.ts.net")
        XCTAssertNil(ServerPairing.normalizedBaseURL("ftp://10.0.0.2"))
        XCTAssertNil(ServerPairing.normalizedBaseURL("con espacio"))
        XCTAssertNil(ServerPairing.normalizedBaseURL(""))
    }

    func testCodeLessConnectLinkDetection() {
        XCTAssertTrue(ServerPairing.isCodeLessConnectLink("https://mac.ts.net/auth/connect"))
        XCTAssertTrue(ServerPairing.isCodeLessConnectLink("https://mac.ts.net/auth/connect/"))
        XCTAssertTrue(ServerPairing.isCodeLessConnectLink("https://mac.ts.net/prefix/auth/connect"))
        XCTAssertFalse(ServerPairing.isCodeLessConnectLink("https://mac.ts.net/auth/connect/abc123"))
        XCTAssertFalse(ServerPairing.isCodeLessConnectLink("https://mac.ts.net/health"))
        XCTAssertFalse(ServerPairing.isCodeLessConnectLink("192.168.1.10:4096"))
    }

    func testConnectLinkDetection() throws {        let good = try XCTUnwrap(URL(string: "https://mac.ts.net/auth/connect/abc"))
        let short = try XCTUnwrap(URL(string: "https://mac.ts.net/auth/connect/"))
        let other = try XCTUnwrap(URL(string: "https://mac.ts.net/health"))

        XCTAssertTrue(ServerPairing.isConnectLink(good))
        XCTAssertFalse(ServerPairing.isConnectLink(short))
        XCTAssertFalse(ServerPairing.isConnectLink(other))

        XCTAssertEqual(ServerPairing.connectTarget(in: "abre \(good.absoluteString) ya")?.base, "https://mac.ts.net")
        XCTAssertNil(ServerPairing.connectTarget(in: "https://mac.ts.net/health"))
    }

    func testDisplayHostAndName() {
        let pairing = ServerPairing(baseURL: "http://10.0.0.2:4096", name: "  ")
        XCTAssertEqual(pairing.displayHost, "10.0.0.2:4096")
        XCTAssertEqual(pairing.displayName, "10.0.0.2:4096")

        let named = ServerPairing(baseURL: "https://mac.ts.net", name: "Portátil")
        XCTAssertEqual(named.displayHost, "mac.ts.net")
        XCTAssertEqual(named.displayName, "Portátil")
    }

    func testConnectionSettingsBridge() {
        let pairing = ServerPairing(
            baseURL: "http://10.0.0.2:4096",
            username: "ana",
            directory: "/repo"
        )
        let settings = pairing.connectionSettings
        XCTAssertEqual(settings.baseURL, "http://10.0.0.2:4096")
        XCTAssertEqual(settings.username, "ana")
        XCTAssertEqual(settings.defaultDirectory, "/repo")
    }
}

final class ServerBookmarkTests: XCTestCase {
    func testRoundTrip() throws {
        let bookmark = ServerBookmark(
            name: "Mac",
            baseURL: "http://10.0.0.2:4096",
            username: "ana",
            defaultDirectory: "/repo",
            serverVersion: "2.2.0",
            filesDirectory: "/repo"
        )
        let data = try JSONEncoder().encode([bookmark])
        XCTAssertEqual(try JSONDecoder().decode([ServerBookmark].self, from: data), [bookmark])
    }

    func testDecodingOlderBookmarkFillsDefaults() throws {
        let id = UUID()
        let json = #"{"id":"\#(id.uuidString)","baseURL":"http://10.0.0.2:4096"}"#
        let bookmark = try JSONDecoder().decode(ServerBookmark.self, from: Data(json.utf8))

        XCTAssertEqual(bookmark.id, id)
        XCTAssertEqual(bookmark.username, "opencode")
        XCTAssertEqual(bookmark.filesDirectory, "")
        XCTAssertEqual(bookmark.defaultDirectory, "")
        XCTAssertNil(bookmark.lastUsed)
    }

    func testKeychainAccountAndDisplay() {
        let bookmark = ServerBookmark(name: "", baseURL: "https://mac.ts.net")
        XCTAssertEqual(bookmark.keychainAccount, "server-\(bookmark.id.uuidString)")
        XCTAssertEqual(bookmark.displayHost, "mac.ts.net")
        XCTAssertEqual(bookmark.displayName, "mac.ts.net")
    }

    func testConnectionSettingsCarryFilesRoot() {
        let bookmark = ServerBookmark(baseURL: "http://x:1", username: "ana", filesDirectory: "/repo")
        XCTAssertEqual(bookmark.connectionSettings.filesDirectory, "/repo")
        XCTAssertEqual(bookmark.connectionSettings.username, "ana")
    }

    func testStorageRoundTripAndActiveID() {
        let defaults = Fixture.defaults()
        XCTAssertFalse(ServerBookmarksStorage.hasStored(defaults: defaults))
        XCTAssertTrue(ServerBookmarksStorage.load(defaults: defaults).isEmpty)

        let first = ServerBookmark(name: "Mac", baseURL: "http://10.0.0.2:4096")
        let second = ServerBookmark(name: "Mini", baseURL: "http://10.0.0.3:4096")
        ServerBookmarksStorage.save([first, second], defaults: defaults)

        XCTAssertTrue(ServerBookmarksStorage.hasStored(defaults: defaults))
        XCTAssertEqual(ServerBookmarksStorage.load(defaults: defaults), [first, second])

        XCTAssertNil(ServerBookmarksStorage.loadActiveID(defaults: defaults))
        ServerBookmarksStorage.saveActiveID(second.id, defaults: defaults)
        XCTAssertEqual(ServerBookmarksStorage.loadActiveID(defaults: defaults), second.id)

        ServerBookmarksStorage.saveActiveID(nil, defaults: defaults)
        XCTAssertNil(ServerBookmarksStorage.loadActiveID(defaults: defaults))
    }
}
