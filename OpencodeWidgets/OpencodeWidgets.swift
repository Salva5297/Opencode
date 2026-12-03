import ActivityKit
import SwiftUI
import TurnActivityKit
import WidgetKit

/// The extension's only widget: the turn the agent is running.
///
/// The app starts it when the agent begins working and keeps it in step, so
/// with the app in the background —or the phone in the pocket— the Dynamic
/// Island and the Lock Screen say what it is doing and for how long. A tap
/// opens the chat it belongs to.
struct TurnActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TurnActivityAttributes.self) { context in
            TurnLockScreenView(context: context)
                .widgetURL(context.attributes.deepLink)
                .activityBackgroundTint(Color(hex: 0x0A0A0A))
                .activitySystemActionForegroundColor(Color(hex: 0xFAFAFA))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 5) {
                        Image(systemName: context.state.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(context.state.tint)

                        Text(context.attributes.chatTitle)
                            .font(.mono(12, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xFAFAFA))
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 1) {
                        // El tiempo corre mientras el turno trabaja: cuando
                        // acaba, la tarjeta dice cómo fue y deja de contar.
                        if context.state.finished {
                            Image(systemName: context.state.symbol)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(context.state.tint)
                        } else {
                            elapsedText(since: context.state.startedAt)
                                .font(.mono(12, weight: .medium))
                                .foregroundStyle(Color(hex: 0xA3A3A3))
                        }

                        if let tokens = context.state.tokens, !context.state.finished {
                            Text(TurnFormat.tokens(tokens))
                                .font(.mono(10))
                                .foregroundStyle(Color(hex: 0x737373))
                        }
                    }
                    .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.phase)
                            .font(.mono(11, weight: .semibold))
                            .foregroundStyle(context.state.tint)
                            .lineLimit(1)

                        if !context.state.detail.isEmpty {
                            Text(context.state.detail)
                                .font(.mono(10))
                                .foregroundStyle(Color(hex: 0xA3A3A3))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 2)
                }
            } compactLeading: {
                Image(systemName: context.state.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(context.state.tint)
            } compactTrailing: {
                if context.state.finished {
                    Image(systemName: context.state.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(context.state.tint)
                        .frame(width: 44)
                } else {
                    elapsedText(since: context.state.startedAt)
                        .font(.mono(12, weight: .medium))
                        .foregroundStyle(context.state.tint)
                        .frame(width: 44)
                }
            } minimal: {
                Image(systemName: context.state.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(context.state.tint)
            }
            .widgetURL(context.attributes.deepLink)
            .keylineTint(context.state.tint)
        }
    }

    /// The elapsed time runs on its own: the app does not have to update the
    /// activity every second.
    private func elapsedText(since start: Date) -> some View {
        Text(
            timerInterval: start...Date.distantFuture,
            countsDown: false,
            showsHours: false
        )
        .monospacedDigit()
    }
}

/// The card on the Lock Screen. It is also what the notification area and the
/// StandBy screen show.
struct TurnLockScreenView: View {
    let context: ActivityViewContext<TurnActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: context.state.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(context.state.tint)

                Text(context.attributes.chatTitle)
                    .font(.mono(12, weight: .semibold))
                    .foregroundStyle(Color(hex: 0xFAFAFA))
                    .lineLimit(1)

                Spacer(minLength: 6)

                // Cuando el turno ya ha acabado no hay nada que contar: la
                // tarjeta dice cómo fue y espera a que se pulse.
                if !context.state.finished {
                    Text(
                        timerInterval: context.state.startedAt...Date.distantFuture,
                        countsDown: false,
                        showsHours: false
                    )
                    .font(.mono(11))
                    .monospacedDigit()
                    .foregroundStyle(Color(hex: 0x737373))
                }
            }

            Text(context.state.phase)
                .font(.mono(12, weight: .medium))
                .foregroundStyle(context.state.tint)
                .lineLimit(1)

            if !context.state.detail.isEmpty {
                Text(context.state.detail)
                    .font(.mono(11))
                    .foregroundStyle(Color(hex: 0xA3A3A3))
                    .lineLimit(2)
                    .truncationMode(.middle)
            }

            if context.state.files > 0 || context.state.tokens != nil {
                HStack(spacing: 12) {
                    if context.state.files > 0 {
                        Label {
                            Text("\(context.state.files)")
                                .font(.mono(10))
                        } icon: {
                            Image(systemName: "doc.text")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(Color(hex: 0x737373))
                    }

                    if let tokens = context.state.tokens {
                        Text(TurnFormat.tokens(tokens))
                            .font(.mono(10))
                            .foregroundStyle(Color(hex: 0x737373))
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The one number written in a shortened form, the same as the context meter in
/// the app: `24.3k`.
enum TurnFormat {
    static func tokens(_ value: Int) -> String {
        if value >= 1_000_000 {
            return String(format: "%.1fm", Double(value) / 1_000_000)
        }
        if value >= 1_000 {
            return String(format: "%.1fk", Double(value) / 1_000)
        }
        return "\(value)"
    }
}

@main
struct OpencodeWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TurnActivityWidget()
    }
}

// MARK: - Palette

/// The app's tokens, repeated here because the extension does not link the
/// app's code: near-black canvas, one blue accent and the same greys.
private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

private extension Font {
    /// The app's single typeface: everything is monospaced.
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

private extension TurnActivityAttributes.ContentState {
    /// Colour of the phase: the accent while it works, amber when it waits for
    /// an answer, green when it closes and red when it fails.
    var tint: Color {
        switch tone {
        case "success": return Color(hex: 0x22C55E)
        case "warning": return Color(hex: 0xC9A227)
        case "error": return Color(hex: 0xEF4444)
        default: return Color(hex: 0x3B82F6)
        }
    }
}
