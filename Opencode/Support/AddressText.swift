import Foundation

/// Address rules shared by the browser and pairing: only http/https are
/// accepted, and typing `ftp://…` or `mailto:…` is rejected instead of being
/// turned into an address with the scheme in front.
enum AddressText {
    /// The scheme if the text starts with an explicit one (`ftp://…`). A port's
    /// two dots do not count: `localhost:3000` is not a scheme.
    static func schemePrefix(_ value: String) -> String? {
        guard let range = value.range(
            of: "^[A-Za-z][A-Za-z0-9+.-]*://",
            options: .regularExpression
        ) else {
            return nil
        }

        return String(value[range].dropLast(3)).lowercased()
    }

    static func isWebScheme(_ scheme: String) -> Bool {
        scheme == "http" || scheme == "https"
    }
}
