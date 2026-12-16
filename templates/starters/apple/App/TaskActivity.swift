#if MODULE_ACTIVE_ACTIVITY
#if os(iOS)
import ActivityKit
import Foundation
import os

/// Keeps the Live Activity in step with the first task: it starts when the task starts and
/// ends, showing the result, when the task ends.
///
/// When the person has turned Live Activities off for this app, nothing starts and the app
/// works the same without it.
enum TaskActivity {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "live-activity")

    static func follow(_ phase: TaskPhase, latest: Entry?) {
        switch phase {
        case .working:
            start()
        case .idle, .failed:
            let result = latest?.title
            Task { await end(showing: result) }
        }
    }

    /// Takes every Live Activity off the Lock Screen at once, since one can show a result.
    @concurrent
    static func removeAll() async {
        for activity in Activity<TaskActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private static func start() {
        guard Activity<TaskActivityAttributes>.activities.isEmpty,
            ActivityAuthorizationInfo().areActivitiesEnabled
        else { return }
        do {
            _ = try Activity.request(
                attributes: TaskActivityAttributes(title: Product.name),
                content: ActivityContent(state: .init(result: nil), staleDate: nil))
        } catch {
            log.error("Start Live Activity failed. \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Ends every activity of this kind, including one a previous launch left running.
    @concurrent
    private static func end(showing result: String?) async {
        let last = ActivityContent(state: TaskActivityAttributes.ContentState(result: result), staleDate: nil)
        for activity in Activity<TaskActivityAttributes>.activities {
            await activity.end(last, dismissalPolicy: .default)
        }
    }
}
#endif
#endif
