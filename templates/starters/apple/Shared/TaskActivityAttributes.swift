#if MODULE_ACTIVE_ACTIVITY
#if os(iOS)
import ActivityKit

/// What the Live Activity shows while the first task runs. The app starts and ends the
/// activity; the widget extension draws it. Both compile this file.
///
/// The system reads and writes this state off the main actor, so the type opts out of the
/// project's main-actor default.
nonisolated struct TaskActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// nil while the task runs; the result once it ends.
        var result: String?
    }

    var title: String
}
#endif
#endif
