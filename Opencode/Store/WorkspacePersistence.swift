import Foundation

/// Tab state persisted on the device. Each server has its own workspace. The
/// real state of each session, terminal or page lives on the server or in its
/// own object.
struct WorkspaceState: Codable {
    var tabs: [TabItem] = []
    var activeTabID: UUID?
    var splitTabID: UUID?
    var bottomTabID: UUID?
}

enum WorkspaceStorage {
    /// Key of the previous version, when there was only one server.
    private static let legacyKey = "opencode.workspace.v1"

    static func key(for serverID: UUID?) -> String {
        guard let serverID else { return legacyKey }
        return "opencode.workspace.\(serverID.uuidString)"
    }

    static func load(for serverID: UUID? = nil, defaults: UserDefaults = .standard) -> WorkspaceState? {
        guard let data = defaults.data(forKey: key(for: serverID)) else { return nil }
        return try? JSONDecoder().decode(WorkspaceState.self, from: data)
    }

    static func save(_ state: WorkspaceState, for serverID: UUID? = nil, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: key(for: serverID))
    }

    static func remove(for serverID: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(for: serverID))
    }
}
