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
