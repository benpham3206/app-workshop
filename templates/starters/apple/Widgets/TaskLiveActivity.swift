#if MODULE_ACTIVE_ACTIVITY
#if os(iOS)
import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The task on the Lock Screen, in StandBy, in the Dynamic Island, and in the small form the Apple Watch Smart Stack and
/// CarPlay use. Each is drawn for its own space: nothing here is one view scaled.
///
/// Every view reads `TaskActivityAttributes.ContentState` and nothing else, so the system can draw it with the app not
/// running. The bar and the timer count by themselves from the dates in the state. No update moves them.
struct TaskLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TaskActivityAttributes.self) { context in
            TaskActivityContent(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .appTypography()
        } dynamicIsland: { context in
            DynamicIsland {
                // Two rows. Leading and trailing sit on either side of the sensor housing, and bottom runs the full width
                // under it. The expanded island is at most 160 points tall and cuts off what does not fit, which took the
                // bottom of the Stop button when the title, status, bar, and button were stacked (iPhone, 2026-12-16).
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(context.attributes.title)
                            .lineLimit(1)
                    } icon: {
                        Image(systemName: "tray")
                            .foregroundStyle(.tint)
                    }
                    .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TaskClock(state: context.state)
                        .font(.headline)
                        // A running clock takes all the width it is offered, so its digits are set to the edge.
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            TaskStatusText(state: context.state, isStale: context.isStale)
                            TaskBar(state: context.state)
                        }
                        TaskButtons(state: context.state)
                    }
                }
            } compactLeading: {
                Image(systemName: "tray")
                    .foregroundStyle(.tint)
                    .accessibilityLabel(context.attributes.title)
            } compactTrailing: {
                if context.state.phase == .working, context.state.span == nil {
                    // The system keeps a running clock as wide as it can get, and the island has room for "59:59".
                    TaskClock(state: context.state)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 44)
                } else {
                    TaskIndicator(state: context.state)
                }
            } minimal: {
                TaskIndicator(state: context.state)
            }
            .keylineTint(.accentColor)
        }
        // The same activity, small: the Apple Watch Smart Stack and CarPlay show this family when the system carries it there.
        .supplementalActivityFamilies([.small])
    }
}

// MARK: - The Lock Screen, StandBy, and the small family

/// Chooses between the two sizes the system asks for. StandBy shows the Lock Screen presentation, which the system scales
/// up by 2x (Live Activities, read 2026-12-15), so it needs no layout of its own.
private struct TaskActivityContent: View {
    let attributes: TaskActivityAttributes
    let state: TaskActivityAttributes.ContentState
    let isStale: Bool
    @Environment(\.activityFamily) private var family

    var body: some View {
        switch family {
        case .small:
            TaskSmallActivity(attributes: attributes, state: state, isStale: isStale)
        case .medium:
            TaskLockScreen(attributes: attributes, state: state, isStale: isStale)
        @unknown default:
            TaskLockScreen(attributes: attributes, state: state, isStale: isStale)
        }
    }
}

private struct TaskLockScreen: View {
    let attributes: TaskActivityAttributes
    let state: TaskActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Label(attributes.title, systemImage: "tray")
                    .font(.headline)
                Spacer()
                TaskClock(state: state)
                    .font(.title2.weight(.semibold))
            }
            TaskStatusText(state: state, isStale: isStale)
                .font(.body.weight(.medium))
            TaskBar(state: state)
            TaskButtons(state: state)
        }
        .padding()
    }
}

/// One line and a clock: what the Watch Smart Stack and CarPlay have room for. Buttons stay on the phone.
private struct TaskSmallActivity: View {
    let attributes: TaskActivityAttributes
    let state: TaskActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack {
            TaskIndicator(state: state)
            VStack(alignment: .leading) {
                Text(attributes.title)
                    .font(.headline)
                TaskStatusText(state: state, isStale: isStale)
                    .font(.subheadline.weight(.medium))
            }
            Spacer()
            TaskClock(state: state)
        }
        .padding()
    }
}

// MARK: - Pieces

extension TaskActivityAttributes.ContentState {
    /// What the phase says, as the short public status.
    fileprivate var status: LocalizedStringResource {
        switch phase {
        case .working: "Working"
        case .done: "Done"
        case .stopped: "Stopped"
        case .failed: "Needs Attention"
        }
    }

    /// The span the timer and the bar run over. A date before the start would end the range before it begins.
    fileprivate var span: ClosedRange<Date>? {
        guard phase == .working, let end = expectedEnd else { return nil }
        return started...max(end, started)
    }
}

/// The status in words, and the result's words when the product shows them. Marked private, so the system hides them
/// where it hides private text.
private struct TaskStatusText: View {
    let state: TaskActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let result = state.result {
                Text(result)
                    .privacySensitive()
            } else {
                Text(state.status)
            }
            if isStale {
                // The system marks an activity out of date when no update came by its stale date.
                Text("Taking longer than expected")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// How long the task has run, or how long it has left. The system draws it, so it needs no update from the app.
private struct TaskClock: View {
    let state: TaskActivityAttributes.ContentState

    var body: some View {
        Group {
            if let span = state.span {
                Text(timerInterval: span, countsDown: true)
            } else if state.phase == .working {
                Text(state.started, style: .timer)
            }
        }
        .monospacedDigit()
    }
}

/// A bar that fills by itself when the end is known and waits when it is not.
private struct TaskBar: View {
    let state: TaskActivityAttributes.ContentState

    var body: some View {
        switch state.phase {
        case .working:
            if let span = state.span {
                ProgressView(timerInterval: span, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            } else {
                // A Live Activity runs no animation of its own, so the bar stays the system's.
                ProgressView()
                    .progressViewStyle(.linear)
            }
        case .done:
            ProgressView(value: 1)
        case .stopped, .failed:
            EmptyView()
        }
    }
}

/// The smallest form of the state, for the compact and minimal Dynamic Island and the small family: a ring or a spinner
/// while the task works, then a symbol.
private struct TaskIndicator: View {
    let state: TaskActivityAttributes.ContentState

    var body: some View {
        Group {
            switch state.phase {
            case .working:
                if let span = state.span {
                    ProgressView(timerInterval: span, countsDown: false) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .progressViewStyle(.circular)
                } else {
                    // A spinner does not turn in the Dynamic Island. It is drawn as an empty ring (iOS 27.0, 2026-12-16).
                    Image(systemName: "circle.dotted")
                }
            case .done:
                Image(systemName: "checkmark.circle.fill")
            case .stopped:
                Image(systemName: "stop.circle")
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
            }
        }
        .foregroundStyle(.tint)
        .accessibilityElement()
        .accessibilityLabel(Text(state.status))
    }
}

/// Stop while the task works, and Open once it is over. Apple: "prefer limiting it to a single element to help people
/// avoid accidentally tapping the wrong control" (Live Activities, read 2026-12-15), so only one shows at a time. Both are
/// App Intents, so neither needs the app on screen first.
private struct TaskButtons: View {
    let state: TaskActivityAttributes.ContentState

    var body: some View {
        Group {
            if state.phase == .working {
                Button(intent: StopTaskActivityIntent()) {
                    Label("Stop", systemImage: "stop.fill")
                }
            } else {
                Button(intent: OpenTaskActivityIntent()) {
                    Label("Open", systemImage: "arrow.up.forward.app")
                }
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
    }
}

// MARK: - Previews

private let sampleAttributes = TaskActivityAttributes(run: UUID(), title: "Field Notes")
private let sampleStart = Date.now
private let working = TaskActivityAttributes.ContentState(
    phase: .working, started: sampleStart, expectedEnd: sampleStart.addingTimeInterval(90), result: nil)
private let workingUnknownEnd = TaskActivityAttributes.ContentState(
    phase: .working, started: sampleStart, expectedEnd: nil, result: nil)
private let done = TaskActivityAttributes.ContentState(phase: .done, started: sampleStart, expectedEnd: nil, result: nil)
private let doneWithWords = TaskActivityAttributes.ContentState(
    phase: .done, started: sampleStart, expectedEnd: nil, result: "Morning walk")
private let stopped = TaskActivityAttributes.ContentState(phase: .stopped, started: sampleStart, expectedEnd: nil, result: nil)
private let failed = TaskActivityAttributes.ContentState(phase: .failed, started: sampleStart, expectedEnd: nil, result: nil)

#Preview("Lock Screen", as: .content, using: sampleAttributes) {
    TaskLiveActivity()
} contentStates: {
    working
    workingUnknownEnd
    done
    doneWithWords
    stopped
    failed
}

#Preview("Dynamic Island, expanded", as: .dynamicIsland(.expanded), using: sampleAttributes) {
    TaskLiveActivity()
} contentStates: {
    working
    workingUnknownEnd
    done
    failed
}

#Preview("Dynamic Island, compact", as: .dynamicIsland(.compact), using: sampleAttributes) {
    TaskLiveActivity()
} contentStates: {
    working
    workingUnknownEnd
    done
    failed
}

#Preview("Dynamic Island, minimal", as: .dynamicIsland(.minimal), using: sampleAttributes) {
    TaskLiveActivity()
} contentStates: {
    working
    workingUnknownEnd
    done
}

#Preview("Out of date") {
    TaskLockScreen(attributes: sampleAttributes, state: working, isStale: true)
        .padding()
}

#Preview("Small: Apple Watch and CarPlay") {
    VStack {
        TaskSmallActivity(attributes: sampleAttributes, state: working, isStale: false)
        TaskSmallActivity(attributes: sampleAttributes, state: done, isStale: false)
    }
}
#endif
#endif
