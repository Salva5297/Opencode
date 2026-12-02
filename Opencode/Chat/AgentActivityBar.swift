import SwiftUI

/// Fixed bar for the turn in progress: the phase, the action right now, the
/// time and the stop button. It stays in view while the agent works, even if
/// the user is reading further up the thread.
struct AgentActivityBar: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var chat: ChatSessionModel

    var onStop: () -> Void
    /// Brings the thread to the step being shown.
    var onFocus: (() -> Void)?

    /// Start of the watchdog's clock. `TimelineView` takes its schedule as a
    /// value: asking for `Date()` in the body built it again on every frame,
    /// and while the turn runs the bar is drawn up to 20 times a second, so the
    /// count only ever restarted.
    @State private var watchdogStart = Date()

    private var activity: AgentActivity { chat.activity }

    var body: some View {
        HStack(spacing: 8) {
            glyph

            VStack(alignment: .leading, spacing: 1) {
                Text(activity.title)
                    .font(OCTheme.mono(10, weight: .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)

                if !detail.isEmpty {
                    Text(detail)
                        .font(OCTheme.mono(10))
                        .foregroundStyle(OCTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 4)

            if !activity.filesChanged.isEmpty {
                Text("\(activity.filesChanged.count) \(app.t("ficheros", "files"))")
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.textFaint)
            }

            if let tokens = activity.tokens {
                Text(ChatContextUsage.short(tokens))
                    .font(OCTheme.mono(10))
                    .foregroundStyle(OCTheme.textFaint)
            }

            staleLabel
            elapsed

            if !activity.phase.isWaitingPermission {
                Button(app.t("stop", "stop")) { onStop() }
                    .buttonStyle(OCGhostButtonStyle())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.06))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(tint)
                .frame(width: 2)
        }
        .contentShape(Rectangle())
        .onTapGesture { onFocus?() }
        .contextMenu {
            Button {
                UIPasteboard.general.string = [activity.title, detail]
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                Haptics.tap()
            } label: {
                Label(app.t("Copiar el detalle", "Copy the detail"), systemImage: "doc.on.doc")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(app.t("Lleva al paso en curso.", "Scrolls to the current step."))
    }

    /// The action right now: the command, the path, the pattern or the error,
    /// with the tool's progress if it publishes one.
    private var detail: String {
        let pieces = [activity.detail, activity.progress].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return ToolPresentation.collapsed(value)
        }
        return pieces.joined(separator: " · ")
    }

    private var tint: Color {
        switch activity.phase.tone {
        case .warning:
            return OCTheme.amber
        case .error:
            return OCTheme.red
        case .success:
            return OCTheme.green
        case .muted:
            return OCTheme.textMuted
        case .neutral:
            return OCTheme.textSecondary
        }
    }

    @ViewBuilder
    private var glyph: some View {
        switch activity.phase {
        case .idle, .waitingPermission, .waitingForm, .failed, .interrupted, .retrying:
            Image(systemName: activity.phase.symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 12)
                // The lock beats while it waits for an answer: the one thing
                // that needs the user becomes the only thing moving.
                .symbolEffect(
                    .pulse,
                    options: .repeating,
                    isActive: activity.phase.isWaitingPermission
                )
        default:
            ProgressView()
                .controlSize(.mini)
                .tint(tint)
                .frame(width: 12)
        }
    }

    /// The time runs on its own (`Text(timerInterval:)`), with no per-second
    /// tick invalidating the view. A retry shows the countdown.
    @ViewBuilder
    private var elapsed: some View {
        if case let .retrying(_, at, _) = activity.phase {
            Text(
                timerInterval: Date()...max(at, Date().addingTimeInterval(0.5)),
                countsDown: true,
                showsHours: false
            )
            .font(OCTheme.mono(10))
            .monospacedDigit()
            .foregroundStyle(tint)
        } else if let started = activity.startedAt {
            Text(
                timerInterval: started...Date.distantFuture,
                countsDown: false,
                showsHours: false
            )
            .font(OCTheme.mono(10))
            .monospacedDigit()
            .foregroundStyle(OCTheme.textFaint)
        }
    }

    /// The watchdog: if the server has gone quiet, it says so instead of
    /// pretending the agent is working.
    private var staleLabel: some View {
        TimelineView(.periodic(from: watchdogStart, by: 5)) { context in
            if let last = activity.lastEventAt,
               context.date.timeIntervalSince(last) > 20 {
                Text(
                    "\(app.t("sin novedades", "no news")) \(Int(context.date.timeIntervalSince(last))) s"
                )
                .font(OCTheme.mono(10))
                .foregroundStyle(OCTheme.textFaint)
                .lineLimit(1)
            }
        }
    }

    private var accessibilityText: String {
        var parts = [activity.title]
        if !detail.isEmpty { parts.append(detail) }
        if let started = activity.startedAt {
            parts.append("\(Int(Date().timeIntervalSince(started))) s")
        }
        return parts.joined(separator: ", ")
    }
}
