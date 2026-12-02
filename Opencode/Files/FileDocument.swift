import SwiftUI

/// A viewer line: its number, the highlighted text and the plain text.
struct DocumentLine: Identifiable, Hashable {
    let id: Int
    let number: String
    let attributed: AttributedString
    let plain: String
}

/// A server file loaded into its own tab.
///
/// The file is split into lines and highlighted once per load, off the main
/// thread. The view draws only the visible lines, so a 2,000-line README opens
/// instantly instead of trying to lay out a huge `Text` that leaves the tab
/// blank or stuck.
@MainActor
final class FileDocument: ObservableObject {
    let path: String
    let directory: String

    @Published private(set) var text: String?
    @Published private(set) var error: String?
    @Published private(set) var isLoading = false

    @Published private(set) var lines: [DocumentLine] = []
    @Published private(set) var lineCount = 0
    @Published private(set) var truncated = false
    @Published private(set) var gutterWidth: CGFloat = 26
    /// `true` if the lines carry syntax highlighting (not just plain text).
    @Published private(set) var highlighted = false
    @Published private(set) var loadSeconds: Double?

    private var isLoaded = false
    private var generation = 0

    /// Beyond these limits the text is trimmed: a huge list with highlighting
    /// takes long and adds nothing on a phone screen.
    static let maxLines = 20_000
    static let maxHighlightLines = 6_000

    init(path: String, directory: String) {
        self.path = path
        self.directory = directory
    }

    var title: String {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? path : name
    }

    var isMarkdown: Bool {
        SyntaxHighlighter.isMarkdown(path)
    }

    /// File name without the folder, for the header.
    var fileName: String { title }

    func load(client: OpenCodeClient?) async {
        if isLoaded, text != nil { return }
        guard !isLoading else { return }

        guard let client else {
            error = "Sin servidor conectado. Configúralo en Ajustes y vuelve a intentarlo."
            return
        }

        isLoading = true
        defer { isLoading = false }

        generation += 1
        let current = generation

        do {
            let started = Date()
            let value = try await client.readFile(path: path, directory: directory)
            guard current == generation else { return }

            loadSeconds = Date().timeIntervalSince(started)
            error = nil
            isLoaded = true
            text = value
            await prepare(value, generation: current)
        } catch {
            guard current == generation else { return }
            self.error = "No se pudo leer «\(title)»: \(error.localizedDescription)"
        }
    }

    func reload(client: OpenCodeClient?) async {
        isLoaded = false
        text = nil
        error = nil
        lines = []
        lineCount = 0
        truncated = false
        highlighted = false
        await load(client: client)
    }

    // MARK: - Preparation

    private func prepare(_ value: String, generation: Int) async {
        let all = value.components(separatedBy: "\n")
        let isTruncated = all.count > Self.maxLines
        let shown = isTruncated ? Array(all.prefix(Self.maxLines)) : all
        let total = all.count
        let gutter = TextLayout.gutterWidth(for: total)

        guard generation == self.generation else { return }

        lineCount = total
        truncated = isTruncated
        gutterWidth = gutter

        if shown.count > Self.maxHighlightLines {
            highlighted = false
            lines = Self.plainLines(shown)
            return
        }

        let body = shown.joined(separator: "\n")
        let path = self.path
        let pieces = await Task.detached(priority: .userInitiated) {
            SyntaxHighlighter.lines(body, path: path)
        }.value

        guard generation == self.generation else { return }

        highlighted = true
        lines = Self.numbered(pieces)
    }

    private static func plainLines(_ shown: [String]) -> [DocumentLine] {
        let numbers = numberColumn(count: shown.count)
        return shown.enumerated().map { index, line in
            DocumentLine(
                id: index,
                number: numbers[index],
                attributed: AttributedString(line.isEmpty ? " " : line),
                plain: line
            )
        }
    }

    private static func numbered(_ pieces: [SyntaxHighlighter.HighlightedLine]) -> [DocumentLine] {
        let numbers = numberColumn(count: pieces.count)
        return pieces.enumerated().map { index, piece in
            DocumentLine(
                id: index,
                number: numbers[index],
                attributed: piece.attributed,
                plain: piece.plain
            )
        }
    }

    private static func numberColumn(count: Int) -> [String] {
        let width = String(max(count, 1)).count
        return (1...max(count, 1)).map { value in
            let text = String(value)
            return String(repeating: " ", count: max(0, width - text.count)) + text
        }
    }
}
