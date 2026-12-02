import CoreGraphics
import Foundation

/// Splitting a file for the viewer: lines shown, number column and column
/// width. It is pure logic (no SwiftUI) so it can be tested and measured
/// outside the app.
enum TextLayout {
    struct Table {
        var lines: [String]
        var text: String
        var numbers: String
        var gutterWidth: CGFloat
        var totalLines: Int
        var truncated: Bool
    }

    static func table(_ value: String, limit: Int) -> Table {
        let all = value.components(separatedBy: "\n")
        let truncated = all.count > limit
        let lines = truncated ? Array(all.prefix(limit)) : all
        let text = lines.joined(separator: "\n")

        return Table(
            lines: lines,
            text: text,
            numbers: numberColumn(upTo: lines.count),
            gutterWidth: gutterWidth(for: lines.count),
            totalLines: all.count,
            truncated: truncated
        )
    }

    /// Line numbers right-aligned inside a single text.
    static func numberColumn(upTo count: Int) -> String {
        let safe = max(count, 1)
        let width = String(safe).count
        return (1...safe)
            .map { String(repeating: " ", count: width - String($0).count) + String($0) }
            .joined(separator: "\n")
    }

    static func gutterWidth(for count: Int) -> CGFloat {
        let digits = CGFloat(String(max(count, 1)).count)
        return max(26, digits * 7 + 16)
    }
}
