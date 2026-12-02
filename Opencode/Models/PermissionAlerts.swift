import Foundation

/// A permission the agent is waiting for, kept on the device so that a
/// notification action can answer it even when the app is in the background or
/// was closed. It carries everything the notification needs (who asks, what for
/// and in which chat), so nothing has to be fetched to draw it.
struct PendingPermissionAlert: Codable, Hashable, Identifiable {
    /// The request's identifier on the server (`requestID`).
    var id: String
    var sessionID: String
    /// What the server wants to do (`bash`, `edit`, `webfetch`…).
    var action: String
    /// What it would act on: the command, the path, the URL.
    var resources: [String]
    /// The question the server adds, if any.
    var message: String?
    /// The chat's title, to recognise it away from the app.
    var chatTitle: String?
    /// The server's name, when several are saved.
    var serverName: String?
    var createdAt: Date

    /// Identifier of its notification: the request's, prefixed, so that the
    /// same permission never posts two and can be withdrawn by id.
    var notificationID: String { PermissionAlerts.notificationID(for: id) }

    /// One-line detail: the action and what it is about.
    var summary: String {
        ([action] + resources)
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    init(
        id: String,
        sessionID: String,
        action: String,
        resources: [String] = [],
        message: String? = nil,
        chatTitle: String? = nil,
        serverName: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.sessionID = sessionID
        self.action = action
        self.resources = resources
        self.message = message
        self.chatTitle = chatTitle
        self.serverName = serverName
        self.createdAt = createdAt
    }

    init(
        permission: PermissionRequest,
        chatTitle: String? = nil,
        serverName: String? = nil,
        createdAt: Date = Date()
    ) {
        self.init(
            id: permission.id,
            sessionID: permission.sessionID,
            action: permission.action,
            resources: permission.resources,
            message: permission.message,
            chatTitle: chatTitle,
            serverName: serverName,
            createdAt: createdAt
        )
    }
}

/// What a notification action does with the permission. The decision is sent to
/// the server as it is (`once`, `always` or `reject`), from the notification,
/// without opening the app.
enum PermissionDecision: String, Codable, CaseIterable, Identifiable {
    case once
    case always
    case reject

    var id: String { rawValue }

    /// Value the server expects in `decision`.
    var decision: String { rawValue }

    /// Identifier of its notification action.
    var actionID: String { PermissionAlerts.actionPrefix + rawValue }

    /// Button title, in the app's language.
    var title: String {
        switch self {
        case .once: return L("Una vez", "Once")
        case .always: return L("Siempre", "Always")
        case .reject: return L("Rechazar", "Reject")
        }
    }

    var isDestructive: Bool { self == .reject }

    init?(actionID: String) {
        guard actionID.hasPrefix(PermissionAlerts.actionPrefix) else { return nil }
        self.init(rawValue: String(actionID.dropFirst(PermissionAlerts.actionPrefix.count)))
    }
}

/// Identifiers, copy and pure rules of the permission notifications. The copy
/// is built here, away from UserNotifications, so it can be checked; the
/// notification itself (and what answering in the background needs) lives in
/// `PermissionNotifier`.
enum PermissionAlerts {
    static let categoryID = "opencode.permission"
    static let actionPrefix = "opencode.permission."
    static let notificationPrefix = "opencode.permission.alert."
    /// Where the pending permissions are saved for the notification actions.
    static let storageKey = "opencode.permission.alerts.v1"
    /// Whether the user wants these notifications (on unless turned off).
    static let enabledKey = "opencode.permission.notifications"

    /// More than this is dropped: a permission that old is no longer waiting.
    static let maxAge: TimeInterval = 60 * 60 * 12

    static func notificationID(for requestID: String) -> String {
        notificationPrefix + requestID
    }

    static func requestID(fromNotificationID identifier: String) -> String? {
        guard identifier.hasPrefix(notificationPrefix) else { return nil }
        return String(identifier.dropFirst(notificationPrefix.count))
    }

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    static func storeEnabled(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: enabledKey)
    }

    /// Title of the notification: the chat's name, or the app's if it has none.
    static func title(_ alert: PendingPermissionAlert) -> String {
        let trimmed = alert.chatTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let permission = L("Permiso", "Permission")
        guard !trimmed.isEmpty else {
            return L("Permiso de OpenCode", "OpenCode permission")
        }
        return "\(permission) · \(trimmed)"
    }

    /// Body of the notification: what is asked, the question and the server.
    static func body(_ alert: PendingPermissionAlert) -> String {
        var lines = [alert.summary]
        if let message = alert.message?.trimmingCharacters(in: .whitespacesAndNewlines),
           !message.isEmpty {
            lines.append(message)
        }
        if let line = context(alert) {
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// The chat, or the server, under the detail: only what is known.
    static func context(_ alert: PendingPermissionAlert) -> String? {
        let chat = alert.chatTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let server = alert.serverName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !chat.isEmpty { return chat }
        if !server.isEmpty { return server }
        return nil
    }
}

/// The permissions that still need an answer, as last seen through the event
/// stream or on the server. It is saved to `UserDefaults` so a notification
/// action can answer after iOS has suspended or closed the app, and so the same
/// permission never posts twice.
struct PermissionAlertStore: Codable, Equatable {
    private(set) var pending: [PendingPermissionAlert] = []

    var isEmpty: Bool { pending.isEmpty }

    func alert(id: String) -> PendingPermissionAlert? {
        pending.first { $0.id == id }
    }

    func alerts(sessionID: String) -> [PendingPermissionAlert] {
        pending.filter { $0.sessionID == sessionID }
    }

    /// Adds a permission; `false` when it was already there.
    @discardableResult
    mutating func add(_ alert: PendingPermissionAlert) -> Bool {
        guard !pending.contains(where: { $0.id == alert.id }) else { return false }
        pending.append(alert)
        return true
    }

    @discardableResult
    mutating func remove(id: String) -> Bool {
        let before = pending.count
        pending.removeAll { $0.id == id }
        return pending.count != before
    }

    mutating func remove(sessionID: String) {
        pending.removeAll { $0.sessionID == sessionID }
    }

    /// Drops whatever is not in `found`: it was answered from another device,
    /// was interrupted or the server no longer waits for it.
    @discardableResult
    mutating func keep(_ found: [PendingPermissionAlert]) -> [String] {
        let ids = Set(found.map(\.id))
        let dropped = pending.filter { !ids.contains($0.id) }.map(\.id)
        pending.removeAll { !ids.contains($0.id) }
        return dropped
    }

    /// Drops the permissions that are too old to still be waiting.
    @discardableResult
    mutating func prune(now: Date = Date(), maxAge: TimeInterval = PermissionAlerts.maxAge) -> [String] {
        let dropped = pending
            .filter { now.timeIntervalSince($0.createdAt) > maxAge }
            .map(\.id)
        pending.removeAll { now.timeIntervalSince($0.createdAt) > maxAge }
        return dropped
    }

    static func decode(_ data: Data?) -> PermissionAlertStore {
        guard let data else { return PermissionAlertStore() }
        return (try? JSONDecoder().decode(PermissionAlertStore.self, from: data))
            ?? PermissionAlertStore()
    }

    func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }
}
