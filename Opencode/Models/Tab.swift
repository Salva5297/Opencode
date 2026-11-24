import Foundation

/// Una pestaña de la app: un chat de agente, una terminal del servidor o un navegador.
enum Tab: Hashable {
    case chat(sessionID: String)
    case terminal(ptyID: String, cwd: String)
    case browser(url: String, title: String)
    case file(path: String, directory: String)
}

enum TabKind: String, Codable {
    case chat
    case terminal
    case browser
    case file

    var label: String {
        switch self {
        case .chat:
            return "Chat"
        case .terminal:
            return "Terminal"
        case .browser:
            return "Navegador"
        case .file:
            return "Archivo"
        }
    }
}

extension Tab {
    var kind: TabKind {
        switch self {
        case .chat:
            return .chat
        case .terminal:
            return .terminal
        case .browser:
            return .browser
        case .file:
            return .file
        }
    }

    var iconName: String {
        switch self {
        case .chat:
            return "bubble.left.and.text.bubble.right"
        case .terminal:
            return "terminal"
        case .browser:
            return "globe"
        case .file:
            return "doc.text"
        }
    }

    var chatSessionID: String? {
        if case .chat(let sessionID) = self { return sessionID }
        return nil
    }

    var terminalPtyID: String? {
        if case .terminal(let ptyID, _) = self { return ptyID }
        return nil
    }

    var terminalCwd: String? {
        if case .terminal(_, let cwd) = self { return cwd }
        return nil
    }
}

extension Tab: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind
        case sessionID
        case ptyID
        case cwd
        case url
        case title
        case path
        case directory
    }

    private enum Kind: String, Codable {
        case chat
        case terminal
        case browser
        case file
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .chat:
            self = .chat(sessionID: try container.decode(String.self, forKey: .sessionID))
        case .terminal:
            self = .terminal(
                ptyID: try container.decode(String.self, forKey: .ptyID),
                cwd: try container.decodeIfPresent(String.self, forKey: .cwd) ?? ""
            )
        case .browser:
            self = .browser(
                url: try container.decode(String.self, forKey: .url),
                title: try container.decodeIfPresent(String.self, forKey: .title) ?? ""
            )
        case .file:
            self = .file(
                path: try container.decode(String.self, forKey: .path),
                directory: try container.decodeIfPresent(String.self, forKey: .directory) ?? ""
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .chat(let sessionID):
            try container.encode(Kind.chat, forKey: .kind)
            try container.encode(sessionID, forKey: .sessionID)
        case .terminal(let ptyID, let cwd):
            try container.encode(Kind.terminal, forKey: .kind)
            try container.encode(ptyID, forKey: .ptyID)
            try container.encode(cwd, forKey: .cwd)
        case .browser(let url, let title):
            try container.encode(Kind.browser, forKey: .kind)
            try container.encode(url, forKey: .url)
            try container.encode(title, forKey: .title)
        case .file(let path, let directory):
            try container.encode(Kind.file, forKey: .kind)
            try container.encode(path, forKey: .path)
            try container.encode(directory, forKey: .directory)
        }
    }
}

/// Pestaña con identidad estable: la vista y la persistencia usan `id`, el
/// contenido del servidor vive en `tab`.
struct TabItem: Identifiable, Hashable, Codable {
    let id: UUID
    var tab: Tab
    var titleOverride: String?
    /// Nombre que puso el usuario con «Renombrar»; manda sobre el del servidor
    /// y sobre el que la app cachea en `titleOverride`.
    var customTitle: String?

    init(
        id: UUID = UUID(),
        tab: Tab,
        titleOverride: String? = nil,
        customTitle: String? = nil
    ) {
        self.id = id
        self.tab = tab
        self.titleOverride = titleOverride
        self.customTitle = customTitle
    }
}
