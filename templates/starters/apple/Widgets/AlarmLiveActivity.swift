#if MODULE_ALARMS
#if os(iOS)
import ActivityKit
import AlarmKit
import SwiftUI
import WidgetKit

/// A timer or alarm on the Lock Screen and in the Dynamic Island: counting down, paused, then ringing.
///
/// AlarmKit needs a Live Activity to show the countdown. The system draws the pause, resume, and stop buttons the app named
/// in the alarm's presentation. The words are the generic "Timer" and "Alarm" unless the person allowed their own label.
struct AlarmLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<AlarmData>.self) { context in
            AlarmCountdown(context: context)
                .padding()
                .appTypography()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(title(context), systemImage: "alarm")
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    AlarmClock(mode: context.state.mode)
                        .font(.headline.monospacedDigit())
                        // A running clock takes all the width it is offered, so its digits are set to the edge.
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            } compactLeading: {
                Image(systemName: "alarm")
            } compactTrailing: {
                AlarmClock(mode: context.state.mode)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 56)
            } minimal: {
                Image(systemName: "alarm")
            }
        }
    }

    private func title(_ context: ActivityViewContext<AlarmAttributes<AlarmData>>) -> String {
        context.attributes.metadata?.label ?? String(localized: context.attributes.presentation.countdown?.title ?? "Alarm")
    }
}

private struct AlarmCountdown: View {
    let context: ActivityViewContext<AlarmAttributes<AlarmData>>

    var body: some View {
        HStack {
            Label(
                context.attributes.metadata?.label ?? String(localized: context.attributes.presentation.countdown?.title ?? "Alarm"),
                systemImage: "alarm"
            )
            .font(.headline)
            Spacer()
            AlarmClock(mode: context.state.mode).font(.title2.monospacedDigit())
        }
    }
}

/// The time left while counting, the time held while paused, and the word for ringing.
private struct AlarmClock: View {
    let mode: AlarmPresentationState.Mode

    var body: some View {
        switch mode {
        case .countdown(let countdown):
            Text(timerInterval: countdown.startDate...countdown.fireDate, countsDown: true)
        case .paused(let paused):
            Text(Duration.seconds(max(paused.totalCountdownDuration - paused.previouslyElapsedDuration, 0)), format: .time(pattern: .minuteSecond))
        case .alert:
            Text("Time's up")
        @unknown default:
            EmptyView()
        }
    }
}
#endif
#endif
