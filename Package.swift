// swift-tools-version: 6.0
import PackageDescription

/// Test suite for the app's pure logic.
///
/// The app itself is built with `Opencode.xcodeproj`. This package does not
/// bundle it: it compiles only the files without SwiftUI or UIKit so that
/// `swift test` runs on the Mac, with no simulator and no server. A new pure
/// logic file has to be added to `coreSources` too, and the Xcode project picks
/// it up on its own (it is a synchronized group).
let coreSources = [
    "Models/AgentActivity.swift",
    "Models/ChatModels.swift",
    "Models/ConnectionSettings.swift",
    "Models/FileModels.swift",
    "Models/PermissionAlerts.swift",
    "Models/PtyModels.swift",
    "Models/ServerCatalog.swift",
    "Models/ServerPairing.swift",
    "Models/Tab.swift",
    "Networking/EventStream.swift",
    "Networking/OpenCodeClient.swift",
    "Networking/PairingHandshake.swift",
    "Networking/PtySocket.swift",
    "Networking/TailscaleStatus.swift",
    "Browser/BrowserURL.swift",
    "Files/FilesTreeModel.swift",
    "Files/MarkdownBlocks.swift",
    "Files/TextLayout.swift",
    "Store/WorkspacePersistence.swift",
    "Support/AddressText.swift",
    "Support/JSONValue.swift",
    "Support/Localization.swift",
    "Support/SelfCheck.swift",
    "Support/VoiceText.swift",
    "Terminal/TerminalKeyTable.swift"
]

let package = Package(
    name: "Opencode",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "OpencodeCore",
            path: "Opencode",
            exclude: [
                "Assets.xcassets",
                "Info.plist",
                // Views and everything that depends on SwiftUI or UIKit cannot
                // be compiled for macOS: they are left out of the package.
                "OpencodeApp.swift",
                "Browser/BrowserPane.swift",
                "Chat/AgentActivityBar.swift",
                "Chat/ChatPane.swift",
                "Chat/ChatSessionModel.swift",
                "Chat/VoiceDictation.swift",
                "Files/FileDocument.swift",
                "Files/FilePane.swift",
                "Files/FilesPane.swift",
                "Files/MarkdownPreview.swift",
                "Networking/Keychain.swift",
                "Store/AppModel.swift",
                "Support/Haptics.swift",
                "Support/Keyboard.swift",
                "Support/OCTheme.swift",
                "Support/SyntaxHighlighter.swift",
                "Terminal/TerminalKeyboard.swift",
                "Terminal/TerminalPane.swift",
                "Terminal/TerminalSession.swift",
                "Views/LayoutMode.swift",
                "Views/PairServerSheet.swift",
                "Views/QRScanner.swift",
                "Views/RootView.swift",
                "Views/ServerPane.swift",
                "Views/ServerQRSheet.swift",
                "Views/SessionsSheet.swift",
                "Views/SettingsView.swift",
                "Views/TabStripView.swift",
                "Views/TailscaleStatusRow.swift"
            ],
            sources: coreSources,
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "OpencodeCoreTests",
            dependencies: ["OpencodeCore"],
            path: "Tests/OpencodeCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
