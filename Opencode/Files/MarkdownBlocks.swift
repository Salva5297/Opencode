import Foundation

/// Markdown en bloques, sin SwiftUI: lo interpretan la vista previa de un
/// fichero y la respuesta del agente en el chat. Cubre lo habitual de un README
/// (títulos, párrafos, listas, citas y bloques de código); el texto en línea lo
/// interpreta después `AttributedString`.
enum MarkdownBlock: Equatable {
    case heading(Int, String)
    case paragraph(String)
    case bullet(Int, String)
    case numbered(Int, String, String)
    case rule
    case quote(String)
    case code(String?, String)

    static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var code: [String] = []
        var codeLanguage = ""
        var inCode = false

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(paragraph.joined(separator: " ")))
            paragraph.removeAll(keepingCapacity: true)
        }

        func flushCode() {
            guard !code.isEmpty else { return }
            let language = codeLanguage.trimmingCharacters(in: .whitespaces)
            blocks.append(.code(language.isEmpty ? nil : language, code.joined(separator: "\n")))
            code.removeAll(keepingCapacity: true)
            codeLanguage = ""
        }

        for raw in text.components(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if inCode {
                    flushCode()
                } else {
                    flushParagraph()
                    codeLanguage = String(trimmed.dropFirst(3))
                }
                inCode.toggle()
                continue
            }

            if inCode {
                code.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            if let heading = heading(from: trimmed) {
                flushParagraph()
                blocks.append(heading)
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                blocks.append(.rule)
                continue
            }

            if let item = numbered(from: line) {
                flushParagraph()
                blocks.append(item)
                continue
            }

            if let item = bullet(from: line) {
                flushParagraph()
                blocks.append(item)
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                blocks.append(.quote(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)))
                continue
            }

            paragraph.append(trimmed)
        }

        flushParagraph()
        flushCode()
        return blocks
    }

    private static func heading(from line: String) -> MarkdownBlock? {
        let hashes = line.prefix { $0 == "#" }
        guard !hashes.isEmpty, hashes.count <= 6 else { return nil }
        let rest = line.dropFirst(hashes.count)
        guard rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return .heading(hashes.count, title)
    }

    /// Listas ordenadas: `1. texto`.
    private static func numbered(from line: String) -> MarkdownBlock? {
        var indent = 0
        var index = line.startIndex
        while index < line.endIndex, line[index] == " " {
            indent += 1
            index = line.index(after: index)
        }
        guard index < line.endIndex else { return nil }

        let rest = line[index...]
        let digits = rest.prefix { $0.isNumber }
        guard !digits.isEmpty else { return nil }

        let after = rest.dropFirst(digits.count)
        guard after.hasPrefix(". ") else { return nil }

        let text = String(after.dropFirst(2))
        return .numbered(indent / 2, String(digits) + ".", text)
    }

    private static func bullet(from line: String) -> MarkdownBlock? {
        var indent = 0
        var index = line.startIndex
        while index < line.endIndex, line[index] == " " {
            indent += 1
            index = line.index(after: index)
        }
        guard index < line.endIndex else { return nil }

        let rest = line[index...]
        let markers = ["- ", "* ", "+ "]
        for marker in markers where rest.hasPrefix(marker) {
            return .bullet(indent / 2, String(rest.dropFirst(marker.count)))
        }
        return nil
    }
}
