import Foundation
import UIKit
import UserNotifications

/// Notifications for the permissions the agent is waiting for, so they can be
/// answered with the app closed or in the background.
///
/// While the app runs —also in the background, until iOS suspends it— every
/// permission gets a notification with **Once**, **Always** and **Reject**. Its
/// actions answer the server from the notification itself, with a background
/// request, so the app does not have to be opened.
///
/// iOS cannot deliver anything new by itself with the app closed: the background
/// refresh (see `BackgroundPermissionCheck`) asks the server again when the
/// system wakes it, and the same happens when the app comes back. A permission
/// that arrives with the app fully closed is seen at that moment, not instantly;
/// sending it instantly would need a silent push from a server of your own (APNs),
/// with its key and a paid Apple Developer account, which the app does not have.
@MainActor
final class PermissionNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PermissionNotifier()

    private var store = PermissionAlertStore()
    private var isConfigured = false
    private var isForeground = true
    private var visibleSessionID: String?
    private var serverName: String?

    /// Last failure while answering from a notification, shown in Settings.
    private(set) var lastError: String?

    var isEnabled: Bool { PermissionAlerts.isEnabled() }

    // MARK: - Set-up

    /// Sets the delegate and the actions, and reads the saved permissions. It is
    /// called once, when the app starts, because the delegate has to be set
    /// before the launch finishes.
    func configure(serverName: String?) {
        if let serverName, !serverName.isEmpty {
            self.serverName = serverName
        }
        store = PermissionAlertStore.decode(
            UserDefaults.standard.data(forKey: PermissionAlerts.storageKey)
        )

        guard !isConfigured else { return }
        isConfigured = true

        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let actions = PermissionDecision.allCases.map { decision in
            UNNotificationAction(
                identifier: decision.actionID,
                title: decision.title
            )
        }
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: PermissionAlerts.categoryID,
                actions: actions,
                intentIdentifiers: []
            )
        ])

        // iOS asks once; if the user denies it, it is not asked again and the
        // switch in Settings explains that iOS has to allow it.
        if isEnabled {
            Task { await requestAuthorization() }
        }
    }

    /// Turns the notifications on or off. Turning them on asks iOS for
    /// permission to show them; turning them off withdraws the pending ones.
    func setEnabled(_ value: Bool) {
        PermissionAlerts.storeEnabled(value)
        if value {
            Task { await requestAuthorization() }
        } else {
            clearAll()
        }
    }

    /// Asks iOS for permission to show notifications, once. `false` when the
    /// user has denied it in Settings.
    @discardableResult
    func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        default:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge]))
                ?? false
        }
    }

    /// Whether iOS lets the notifications through, for Settings to say why none
    /// arrive when they do not.
    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Sends the user to this app's page in iOS Settings, where the
    /// notification permission is given back: the app cannot ask twice by
    /// itself, and until now turning the switch on did nothing visible.
    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - While the app runs

    func setForeground(_ foreground: Bool, visibleSessionID: String?) {
        isForeground = foreground
        self.visibleSessionID = foreground ? visibleSessionID : nil
        if !foreground { save() }
    }

    /// The chat on screen: its permissions show in the chat card, not as a
    /// banner on top of it.
    func setVisibleChat(_ sessionID: String?) {
        visibleSessionID = isForeground ? sessionID : nil
    }

    /// A permission the agent is waiting for, as it arrives in the event stream.
    func post(_ permission: PermissionRequest, chatTitle: String?) {
        register(PendingPermissionAlert(
            permission: permission,
            chatTitle: chatTitle,
            serverName: serverName
        ))
    }

    func clear(id: String) {
        guard store.remove(id: id) else { return }
        save()
        withdraw(id: id)
    }

    func clear(sessionID: String) {
        for alert in store.alerts(sessionID: sessionID) {
            clear(id: alert.id)
        }
    }

    func clearAll() {
        for alert in store.pending {
            withdraw(id: alert.id)
        }
        store = PermissionAlertStore()
        save()
    }

    /// Brings the saved permissions in line with what the server waits for: the
    /// ones that are gone are withdrawn, the new ones are posted.
    func sync(_ alerts: [PendingPermissionAlert]) {
        for id in store.keep(alerts) {
            withdraw(id: id)
        }
        for alert in alerts {
            register(alert)
        }
        for id in store.prune() {
            withdraw(id: id)
        }
        save()
    }

    // MARK: - Server

    /// Looks on the server for the permissions still waiting in the open chats
    /// and posts a notification for each new one. It runs when the app goes to
    /// the background and from the background refresh.
    func pollServer() async {
        guard isEnabled, let context = currentClient() else { return }
        serverName = context.name

        let workspace = WorkspaceStorage.load(for: ServerBookmarksStorage.loadActiveID())
        let chats = (workspace?.tabs ?? []).compactMap { item -> (String, String?)? in
            guard case .chat(let sessionID) = item.tab else { return nil }
            return (sessionID, item.customTitle ?? item.titleOverride)
        }

        var found: [PendingPermissionAlert] = []
        var failed = false

        for (sessionID, title) in chats {
            do {
                let values = try await context.client.pendingPermissions(sessionID: sessionID)
                found += values.map {
                    PendingPermissionAlert(permission: $0, chatTitle: title, serverName: context.name)
                }
            } catch {
                // A server that does not answer is not a server without
                // permissions. Bringing the list in line with an empty one
                // withdrew every notification that was still waiting, which is
                // the other way the notifications went missing.
                failed = true
            }
        }

        if failed {
            for alert in found {
                register(alert)
            }
            return
        }

        sync(found)
    }

    /// Answers a permission from a notification action, with a background
    /// request, so the decision reaches the server while the app is in the
    /// background. `false` when the permission is no longer known.
    @discardableResult
    func answer(requestID: String, decision: PermissionDecision) async -> Bool {
        guard isEnabled, let alert = store.alert(id: requestID) else {
            withdraw(id: requestID)
            return false
        }
        guard let context = currentClient() else {
            lastError = L(
                "No hay servidor guardado para responder al permiso.",
                "There is no saved server to answer the permission."
            )
            return false
        }

        let application = UIApplication.shared
        var task: UIBackgroundTaskIdentifier = .invalid
        task = application.beginBackgroundTask(withName: "opencode.permission.reply") {
            if task != .invalid { application.endBackgroundTask(task) }
            task = .invalid
        }

        do {
            try await context.client.replyPermission(
                sessionID: alert.sessionID,
                requestID: alert.id,
                reply: decision.decision
            )
            lastError = nil
            clear(id: alert.id)
        } catch {
            lastError = error.localizedDescription
        }

        if task != .invalid { application.endBackgroundTask(task) }
        return true
    }

    /// The active server, read from what is saved on the device, so answering
    /// works without the app's objects being in memory.
    private func currentClient() -> (client: OpenCodeClient, name: String?)? {
        let bookmarks = ServerBookmarksStorage.load()
        guard let id = ServerBookmarksStorage.loadActiveID(),
              let bookmark = bookmarks.first(where: { $0.id == id }),
              let client = OpenCodeClient(
                  settings: bookmark.connectionSettings,
                  password: Keychain.load(account: bookmark.keychainAccount)
              )
        else {
            return nil
        }
        return (client, bookmark.displayName)
    }

    // MARK: - Notifications

    private func register(_ alert: PendingPermissionAlert) {
        // `add` only says whether the permission is new. A permission that
        // arrived with the app in the foreground —and its chat on screen— was
        // saved and then never posted, not even when the app went to the
        // background, because the store already had it: the notification never
        // came. Scheduling does not depend on it any more, and posting the same
        // identifier twice only replaces it.
        store.add(alert)
        for id in store.prune() {
            withdraw(id: id)
        }
        save()
        schedule(alert)
    }

    private func schedule(_ alert: PendingPermissionAlert) {
        guard isEnabled else { return }
        if isForeground, alert.sessionID == visibleSessionID { return }

        let content = UNMutableNotificationContent()
        content.title = PermissionAlerts.title(alert)
        content.body = PermissionAlerts.body(alert)
        content.sound = .default
        content.categoryIdentifier = PermissionAlerts.categoryID
        content.userInfo = [
            "requestID": alert.id,
            "sessionID": alert.sessionID
        ]

        let request = UNNotificationRequest(
            identifier: alert.notificationID,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func withdraw(id: String) {
        let identifier = PermissionAlerts.notificationID(for: id)
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    private func save() {
        UserDefaults.standard.set(store.encoded(), forKey: PermissionAlerts.storageKey)
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// The notification's action answers the permission; opening the app does not
    /// answer anything, it just shows the chat with its card. A notification of
    /// a finished turn has no action: opening it opens its chat.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard let decision = PermissionDecision(actionID: response.actionIdentifier) else {
            if let sessionID = TurnNotifier.sessionID(
                in: response.notification.request.content.userInfo
            ) {
                TurnNotifier.shared.receive(sessionID: sessionID)
            }
            return
        }
        guard let requestID = response.notification.request.content.userInfo["requestID"] as? String else {
            return
        }
        await answer(requestID: requestID, decision: decision)
    }
}
