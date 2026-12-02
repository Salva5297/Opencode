import Foundation

/// The app's language. It is stored in `UserDefaults` and `L(_:_:)` returns
/// the text in the chosen language; `system` follows the iPhone's language.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case spanish
    case english

    static let storageKey = "opencode.language.v1"

    /// The language in force right now. `AppModel` updates it when it changes.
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

/// Text in the app's language. The Spanish and the English are written on the
/// same line so that no translation is ever lost.
func L(_ spanish: String, _ english: String) -> String {
    AppLanguage.current.isEnglish ? english : spanish
}
