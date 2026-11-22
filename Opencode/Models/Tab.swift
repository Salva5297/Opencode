import Foundation

/// Una pestaña de la app: un chat de agente, una terminal del servidor o un navegador.
enum Tab: Hashable {
    case chat(sessionID: String)
    case terminal(ptyID: String, cwd: String)
    case browser(url: String, title: String)
}

enum TabKind: String, Codable {
    case chat
    case terminal
    case browser

    var label: String {
        switch self {
        case .chat:
            return "Chat"
        case .terminal:
            return "Terminal"
        case .browser:
            return "Navegador"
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
        }
    }

    var placeholderTitle: String {
        switch self {
        case .chat:
            return "Sesión"
        case .terminal(_, let cwd):
            let name = (cwd as NSString).lastPathComponent
            return name.isEmpty ? "Terminal" : name
        case .browser(_, let title):
            return title.isEmpty ? "Navegador" : title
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

    var browserURL: String? {
        if case .browser(let url, _) = self { return url }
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
    }

    private enum Kind: String, Codable {
        case chat
        case terminal
        case browser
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
        }
    }
}

/// Pestaña con identidad estable: la vista y la persistencia usan `id`, el
/// contenido del servidor vive en `tab`.
struct TabItem: Identifiable, Hashable, Codable {
    let id: UUID
    var tab: Tab
    var titleOverride: String?

    init(id: UUID = UUID(), tab: Tab, titleOverride: String? = nil) {
        self.id = id
        self.tab = tab
        self.titleOverride = titleOverride
    }
}
