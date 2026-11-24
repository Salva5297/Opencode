import CoreGraphics
import Foundation

/// Troceado de un fichero para el visor: líneas mostradas, columna de
/// números y ancho de la columna. Es lógica pura (sin SwiftUI) para poder
/// probarla y medirla fuera de la app.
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

    /// Números de línea alineados a la derecha dentro de un solo texto.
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
