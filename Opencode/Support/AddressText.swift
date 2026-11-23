import Foundation

/// Reglas de direcciones que comparten el navegador y el emparejamiento: solo
/// se aceptan http/https, y escribir `ftp://…` o `mailto:…` se rechaza en vez
/// de convertirse en una dirección con el esquema delante.
enum AddressText {
    /// Esquema si el texto empieza por uno explícito (`ftp://…`). Los dos
    /// puntos de un puerto no cuentan: `localhost:3000` no es un esquema.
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
