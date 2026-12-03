import ActivityKit
import Foundation

/// The turn the agent is running, as the Dynamic Island and the Lock Screen
/// show it while the app is in the background.
///
/// The copy is built by the app (it is the one that knows the language) and
/// arrives here already written: the extension only paints it.
public struct TurnActivityAttributes: ActivityAttributes {
    /// Everything that changes while the turn runs.
    public struct ContentState: Codable, Hashable {
        /// The phase, in the app's language: «Razonando», «bash en curso».
        public var phase: String
        /// The action of the moment: the command, the path or the error.
        public var detail: String
        /// SF Symbol of the phase.
        public var symbol: String
        /// `neutral`, `success`, `warning` or `error`.
        public var tone: String
        /// When the turn started: the island counts from here on its own.
        public var startedAt: Date
        /// The agent is stopped, waiting for the user to answer.
        public var waiting: Bool
        /// Files the turn has touched so far.
        public var files: Int
        /// Tokens of the turn, when the server publishes them.
        public var tokens: Int?
        /// The turn has ended: the card says how it went and **stays** —on the
        /// island and on the Lock Screen— until the user taps it or opens the
        /// app. It used to vanish on its own before being read.
        public var finished: Bool
        public init(
            phase: String,
            detail: String = "",
            symbol: String = "circle",
            tone: String = "neutral",
            startedAt: Date,
            waiting: Bool = false,
            files: Int = 0,
            tokens: Int? = nil,
            finished: Bool = false
        ) {
            self.phase = phase
            self.detail = detail
            self.symbol = symbol
            self.tone = tone
            self.startedAt = startedAt
            self.waiting = waiting
            self.files = files
            self.tokens = tokens
            self.finished = finished
        }

        /// A card saved by an earlier build has no `finished`: it is read as a
        /// turn still running instead of leaving the activity undecodable.
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            phase = try container.decodeIfPresent(String.self, forKey: .phase) ?? ""
            detail = try container.decodeIfPresent(String.self, forKey: .detail) ?? ""
            symbol = try container.decodeIfPresent(String.self, forKey: .symbol) ?? "circle"
            tone = try container.decodeIfPresent(String.self, forKey: .tone) ?? "neutral"
            startedAt = try container.decodeIfPresent(Date.self, forKey: .startedAt) ?? Date()
            waiting = try container.decodeIfPresent(Bool.self, forKey: .waiting) ?? false
            files = try container.decodeIfPresent(Int.self, forKey: .files) ?? 0
            tokens = try container.decodeIfPresent(Int.self, forKey: .tokens)
            finished = try container.decodeIfPresent(Bool.self, forKey: .finished) ?? false
        }

        enum CodingKeys: String, CodingKey {
            case phase
            case detail
            case symbol
            case tone
            case startedAt
            case waiting
            case files
            case tokens
            case finished
        }
    }

    /// The session the turn belongs to: tapping the island opens its chat.
    public let sessionID: String
    /// The chat's name, so the island says which one it is.
    public let chatTitle: String

    public init(sessionID: String, chatTitle: String) {
        self.sessionID = sessionID
        self.chatTitle = chatTitle
    }

    /// `opencode://session/<id>`: the link the app answers to focus the chat.
    public var deepLink: URL? {
        URL(string: "opencode://session/\(sessionID)")
    }
}
