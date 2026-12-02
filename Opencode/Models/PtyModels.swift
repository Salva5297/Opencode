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

/// Which endpoint the terminal comes from. OpenCode 2.2 has two: `POST /api/pty`
/// (the classic one) and `POST /api/experimental/session/{id}/terminal`, which
/// is the truly interactive one and the only one that works in 2.2. They are
/// told apart by the prefix the server puts on persistent identifiers.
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
