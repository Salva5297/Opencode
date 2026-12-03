// swift-tools-version: 6.0
import PackageDescription

/// Type the app and the widget extension share.
///
/// `ActivityAttributes` has to be one single definition both binaries compile
/// against: the app asks for the activity and the extension draws it, and a copy
/// of the struct in each target compiles and then fails to decode in the widget.
let package = Package(
    name: "TurnActivityKit",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "TurnActivityKit", targets: ["TurnActivityKit"])
    ],
    targets: [
        .target(
            name: "TurnActivityKit",
            path: "Sources/TurnActivityKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
