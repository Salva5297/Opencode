import Foundation

/// Idioma de la app. Se guarda en `UserDefaults` y `L(_:_:)` devuelve el texto
/// en el idioma elegido; `system` sigue al idioma del iPhone.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case spanish
    case english

    static let storageKey = "opencode.language.v1"

    /// El idioma en vigor ahora mismo. `AppModel` lo actualiza al cambiarlo.
    nonisolated(unsafe) static var current: AppLanguage = AppLanguage.stored()

    var id: String { rawValue }

    static func stored(defaults: UserDefaults = .standard) -> AppLanguage {
        guard let raw = defaults.string(forKey: storageKey),
              let value = AppLanguage(rawValue: raw)
        else {
            return .system
        }
        return value
    }

    var isEnglish: Bool {
        switch self {
        case .english:
            return true
        case .spanish:
            return false
        case .system:
            let code = Locale.preferredLanguages.first ?? ""
            return !(code.hasPrefix("es") || code.hasPrefix("ca") || code.hasPrefix("gl"))
        }
    }

    var label: String {
        switch self {
        case .system: return L("Sistema", "System")
        case .spanish: return "Español"
        case .english: return "English"
        }
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.storageKey)
        AppLanguage.current = self
    }
}

/// Texto en el idioma de la app. Se escribe el español y el inglés en la
/// misma línea para que no se pierda ninguna traducción.
func L(_ spanish: String, _ english: String) -> String {
    AppLanguage.current.isEnglish ? english : spanish
}
