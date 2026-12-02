import Foundation
import Security

/// Server passwords are never stored in plain text or in UserDefaults: only
/// in the device's Keychain, one entry per server.
enum Keychain {
    private static let service = "com.salva.Opencode"

    /// Account of the previous version, when there was only one server.
    static let legacyAccount = "server-password"

    static func save(_ password: String, account: String = Keychain.legacyAccount) {
        delete(account: account)
        guard !password.isEmpty, let data = password.data(using: .utf8) else { return }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]

        SecItemAdd(query as CFDictionary, nil)
    }

    static func load(account: String = Keychain.legacyAccount) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else {
            return ""
        }

        return String(data: data, encoding: .utf8) ?? ""
    }

    static func delete(account: String = Keychain.legacyAccount) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        SecItemDelete(query as CFDictionary)
    }
}
