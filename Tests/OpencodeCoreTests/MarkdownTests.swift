import XCTest
@testable import OpencodeCore

/// El Markdown de las respuestas y de la vista previa: un bloque por línea de
/// significado, sin depender de librerías.
final class MarkdownBlockTests: XCTestCase {
    func testHeadings() {
        let blocks = MarkdownBlock.parse("# Uno\n\n### Tres\n\n####### Siete")
        XCTAssertEqual(blocks, [
            .heading(1, "Uno"),
            .heading(3, "Tres"),
            .paragraph("####### Siete")
        ])
    }

    func testBulletsWithIndent() {
        let blocks = MarkdownBlock.parse("- uno\n  - dentro\n* otro")
        XCTAssertEqual(blocks, [
            .bullet(0, "uno"),
            .bullet(1, "dentro"),
            .bullet(0, "otro")
        ])
    }

    func testNumberedList() {
        let blocks = MarkdownBlock.parse("1. primero\n2. segundo")
        XCTAssertEqual(blocks, [
            .numbered(0, "1.", "primero"),
            .numbered(0, "2.", "segundo")
        ])
    }

    func testCodeFenceKeepsItsLinesAndLanguage() {
        let blocks = MarkdownBlock.parse("""
        Antes

        ```swift
        let x = 1
          let y = 2
        ```
        """)
        XCTAssertEqual(blocks, [
            .paragraph("Antes"),
            .code("swift", "let x = 1\n  let y = 2")
        ])
    }

    func testQuoteAndRule() {
        let blocks = MarkdownBlock.parse("> cita\n---")
        XCTAssertEqual(blocks, [.quote("cita"), .rule])
    }

    func testParagraphsJoinLinesAndSplitOnBlankOnes() {
        let blocks = MarkdownBlock.parse("una línea\notra línea\n\ny un párrafo")
        XCTAssertEqual(blocks, [
            .paragraph("una línea otra línea"),
            .paragraph("y un párrafo")
        ])
    }

    func testAnAnswerWithListsAndCode() {
        let answer = """
        Hecho. Esto es lo que cambié:

        - `Package.swift`: el paquete compila el modelo nuevo
        - `ChatPane.swift`: la barra del turno

        ```sh
        swift test
        ```
        """
        let blocks = MarkdownBlock.parse(answer)
        XCTAssertEqual(blocks.count, 4)
        XCTAssertEqual(blocks.first, .paragraph("Hecho. Esto es lo que cambié:"))
        XCTAssertEqual(blocks[1], .bullet(0, "`Package.swift`: el paquete compila el modelo nuevo"))
        XCTAssertEqual(blocks.last, .code("sh", "swift test"))
    }

    func testEmptyTextHasNoBlocks() {
        XCTAssertTrue(MarkdownBlock.parse("").isEmpty)
        XCTAssertTrue(MarkdownBlock.parse("\n\n").isEmpty)
    }
}
