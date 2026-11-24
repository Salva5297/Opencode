import Foundation

struct PtyInfo: Hashable {
    var id: String
    var title: String
    var cwd: String
    var status: String
    var exitCode: Int?

    var isRunning: Bool { status == "running" }

    static func parse(_ value: JSONValue) -> PtyInfo? {
        guard let id = value["id"]?.stringValue else { return nil }
        return PtyInfo(
            id: id,
            title: value["title"]?.stringValue ?? "Terminal",
            cwd: value["cwd"]?.stringValue ?? "",
            status: value["status"]?.stringValue ?? "running",
            exitCode: value["exitCode"]?.intValue
        )
    }

    static func parseList(_ json: JSONValue) -> [PtyInfo] {
        let values = json["data"]?.arrayValue ?? json.arrayValue ?? []
        return values.compactMap { parse($0) }
    }
}

/// De qué endpoint sale la terminal. OpenCode 2.2 tiene dos: `POST /api/pty`
/// (el clásico) y `POST /api/experimental/session/{id}/terminal`, que es el
/// interactivo de verdad y el único que funciona en 2.2. Se distingue por el
/// prefijo que el servidor pone a los identificadores persistentes.
enum TerminalBackend: Equatable {
    case classic
    case persistent

    var isPersistent: Bool { self == .persistent }

    static func detect(ptyID: String) -> TerminalBackend {
        ptyID.hasPrefix("pty_persistent") ? .persistent : .classic
    }
}

extension PtyInfo {
    var backend: TerminalBackend {
        TerminalBackend.detect(ptyID: id)
    }
}
