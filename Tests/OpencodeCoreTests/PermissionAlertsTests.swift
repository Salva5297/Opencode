import Foundation
import XCTest
@testable import OpencodeCore

/// The permissions kept for the notifications: what is saved so an action can
/// answer with the app closed, and the copy of the notification.
final class PermissionAlertsTests: XCTestCase {
    private func alert(_ id: String = "perm_1", sessionID: String = "ses_1") -> PendingPermissionAlert {
        PendingPermissionAlert(
            id: id,
            sessionID: sessionID,
            action: "bash",
            resources: ["npm test"],
            message: "¿Permitir npm test?",
            chatTitle: "Refactor",
            serverName: "Mac"
        )
    }

    func testAddsOnceAndFindsById() {
        var store = PermissionAlertStore()
        XCTAssertTrue(store.add(alert()))
        XCTAssertFalse(store.add(alert()))
        XCTAssertEqual(store.pending.count, 1)
        XCTAssertEqual(store.alert(id: "perm_1")?.action, "bash")
        XCTAssertNil(store.alert(id: "perm_2"))
    }

    func testRemovingOneAndBySession() {
        var store = PermissionAlertStore()
        store.add(alert("perm_1", sessionID: "ses_1"))
        store.add(alert("perm_2", sessionID: "ses_1"))
        store.add(alert("perm_3", sessionID: "ses_2"))

        XCTAssertTrue(store.remove(id: "perm_1"))
        XCTAssertFalse(store.remove(id: "perm_1"))
        XCTAssertEqual(store.pending.count, 2)

        store.remove(sessionID: "ses_1")
        XCTAssertEqual(store.pending.map(\.id), ["perm_3"])
    }

    func testKeepsOnlyWhatTheServerStillWaitsFor() {
        var store = PermissionAlertStore()
        store.add(alert("perm_1"))
        store.add(alert("perm_2"))

        let dropped = store.keep([alert("perm_2")])
        XCTAssertEqual(dropped, ["perm_1"])
        XCTAssertEqual(store.pending.map(\.id), ["perm_2"])
    }

    func testPrunesWhatIsTooOld() {
        var store = PermissionAlertStore()
        let old = Date(timeIntervalSinceNow: -60 * 60 * 24)
        store.add(PendingPermissionAlert(
            id: "perm_old",
            sessionID: "ses_1",
            action: "bash",
            createdAt: old
        ))
        store.add(alert("perm_new"))

        let dropped = store.prune()
        XCTAssertEqual(dropped, ["perm_old"])
        XCTAssertEqual(store.pending.map(\.id), ["perm_new"])
    }

    func testSurvivesASuspensionThroughItsData() {
        var store = PermissionAlertStore()
        store.add(alert())

        let decoded = PermissionAlertStore.decode(store.encoded())
        XCTAssertEqual(decoded, store)
    }

    func testGarbageDecodesToAnEmptyStore() {
        XCTAssertEqual(PermissionAlertStore.decode(nil), PermissionAlertStore())
        XCTAssertEqual(
            PermissionAlertStore.decode(Data("no es JSON".utf8)),
            PermissionAlertStore()
        )
    }

    func testNotificationIdentifierRoundTrip() {
        let alert = alert()
        XCTAssertEqual(alert.notificationID, "opencode.permission.alert.perm_1")
        XCTAssertEqual(PermissionAlerts.requestID(fromNotificationID: alert.notificationID), "perm_1")
        XCTAssertNil(PermissionAlerts.requestID(fromNotificationID: "otra.cosa"))
    }

    func testDecisionsMapToTheServerValue() {
        XCTAssertEqual(PermissionDecision.allCases.map(\.decision), ["once", "always", "reject"])

        for decision in PermissionDecision.allCases {
            XCTAssertEqual(PermissionDecision(actionID: decision.actionID), decision)
            XCTAssertEqual(decision.actionID, "opencode.permission.\(decision.rawValue)")
        }

        XCTAssertNil(PermissionDecision(actionID: "opencode.permission.quizá"))
        XCTAssertNil(PermissionDecision(actionID: "otra.cosa"))
        XCTAssertEqual(PermissionDecision.reject.title, L("Rechazar", "Reject"))
        XCTAssertTrue(PermissionDecision.reject.isDestructive)
    }

    func testNotificationCopySaysWhoAsksAndWhatFor() {
        try? withLanguage(.spanish) {
            let alert = alert()
            XCTAssertEqual(PermissionAlerts.title(alert), "Permiso · Refactor")

            let body = PermissionAlerts.body(alert)
            XCTAssertTrue(body.contains("bash · npm test"))
            XCTAssertTrue(body.contains("¿Permitir npm test?"))
            XCTAssertTrue(body.contains("Refactor"))
        }

        try? withLanguage(.english) {
            XCTAssertEqual(PermissionAlerts.title(alert()), "Permission · Refactor")
        }
    }

    func testNotificationCopyFallsBackWhenLittleIsKnown() {
        try? withLanguage(.english) {
            let bare = PendingPermissionAlert(id: "perm_1", sessionID: "ses_1", action: "edit")
            XCTAssertEqual(PermissionAlerts.title(bare), "OpenCode permission")
            XCTAssertEqual(PermissionAlerts.body(bare), "edit")
            XCTAssertEqual(PermissionAlerts.context(bare), nil)
        }
    }

    func testEnabledUnlessTurnedOff() {
        let defaults = Fixture.defaults()
        XCTAssertTrue(PermissionAlerts.isEnabled(defaults: defaults))

        PermissionAlerts.storeEnabled(false, defaults: defaults)
        XCTAssertFalse(PermissionAlerts.isEnabled(defaults: defaults))

        PermissionAlerts.storeEnabled(true, defaults: defaults)
        XCTAssertTrue(PermissionAlerts.isEnabled(defaults: defaults))
    }

    func testBuildsItselfFromAServerRequest() {
        let permission = PermissionRequest(
            id: "perm_9",
            sessionID: "ses_9",
            action: "webfetch",
            resources: ["https://example.com"],
            message: nil
        )
        let alert = PendingPermissionAlert(
            permission: permission,
            chatTitle: "Docs",
            serverName: "Mac"
        )
        XCTAssertEqual(alert.id, "perm_9")
        XCTAssertEqual(alert.sessionID, "ses_9")
        XCTAssertEqual(alert.summary, "webfetch · https://example.com")
        XCTAssertEqual(alert.notificationID, "opencode.permission.alert.perm_9")
    }
}
