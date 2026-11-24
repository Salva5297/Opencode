import XCTest
@testable import OpencodeCore

final class FileEntryTests: XCTestCase {
    func testNormalizationAndName() {
        XCTAssertEqual(FileEntry(path: "config/agents/", isDirectory: true).normalizedPath, "config/agents")
        XCTAssertEqual(FileEntry(path: "config/agents/", isDirectory: true).name, "agents")
        XCTAssertEqual(FileEntry(path: "README.md", isDirectory: false).name, "README.md")
        XCTAssertEqual(FileEntry(path: "/", isDirectory: true).name, "")
    }

    func testIsChild() {
        XCTAssertTrue(FileEntry(path: "Sources/App.swift", isDirectory: false).isChild(of: "Sources"))
        XCTAssertFalse(FileEntry(path: "Sources/Deep/App.swift", isDirectory: false).isChild(of: "Sources"))
        XCTAssertTrue(FileEntry(path: "README.md", isDirectory: false).isChild(of: ""))
        XCTAssertTrue(FileEntry(path: "README.md", isDirectory: false).isChild(of: "/"))

        let entry = FileEntry(path: "config/agents/builder.md", isDirectory: false)
        XCTAssertTrue(entry.isChild(of: "config/agents"))
        XCTAssertFalse(entry.isChild(of: "config"))
        XCTAssertFalse(entry.isChild(of: "other"))
    }

    func testParse() throws {
        let directory = try XCTUnwrap(FileEntry.parse(Fixture.json(#"{"path":"config","type":"directory"}"#)))
        XCTAssertTrue(directory.isDirectory)
        XCTAssertEqual(directory.path, "config")

        let file = try XCTUnwrap(FileEntry.parse(Fixture.json(#"{"path":"a.txt"}"#)))
        XCTAssertFalse(file.isDirectory)

        XCTAssertNil(FileEntry.parse(Fixture.json(#"{"type":"file"}"#)))
        XCTAssertNil(FileEntry.parse(Fixture.json(#"{"path":""}"#)))
    }

    func testRowCarriesDepth() {
        let row = FileTreeRow(entry: FileEntry(path: "a/b", isDirectory: true), depth: 2)
        XCTAssertEqual(row.id, "a/b")
        XCTAssertEqual(row.path, "a/b")
        XCTAssertEqual(row.name, "b")
        XCTAssertTrue(row.isDirectory)
        XCTAssertEqual(row.depth, 2)
    }
}

final class FilesTreeModelTests: XCTestCase {
    func testAbsolute() {
        XCTAssertEqual(FilesTreeModel.absolute(""), "/")
        XCTAssertEqual(FilesTreeModel.absolute("   "), "/")
        XCTAssertEqual(FilesTreeModel.absolute("/"), "/")
        XCTAssertEqual(FilesTreeModel.absolute("/home/ana/proyecto/"), "/home/ana/proyecto")
        XCTAssertEqual(FilesTreeModel.absolute("home/ana"), "/home/ana")
        XCTAssertEqual(FilesTreeModel.absolute("/home/ana///"), "/home/ana")
    }

    func testKey() {
        XCTAssertEqual(FilesTreeModel.key("/config/agents/"), "config/agents")
        XCTAssertEqual(FilesTreeModel.key("config"), "config")
        XCTAssertEqual(FilesTreeModel.key("/"), "")
        XCTAssertEqual(FilesTreeModel.key(""), "")
    }
}

final class TextLayoutTests: XCTestCase {
    func testSplitsEveryLine() {
        let table = TextLayout.table("# Título\n\n```\ncode\n```\ntexto", limit: 4000)
        let all = "# Título\n\n```\ncode\n```\ntexto".components(separatedBy: "\n")

        XCTAssertEqual(table.lines.count, all.count)
        XCTAssertEqual(table.lines.first, "# Título")
        XCTAssertEqual(table.lines.last, "texto")
        XCTAssertEqual(table.totalLines, all.count)
        XCTAssertFalse(table.truncated)
        XCTAssertEqual(table.text, table.lines.joined(separator: "\n"))
    }

    func testTruncatesHugeFile() {
        let text = String(repeating: "línea de código con palabras\n", count: 12_000)
        let started = Date()
        let table = TextLayout.table(text, limit: 4000)
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertEqual(table.totalLines, 12_001)
        XCTAssertEqual(table.lines.count, 4000)
        XCTAssertTrue(table.truncated)
        XCTAssertGreaterThan(table.gutterWidth, 0)
        XCTAssertLessThan(elapsed, 0.3, "Trocear un fichero grande debe ser rápido")
    }

    func testEmptyFileStillHasOneLine() {
        let table = TextLayout.table("", limit: 10)
        XCTAssertEqual(table.lines.count, 1)
        XCTAssertEqual(table.lines.first, "")
        XCTAssertEqual(table.numbers, "1")
    }

    func testNumberColumnAlignment() {
        let column = TextLayout.numberColumn(upTo: 9)
        let wide = TextLayout.numberColumn(upTo: 120)

        XCTAssertEqual(column.components(separatedBy: "\n").count, 9)
        XCTAssertEqual(wide.components(separatedBy: "\n").count, 120)
        XCTAssertTrue(wide.hasPrefix("  1\n  2"))
        XCTAssertTrue(wide.hasSuffix("120"))
        XCTAssertEqual(TextLayout.numberColumn(upTo: 0), "1")
    }

    func testGutterWidthGrowsWithDigits() {
        XCTAssertEqual(TextLayout.gutterWidth(for: 0), 26)
        XCTAssertEqual(TextLayout.gutterWidth(for: 9), 26)
        XCTAssertEqual(TextLayout.gutterWidth(for: 120), 37)
        XCTAssertGreaterThan(TextLayout.gutterWidth(for: 1000), TextLayout.gutterWidth(for: 120))
    }
}
