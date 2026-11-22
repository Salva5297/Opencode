import Foundation

/// Estado de la pestaña que se persiste en el dispositivo. El estado real de
/// cada sesión, terminal o página vive en el servidor o en su propio objeto.
struct WorkspaceState: Codable {
    var tabs: [TabItem] = []
    var activeTabID: UUID?
    var splitTabID: UUID?
    var bottomTabID: UUID?
}

enum WorkspaceStorage {
    private static let key = "opencode.workspace.v1"

    static func load(defaults: UserDefaults = .standard) -> WorkspaceState? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WorkspaceState.self, from: data)
    }

    static func save(_ state: WorkspaceState, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: key)
    }
}
