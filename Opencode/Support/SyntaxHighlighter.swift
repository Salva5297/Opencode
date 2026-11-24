import SwiftUI

/// Resaltado de sintaxis del visor de ficheros. Devuelve el texto troceado en
/// líneas ya con sus colores, para que la vista pinte solo las visibles y un
/// fichero grande no se convierta en un `Text` enorme que bloquea la interfaz.
///
/// Reconoce comentarios, cadenas, números, palabras clave y tipos en las
/// extensiones habituales; Markdown tiene su propio resaltado (títulos, código,
/// listas y enlaces).
enum SyntaxHighlighter {
    struct Language {
        var keywords: Set<String> = []
        var lineComments: [String] = []
        var blockComments = false
        var stringDelimiters: Set<Character> = ["\"", "'"]
    }

    /// Una línea lista para pintar: su texto con colores y el texto plano.
    struct HighlightedLine: Identifiable, Hashable {
        let id: Int
        let attributed: AttributedString
        let plain: String
    }

    private static let typeColor = Color(hex: 0xC084FC)

    static func isMarkdown(_ path: String) -> Bool {
        ["md", "markdown", "mdx"].contains((path as NSString).pathExtension.lowercased())
    }

    /// Texto de un fichero troceado en líneas con resaltado.
    static func lines(_ text: String, path: String) -> [HighlightedLine] {
        if isMarkdown(path) {
            return markdownLines(text)
        }
        return codeLines(text, language: language(for: path))
    }

    // MARK: - Código

    private static func codeLines(_ text: String, language: Language) -> [HighlightedLine] {
        let builder = LineBuilder()
        let characters = Array(text)
        var plain = ""
        var index = 0

        func flushPlain() {
            guard !plain.isEmpty else { return }
            builder.add(plain, color: OCTheme.textPrimary)
            plain.removeAll(keepingCapacity: true)
        }

        func append(_ value: String, color: Color) {
            flushPlain()
            builder.add(value, color: color)
        }

        func starts(with token: String, at position: Int) -> Bool {
            let tokenChars = Array(token)
            guard position + tokenChars.count <= characters.count else { return false }
            for offset in 0..<tokenChars.count where characters[position + offset] != tokenChars[offset] {
                return false
            }
            return true
        }

        while index < characters.count {
            let character = characters[index]

            if language.blockComments, starts(with: "/*", at: index) {
                var end = index + 2
                while end < characters.count, !starts(with: "*/", at: end) {
                    end += 1
                }
                end = min(characters.count, end + 2)
                append(String(characters[index..<end]), color: OCTheme.textMuted)
                index = end
                continue
            }

            var matchedLineComment = false
            for token in language.lineComments {
                if starts(with: token, at: index) {
                    var end = index
                    while end < characters.count, characters[end] != "\n" {
                        end += 1
                    }
                    append(String(characters[index..<end]), color: OCTheme.textMuted)
                    index = end
                    matchedLineComment = true
                    break
                }
            }
            if matchedLineComment { continue }

            if language.stringDelimiters.contains(character) {
                var end = index + 1
                var escaped = false
                var closed = false

                while end < characters.count {
                    let current = characters[end]

                    if escaped {
                        escaped = false
                    } else if current == "\\" {
                        escaped = true
                    } else if current == character {
                        end += 1
                        closed = true
                        break
                    } else if current == "\n", character != "`" {
                        // Las cadenas normales no cruzan líneas.
                        break
                    }

                    end += 1
                }

                if !closed, end > characters.count { end = characters.count }
                append(String(characters[index..<min(end, characters.count)]), color: OCTheme.green)
                index = min(end, characters.count)
                continue
            }

            if character.isNumber {
                var end = index
                while end < characters.count,
                      characters[end].isHexDigit || characters[end] == "." || characters[end] == "_" {
                    end += 1
                }
                append(String(characters[index..<end]), color: OCTheme.amber)
                index = end
                continue
            }

            if character.isLetter || character == "_" {
                var end = index
                while end < characters.count,
                      characters[end].isLetter || characters[end].isNumber || characters[end] == "_" {
                    end += 1
                }

                let word = String(characters[index..<end])
                if language.keywords.contains(word) {
                    append(word, color: OCTheme.accent)
                } else if let first = word.first, first.isUppercase {
                    append(word, color: typeColor)
                } else {
                    append(word, color: OCTheme.textPrimary)
                }
                index = end
                continue
            }

            plain.append(character)
            index += 1
        }

        flushPlain()
        return builder.finish()
    }

    // MARK: - Markdown

    private static func markdownLines(_ text: String) -> [HighlightedLine] {
        let builder = LineBuilder()
        let rawLines = text.components(separatedBy: "\n")
        var inFence = false

        for (index, line) in rawLines.enumerated() {
            if index > 0 {
                builder.add("\n", color: OCTheme.textPrimary)
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                builder.add(line, color: OCTheme.textMuted)
                continue
            }

            if inFence {
                builder.add(line, color: OCTheme.green)
                continue
            }

            if let level = headingLevel(trimmed) {
                builder.add(String(line.prefix(level)), color: OCTheme.amber)
                builder.add(String(line.dropFirst(level)), color: OCTheme.textBright)
                continue
            }

            if trimmed.hasPrefix(">") {
                builder.add(line, color: OCTheme.textSecondary)
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                builder.add(line, color: OCTheme.textFaint)
                continue
            }

            if isListMarker(trimmed) {
                builder.add(line, color: OCTheme.textPrimary)
                continue
            }

            inlineMarkdown(line, into: builder)
        }

        return builder.finish()
    }

    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }
        guard !hashes.isEmpty, hashes.count <= 6 else { return nil }
        let rest = line.dropFirst(hashes.count)
        guard rest.first == " " else { return nil }
        return hashes.count
    }

    private static func isListMarker(_ line: String) -> Bool {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
            return true
        }
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty else { return false }
        return line.dropFirst(digits.count).hasPrefix(". ")
    }

    /// Resalta `código`, **negrita** y [enlaces] de una línea de Markdown.
    private static func inlineMarkdown(_ line: String, into builder: LineBuilder) {
        let characters = Array(line)
        var plain = ""

        func flush() {
            guard !plain.isEmpty else { return }
            builder.add(plain, color: OCTheme.textPrimary)
            plain.removeAll(keepingCapacity: true)
        }

        func content(_ range: ArraySlice<Character>, color: Color) {
            flush()
            let value = String(range)
            guard !value.isEmpty else { return }
            builder.add(value, color: color)
        }

        var index = 0
        while index < characters.count {
            let character = characters[index]

            if character == "`" {
                var end = index + 1
                while end < characters.count, characters[end] != "`" {
                    end += 1
                }
                let stop = min(end + 1, characters.count)
                content(characters[index..<stop], color: OCTheme.green)
                index = stop
                continue
            }

            if character == "*", index + 1 < characters.count, characters[index + 1] == "*" {
                var end = index + 2
                while end + 1 < characters.count,
                      !(characters[end] == "*" && characters[end + 1] == "*") {
                    end += 1
                }
                if end + 1 < characters.count {
                    content(characters[index..<(end + 2)], color: OCTheme.textBright)
                    index = end + 2
                    continue
                }
            }

            if character == "[", let close = characters[(index + 1)...].firstIndex(of: "]"),
               close + 1 < characters.count, characters[close + 1] == "(",
               let urlClose = characters[(close + 2)...].firstIndex(of: ")") {
                content(characters[index...urlClose], color: OCTheme.accent)
                index = urlClose + 1
                continue
            }

            plain.append(character)
            index += 1
        }

        flush()
    }

    // MARK: - Constructor de líneas

    private final class LineBuilder {
        private var segments: [[(text: String, color: Color)]] = [[]]

        /// Añade un trozo con su color; los saltos de línea abren línea nueva.
        func add(_ text: String, color: Color) {
            guard !text.isEmpty else { return }
            let parts = text.components(separatedBy: "\n")

            for (index, part) in parts.enumerated() {
                if index > 0 {
                    segments.append([])
                }
                guard !part.isEmpty else { continue }
                segments[segments.count - 1].append((part, color))
            }
        }

        func finish() -> [HighlightedLine] {
            segments.enumerated().map { index, pieces in
                var attributed = AttributedString()
                for piece in pieces {
                    var value = AttributedString(piece.text)
                    value.foregroundColor = piece.color
                    attributed.append(value)
                }

                if pieces.isEmpty {
                    var blank = AttributedString(" ")
                    blank.foregroundColor = OCTheme.textPrimary
                    attributed = blank
                }

                return HighlightedLine(
                    id: index,
                    attributed: attributed,
                    plain: pieces.map(\.text).joined()
                )
            }
        }
    }

    // MARK: - Lenguajes

    private static func language(for path: String) -> Language {
        let ext = (path as NSString).pathExtension.lowercased()

        switch ext {
        case "swift":
            return Language(
                keywords: ["func", "var", "let", "if", "else", "guard", "return", "for", "while",
                           "switch", "case", "default", "struct", "class", "enum", "protocol",
                           "extension", "import", "init", "self", "nil", "true", "false", "try",
                           "catch", "throw", "async", "await", "some", "any", "static", "private",
                           "public", "internal", "fileprivate", "mutating", "override", "where",
                           "in", "defer", "typealias", "inout", "lazy", "weak", "unowned"],
                lineComments: ["//"],
                blockComments: true
            )

        case "js", "jsx", "ts", "tsx", "mjs", "cjs":
            return Language(
                keywords: ["const", "let", "var", "function", "return", "if", "else", "for", "while",
                           "switch", "case", "default", "class", "extends", "new", "import", "export",
                           "from", "async", "await", "try", "catch", "throw", "true", "false",
                           "null", "undefined", "this", "typeof", "interface", "type", "enum"],
                lineComments: ["//"],
                blockComments: true
            )

        case "py", "pyw":
            return Language(
                keywords: ["def", "class", "import", "from", "return", "if", "elif", "else", "for",
                           "while", "try", "except", "finally", "with", "as", "pass", "lambda",
                           "None", "True", "False", "self", "and", "or", "not", "in", "is",
                           "yield", "raise", "global", "nonlocal", "async", "await"],
                lineComments: ["#"],
                stringDelimiters: ["\"", "'"]
            )

        case "rs":
            return Language(
                keywords: ["fn", "let", "mut", "pub", "use", "mod", "struct", "enum", "impl", "trait",
                           "match", "if", "else", "return", "for", "while", "loop", "true", "false",
                           "self", "Self", "Some", "None", "Ok", "Err", "const", "static", "as",
                           "where", "crate", "super", "async", "await", "move", "ref"],
                lineComments: ["//"],
                blockComments: true
            )

        case "go":
            return Language(
                keywords: ["func", "var", "const", "type", "struct", "interface", "package", "import",
                           "return", "if", "else", "for", "range", "go", "defer", "chan", "map",
                           "true", "false", "nil", "switch", "case", "default", "select", "break"],
                lineComments: ["//"],
                blockComments: true
            )

        case "sh", "bash", "zsh", "bashrc", "zshrc", "profile":
            return Language(
                keywords: ["if", "then", "else", "elif", "fi", "for", "do", "done", "case", "esac",
                           "function", "echo", "export", "local", "return", "true", "false",
                           "while", "in", "set", "read", "shift"],
                lineComments: ["#"],
                stringDelimiters: ["\"", "'", "`"]
            )

        case "json":
            return Language(
                keywords: ["true", "false", "null"],
                lineComments: [],
                stringDelimiters: ["\"", "'"]
            )

        case "yml", "yaml", "toml":
            return Language(
                keywords: ["true", "false", "null"],
                lineComments: ["#"],
                stringDelimiters: ["\"", "'"]
            )

        case "html", "htm", "xml", "svg", "plist":
            return Language(
                lineComments: ["<!--"],
                stringDelimiters: ["\"", "'"]
            )

        case "css", "scss", "less":
            return Language(
                lineComments: [],
                blockComments: true,
                stringDelimiters: ["\"", "'"]
            )

        case "sql":
            return Language(
                keywords: ["select", "from", "where", "insert", "into", "values", "update", "set",
                           "delete", "create", "table", "drop", "alter", "join", "left", "right",
                           "on", "group", "by", "order", "limit", "as", "and", "or", "not",
                           "null", "true", "false", "primary", "key", "index"],
                lineComments: ["--"],
                blockComments: true,
                stringDelimiters: ["\"", "'"]
            )

        case "c", "h", "m", "cpp", "cc", "hpp", "java", "kt", "kts", "cs", "php":
            return Language(
                keywords: ["if", "else", "for", "while", "switch", "case", "default", "return",
                           "break", "continue", "class", "struct", "enum", "interface", "public",
                           "private", "protected", "static", "final", "const", "void", "int",
                           "float", "double", "char", "bool", "true", "false", "null", "new",
                           "delete", "try", "catch", "throw", "import", "package", "using", "fun",
                           "val"],
                lineComments: ["//"],
                blockComments: true
            )

        case "rb":
            return Language(
                keywords: ["def", "class", "module", "if", "elsif", "else", "end", "do", "return",
                           "while", "for", "begin", "rescue", "ensure", "true", "false", "nil",
                           "self", "require", "attr_accessor"],
                lineComments: ["#"],
                stringDelimiters: ["\"", "'"]
            )

        default:
            return Language(lineComments: [])
        }
    }
}
