import Foundation
import XCTest
@testable import OpencodeCore

/// Utilities shared by the tests.
enum Fixture {
    /// Decodes JSON from a string literal. Fails the test if it is not valid.
    static func json(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> JSONValue {
        guard let value = JSONValue.parse(Data(text.utf8)) else {
            XCTFail("JSON inválido en la prueba: \(text)", file: file, line: line)
            return .null
        }
        return value
    }

    /// Isolated `UserDefaults` so the Mac's are not touched.
    static func defaults(function: String = #function) -> UserDefaults {
        let name = "opencode.tests.\(function).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}

extension XCTestCase {
    /// Runs `body` with `AppLanguage.current` changed and restores the original.
    func withLanguage(_ language: AppLanguage, _ body: () throws -> Void) rethrows {
        let original = AppLanguage.current
        AppLanguage.current = language
        defer { AppLanguage.current = original }
        try body()
    }
}
