import Foundation
import XCTest
@testable import OpencodeCore

/// Utilidades compartidas por las pruebas.
enum Fixture {
    /// Decodifica JSON de un literal de cadena. Falla la prueba si no es válido.
    static func json(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> JSONValue {
        guard let value = JSONValue.parse(Data(text.utf8)) else {
            XCTFail("JSON inválido en la prueba: \(text)", file: file, line: line)
            return .null
        }
        return value
    }

    /// `UserDefaults` aislado para no tocar los del Mac.
    static func defaults(function: String = #function) -> UserDefaults {
        let name = "opencode.tests.\(function).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}

extension XCTestCase {
    /// Ejecuta `body` con `AppLanguage.current` cambiado y restaura el original.
    func withLanguage(_ language: AppLanguage, _ body: () throws -> Void) rethrows {
        let original = AppLanguage.current
        AppLanguage.current = language
        defer { AppLanguage.current = original }
        try body()
    }
}
