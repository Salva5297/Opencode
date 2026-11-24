import XCTest
@testable import OpencodeCore

/// Las comprobaciones que la app ejecuta en **Ajustes → Comprobaciones internas**
/// tienen que pasar también aquí: son la misma lógica.
final class SelfCheckTests: XCTestCase {
    func testEveryInternalCheckPasses() {
        let results = SelfCheck.run()
        XCTAssertFalse(results.isEmpty, "La app no tiene comprobaciones internas")

        let failures = results.filter { !$0.passed }.map(\.name)
        XCTAssertTrue(failures.isEmpty, "Comprobaciones fallidas: \(failures.joined(separator: ", "))")
    }

    func testResultIdentifiersAreUnique() {
        let ids = SelfCheck.run().map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }
}

final class LocalizationTests: XCTestCase {
    func testTranslatesWithCurrentLanguage() {
        withLanguage(.spanish) {
            XCTAssertEqual(L("Hola", "Hello"), "Hola")
        }
        withLanguage(.english) {
            XCTAssertEqual(L("Hola", "Hello"), "Hello")
        }
    }

    func testExplicitLanguages() {
        XCTAssertTrue(AppLanguage.english.isEnglish)
        XCTAssertFalse(AppLanguage.spanish.isEnglish)
        XCTAssertEqual(AppLanguage(rawValue: "english"), .english)
        XCTAssertNil(AppLanguage(rawValue: "frances"))
    }

    func testStoredLanguageFallsBackToSystem() {
        let defaults = Fixture.defaults()
        XCTAssertEqual(AppLanguage.stored(defaults: defaults), .system)

        AppLanguage.english.save(defaults: defaults)
        XCTAssertEqual(AppLanguage.stored(defaults: defaults), .english)

        AppLanguage.system.save(defaults: defaults)
        XCTAssertEqual(AppLanguage.stored(defaults: defaults), .system)
    }

    func testLabelsAreAlwaysWritten() {
        for language in AppLanguage.allCases {
            XCTAssertFalse(language.label.isEmpty)
            XCTAssertEqual(language.id, language.rawValue)
        }
    }
}
