import SwiftUI

/// Vista previa de un fichero Markdown. Cubre lo habitual de un README
/// (títulos, párrafos, listas, citas y bloques de código) sin depender de
/// librerías externas; el texto en línea se interpreta con el propio Markdown
/// de `AttributedString` y los bloques de código se resaltan con el mismo
/// resaltador del visor.
struct MarkdownPreview: View {
    let text: String

    private let blocks: [MarkdownBlock]

    init(text: String) {
        self.text = text
        self.blocks = MarkdownBlock.parse(text)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { item in
                    block(item.element)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func block(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inline(text))
                .font(OCTheme.mono(headingSize(level), weight: .semibold))
                .foregroundStyle(OCTheme.textBright)
                .padding(.top, 4)

        case .paragraph(let text):
            Text(inline(text))
                .font(OCTheme.mono(12))
                .foregroundStyle(OCTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

        case .bullet(let level, let text):
            HStack(alignment: .top, spacing: 6) {
                Text("•")
                    .font(OCTheme.mono(12))
                    .foregroundStyle(OCTheme.textMuted)
                Text(inline(text))
                    .font(OCTheme.mono(12))
                    .foregroundStyle(OCTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(level) * 14)

        case .numbered(let level, let marker, let text):
            HStack(alignment: .top, spacing: 6) {
                Text(marker)
                    .font(OCTheme.mono(12, weight: .medium))
                    .foregroundStyle(OCTheme.textMuted)
                Text(inline(text))
                    .font(OCTheme.mono(12))
                    .foregroundStyle(OCTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(level) * 14)

        case .rule:
            Rectangle()
                .fill(OCTheme.border)
                .frame(height: 1)
                .padding(.vertical, 4)

        case .quote(let text):
            Text(inline(text))
                .font(OCTheme.mono(12))
                .italic()
                .foregroundStyle(OCTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(OCTheme.border)
                        .frame(width: 2)
                }

        case .code(let language, let text):
            MarkdownCodeBlock(text: text, language: language)
        }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return 18
        case 2: return 15
        case 3: return 13
        default: return 12
        }
    }

    private func inline(_ value: String) -> AttributedString {
        (try? AttributedString(
            markdown: value,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        )) ?? AttributedString(value)
    }
}

/// Bloque de código de un Markdown: resaltado según el lenguaje del fence y
/// desplazable en horizontal, como en el resto de la app.
private struct MarkdownCodeBlock: View {
    let text: String
    let language: String?

    @State private var lines: [SyntaxHighlighter.HighlightedLine] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let language, !language.isEmpty {
                Text(language)
                    .font(OCTheme.mono(9, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(0.8)
                    .foregroundStyle(OCTheme.textFaint)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { line in
                        Text(line.attributed)
                            .font(OCTheme.mono(10.5))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                .fill(OCTheme.surfaceRaised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OCTheme.radiusControl, style: .continuous)
                .stroke(OCTheme.borderSoft, lineWidth: 1)
        )
        .task(id: text) {
            let name = (language?.isEmpty == false) ? "block.\(language ?? "")" : "block.txt"
            lines = await Task.detached(priority: .userInitiated) {
                SyntaxHighlighter.lines(text, path: name)
            }.value
        }
    }
}

enum MarkdownBlock {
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
