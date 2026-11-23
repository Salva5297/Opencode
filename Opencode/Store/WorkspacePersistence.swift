import Foundation

/// Estado de la pestaña que se persiste en el dispositivo. Cada servidor tiene
/// su propio espacio de trabajo. El estado real de cada sesión, terminal o
/// página vive en el servidor o en su propio objeto.
struct WorkspaceState: Codable {
    var tabs: [TabItem] = []
    var activeTabID: UUID?
    var splitTabID: UUID?
    var bottomTabID: UUID?
}

enum WorkspaceStorage {
    /// Clave de la versión anterior, cuando solo había un servidor.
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
