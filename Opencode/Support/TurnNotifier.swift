import Foundation
import UIKit
import UserNotifications

extension Notification.Name {
    /// A notification of a finished turn was tapped: its object is the session.
    static let turnNotificationOpened = Notification.Name("opencode.turnNotificationOpened")
}

/// Notifications for the end of a turn, so with the app in the background the
/// phone says that the agent has finished, failed or been stopped.
///
/// They are local notifications, posted by the app while iOS still runs it —and
/// also when it comes back—, because the app has no server of its own to push
/// them. The one that is tapped opens its chat: `PermissionNotifier`, which is
/// the notifications' delegate, hands it over with `receive`.
@MainActor
final class TurnNotifier {
    static let shared = TurnNotifier()

    /// Where the switch in Settings is saved: on unless turned off.
    static let enabledKey = "opencode.turn.notifications"
    static let notificationPrefix = "opencode.turn.end."

    private var isForeground = true
    private var visibleSessionID: String?

    /// On unless turned off in Settings.
    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    static func storeEnabled(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: enabledKey)
    }

    var isEnabled: Bool {
        get { Self.isEnabled() }
        set { Self.storeEnabled(newValue) }
    }

    static func notificationID(for sessionID: String) -> String {
        notificationPrefix + sessionID
    }

    /// The session of a notification of a finished turn, if it is one.
    static func sessionID(in userInfo: [AnyHashable: Any]) -> String? {
        guard let value = userInfo["turnSessionID"] as? String, !value.isEmpty else {
            return nil
        }
        return value
    }

    /// The chat on screen: its end is not announced, it is already seen.
    func setForeground(_ foreground: Bool, visibleSessionID: String?) {
        isForeground = foreground
        self.visibleSessionID = foreground ? visibleSessionID : nil
    }

    /// Changes the chat on screen without touching whether the app is in front.
    func setVisibleChat(_ sessionID: String?) {
        visibleSessionID = isForeground ? sessionID : nil
    }

    /// Asks iOS for permission to show the notifications, once. Turning the
    /// switch in Settings on asks for it the same way.
    func prepare() {
        guard isEnabled else { return }
        Task { _ = await PermissionNotifier.shared.requestAuthorization() }
    }

    /// The turn ended: a notification says how, unless the chat is on screen.
    func announce(sessionID: String, chatTitle: String, outcome: TurnOutcome) {
        guard isEnabled else { return }
        if isForeground, sessionID == visibleSessionID { return }

        let content = UNMutableNotificationContent()
        content.title = Self.title(chatTitle: chatTitle)
        content.body = Self.body(outcome)
        content.sound = .default
        content.threadIdentifier = sessionID
        content.userInfo = [
            "turnSessionID": sessionID
        ]

        let request = UNNotificationRequest(
            identifier: Self.notificationID(for: sessionID),
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    /// One of the notifications was tapped: it goes away and the app opens the
    /// chat it belongs to.
    func receive(sessionID: String) {
        UNUserNotificationCenter.current()
            .removeDeliveredNotifications(withIdentifiers: [Self.notificationID(for: sessionID)])
        NotificationCenter.default.post(name: .turnNotificationOpened, object: sessionID)
    }

    /// Withdraws a chat's notification (its turn started again, say).
    func clear(sessionID: String) {
        let identifier = Self.notificationID(for: sessionID)
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    private static func title(chatTitle: String) -> String {
        let trimmed = chatTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return L("Sesión terminada", "Session finished")
        }
        return trimmed
    }

    private static func body(_ outcome: TurnOutcome) -> String {
        switch outcome {
        case .finished:
            return L("El agente ha terminado el turno.", "The agent has finished the turn.")
        case .failed(let message):
            let collapsed = ToolPresentation.collapsedHead(message, limit: 240)
            return collapsed.isEmpty
                ? L("El turno ha fallado.", "The turn failed.")
                : L("El turno ha fallado: ", "The turn failed: ") + collapsed
        case .interrupted(let message):
            let collapsed = ToolPresentation.collapsedHead(message, limit: 240)
            return collapsed.isEmpty
                ? L("El turno se ha detenido.", "The turn was interrupted.")
                : L("El turno se ha detenido: ", "The turn was interrupted: ") + collapsed
        }
    }
}
