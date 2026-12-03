import ActivityKit
import Foundation
import TurnActivityKit

/// The turn in the Dynamic Island and on the Lock Screen.
///
/// One activity at a time: the chat that is working. It is started when the
/// agent begins and kept in step while it runs —at most one update every couple
/// of seconds, because the agent writes many times a second and the island does
/// not need each one— and, when the turn ends, it says how it went and **stays
/// there** until the user taps it or opens the app.
///
/// It is started while the app is open on purpose: iOS does not let a suspended
/// app start one, so this is what makes it there the moment the app is sent to
/// the background.
@MainActor
final class TurnLiveActivity {
    static let shared = TurnLiveActivity()

    private var activity: Activity<TurnActivityAttributes>?
    private var lastState: TurnActivityAttributes.ContentState?
    private var lastUpdate = Date.distantPast
    /// The session showing now in the island.
    private var owner: String?
    /// When the turn that owns the island started: with two chats working, the
    /// one that started later takes it, and the other does not take it back.
    private var ownerStartedAt: Date?

    /// Two updates closer than this are dropped, unless the phase changed: a
    /// progress line that moves on every delta would update twenty times a
    /// second for nothing.
    private let interval: TimeInterval = 1.5

    /// Whether the user allows Live Activities in iOS Settings.
    var isAvailable: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    // MARK: - Following a turn

    /// The chat's turn as it is right now. The chat calls it on every publish,
    /// at most every 50 ms while the agent writes.
    func report(
        sessionID: String,
        chatTitle: String,
        turn: AgentActivity,
        waiting: Bool
    ) {
        guard isAvailable else { return }
        show(
            sessionID: sessionID,
            chatTitle: chatTitle,
            state: Self.state(of: turn, waiting: waiting)
        )
    }

    /// The turn stopped: the card says how it went and **stays** on the island
    /// and on the Lock Screen until the user taps it or opens the app.
    ///
    /// It used to go away on its own after a few seconds —and at once when it
    /// had no outcome—, so the end of the turn was rarely read. The app ends
    /// the finished cards when it is opened (see `dismissFinished`).
    func finish(sessionID: String, outcome: TurnOutcome) {
        guard owner == sessionID else { return }
        guard let activity else {
            // The system took it away (the user swiped it, or the app was
            // opened again): nothing is left to say.
            owner = nil
            ownerStartedAt = nil
            lastState = nil
            return
        }

        guard let state = Self.closing(outcome, from: lastState) else {
            // No previous state to close: the card is withdrawn rather than
            // left saying that the turn is still working.
            self.activity = nil
            owner = nil
            ownerStartedAt = nil
            lastState = nil
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
            return
        }

        lastState = state
        lastUpdate = Date()

        let content = ActivityContent(state: state, staleDate: nil)
        Task { await activity.update(content) }
    }

    /// Ends the cards that already say how their turn went. The app calls it
    /// when the user opens it —or taps the island, which opens the app—: a
    /// finished card goes away when it is tapped or opened, not before.
    func dismissFinished() {
        for card in Activity<TurnActivityAttributes>.activities
        where card.content.state.finished {
            Task { await card.end(nil, dismissalPolicy: .immediate) }
        }

        guard let activity, activity.content.state.finished else { return }
        self.activity = nil
        owner = nil
        ownerStartedAt = nil
        lastState = nil
    }

    // MARK: - Starting, updating and closing

    private func show(
        sessionID: String,
        chatTitle: String,
        state: TurnActivityAttributes.ContentState
    ) {
        guard owner != sessionID else {
            update(state)
            return
        }

        // Two chats working at once: the island keeps the turn that started
        // last instead of jumping from one to the other on every step.
        if let startedAt = ownerStartedAt, state.startedAt < startedAt {
            return
        }

        closeCurrent()

        if let existing = Activity<TurnActivityAttributes>.activities.first(where: {
            $0.attributes.sessionID == sessionID && $0.activityState == .active
        }) {
            activity = existing
        } else {
            activity = try? Activity.request(
                attributes: TurnActivityAttributes(sessionID: sessionID, chatTitle: chatTitle),
                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(300)),
                pushType: nil
            )
        }

        owner = sessionID
        ownerStartedAt = state.startedAt
        lastState = state
        lastUpdate = Date()
    }

    private func update(_ state: TurnActivityAttributes.ContentState) {
        guard let activity else {
            // The system took it away (the user swiped it, or the app was
            // opened again): it is started over on the next report.
            owner = nil
            ownerStartedAt = nil
            return
        }

        guard state != lastState else { return }

        let now = Date()
        let phaseMoved = state.phase != lastState?.phase || state.waiting != lastState?.waiting
        guard phaseMoved || now.timeIntervalSince(lastUpdate) >= interval else { return }

        lastState = state
        lastUpdate = now

        let content = ActivityContent(state: state, staleDate: now.addingTimeInterval(300))
        Task { await activity.update(content) }
    }

    private func closeCurrent() {
        let closing = activity
        activity = nil
        owner = nil
        ownerStartedAt = nil
        lastState = nil
        guard let closing else { return }
        Task { await closing.end(nil, dismissalPolicy: .immediate) }
    }

    // MARK: - Copy

    /// What the agent is doing, in the words the app already uses.
    static func state(
        of turn: AgentActivity,
        waiting: Bool
    ) -> TurnActivityAttributes.ContentState {
        TurnActivityAttributes.ContentState(
            phase: turn.title,
            detail: detail(of: turn),
            symbol: turn.phase.symbol,
            tone: toneName(turn.phase.tone),
            startedAt: turn.startedAt ?? Date(),
            waiting: waiting,
            files: turn.filesChanged.count,
            tokens: turn.tokens
        )
    }

    /// The action of the moment: the command, the path or the error, on one
    /// line, as the turn bar shows it.
    private static func detail(of turn: AgentActivity) -> String {
        [turn.detail, turn.progress]
            .compactMap { value -> String? in
                guard let value, !value.isEmpty else { return nil }
                return ToolPresentation.collapsed(value)
            }
            .joined(separator: " · ")
    }

    private static func toneName(_ tone: AgentActivity.Phase.Tone) -> String {
        switch tone {
        case .success:
            return "success"
        case .warning:
            return "warning"
        case .error:
            return "error"
        case .muted, .neutral:
            return "neutral"
        }
    }

    /// The card of a turn that has ended: what happened instead of what was
    /// happening.
    private static func closing(
        _ outcome: TurnOutcome,
        from last: TurnActivityAttributes.ContentState?
    ) -> TurnActivityAttributes.ContentState? {
        guard var state = last else { return nil }
        state.waiting = false
        state.finished = true

        switch outcome {
        case .finished:
            state.phase = L("Turno terminado", "Turn finished")
            state.detail = ""
            state.symbol = "checkmark"
            state.tone = "success"
        case .failed(let message):
            state.phase = L("Error", "Error")
            state.detail = ToolPresentation.collapsed(message)
            state.symbol = "exclamationmark.triangle.fill"
            state.tone = "error"
        case .interrupted(let message):
            state.phase = L("Detenido", "Interrupted")
            state.detail = ToolPresentation.collapsed(message)
            state.symbol = "stop.fill"
            state.tone = "neutral"
        }

        return state
    }
}
