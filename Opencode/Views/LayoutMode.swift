import SwiftUI

enum LayoutMode: Equatable {
    case folded
    case semiOpen
    case open

    /// Sin una API de posturas de plegable en UIKit, se deduce del ancho: la
    /// pantalla externa es compacta, la interna ancha y la semia bierta deja el
    /// contenido arriba y una segunda pestaña abajo.
    static func resolve(width: CGFloat, sizeClass: UserInterfaceSizeClass?) -> LayoutMode {
        if width < 560 {
            return .folded
        }
        if width < 900 || sizeClass == .compact {
            return .semiOpen
        }
        return .open
    }

    var label: String {
        switch self {
        case .folded:
            return "Pantalla externa"
        case .semiOpen:
            return "Semiabierto"
        case .open:
            return "Abierto"
        }
    }
}
