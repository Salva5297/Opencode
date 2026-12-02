import SwiftUI

enum LayoutMode: Equatable {
    case folded
    case semiOpen
    case open

    /// Without a foldable-posture API in UIKit, it is deduced from the width:
    /// the outer screen is compact, the inner one wide, and half-open leaves the
    /// content on top and a second tab below.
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
