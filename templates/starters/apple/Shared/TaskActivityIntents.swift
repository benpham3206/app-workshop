#if MODULE_ACTIVE_ACTIVITY
#if os(iOS)
import ActivityKit
import AppIntents
import Foundation

/// What a button on the Live Activity asks of the app. The widget extension draws the buttons, so this file is in both
/// targets. Apple: "If you adopt the `LiveActivityIntent` ... protocol, the system runs the app intent in the app's
/// process" (Adding interactivity to widgets and Live Activities, read 2026-12-15,
/// https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities). The app
/// starts without a window to run it, so `TaskActivity` hands over what stops the work as it starts.
@MainActor
enum TaskActivityActions {
    /// Stops the work that is running, or nil when this process holds none. Set by `TaskActivity`.
    static var stop: (@MainActor () -> Void)?
}

/// Ends the activities that are still running, in the process that holds the work and in the one that ran a button.
nonisolated enum TaskActivityEnd {
    /// Ends each activity that is still on, showing `phase`, with an alert when one is given. The ones already over
    /// stay as they are. An alert is a sound and a light on the screen, so it goes in an update just before the end.
    @concurrent
    static func running(
        as phase: TaskActivityPhase, result: String? = nil, alert: AlertConfiguration? = nil,
        dismiss: ActivityUIDismissalPolicy = .default
    ) async {
        for activity in Activity<TaskActivityAttributes>.activities
        where activity.activityState != .ended && activity.activityState != .dismissed {
            let old = activity.content.state
            let last = TaskActivityAttributes.ContentState(phase: phase, started: old.started, expectedEnd: nil, result: result)
            let content = ActivityContent(state: last, staleDate: nil)
            if let alert { await activity.update(content, alertConfiguration: alert) }
            await activity.end(content, dismissalPolicy: dismiss)
        }
    }
}

/// The Stop button on the Live Activity: stops the task, and ends the activity even when the app has no task running any
/// more, such as after the system ended the app and left the activity behind.
struct StopTaskActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop"
    static let description = IntentDescription("Stops the task while it runs.")
    // A button on the Live Activity runs it. Nothing about it belongs in Shortcuts or Siri.
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        TaskActivityActions.stop?()
        await TaskActivityEnd.running(as: .stopped)
        return .result()
    }
}

/// The Open button on the Live Activity. It brings the app to the front.
struct OpenTaskActivityIntent: AppIntent {
    static let title: LocalizedStringResource = "Open"
    static let description = IntentDescription("Opens the app.")
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}
#endif
#endif
