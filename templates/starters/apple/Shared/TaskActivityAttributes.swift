#if MODULE_ACTIVE_ACTIVITY
import Foundation

/// How a run of the task is going, as the Live Activity says it.
nonisolated enum TaskActivityPhase: String, Codable, Hashable, Sendable {
    case working, done, stopped, failed
}

/// What the activity shows when the task ends. The rules are here and not in the code that talks to ActivityKit, so a
/// test can hold them on any platform.
nonisolated struct TaskActivityEnding: Equatable, Sendable {
    let phase: TaskActivityPhase
    /// The result's words, or nil. They go on the Lock Screen, where anyone who holds the phone can read them.
    let words: String?

    /// How long the result's words can be. The system refuses an update whose state is over 4 KB, and the activity then
    /// stays on "Working" for good, so the words are cut well short of that.
    static let longestWords = 120

    /// A run that saved a result is done, one that failed needs attention, and one the person stopped just stops.
    /// `wasWorking` is false for an activity an earlier launch left behind, which is over without a result.
    init(wasWorking: Bool, savedAResult: Bool, failed: Bool, latest: String?, showsResult: Bool) {
        if failed {
            phase = .failed
        } else if wasWorking && savedAResult {
            phase = .done
        } else {
            phase = .stopped
        }
        if phase == .done, showsResult, let latest, !latest.isEmpty {
            words = latest.count > Self.longestWords ? String(latest.prefix(Self.longestWords - 1)) + "…" : latest
        } else {
            words = nil
        }
    }
}

#if os(iOS)
import ActivityKit

/// What the Live Activity shows while a task runs. The app starts, updates, and ends the activity; the widget
/// extension draws it. Both compile this file.
///
/// The system reads and writes this state off the main actor, so the type opts out of the
/// project's main-actor default.
///
/// The state holds a status the person can read at a glance with the phone locked. Apple: "Live Activities are
/// prominently visible and could be viewed by casual observers ... display an innocuous summary" (Live Activities, read
/// 2026-12-15, https://developer.apple.com/design/human-interface-guidelines/live-activities), so the starter shows a
/// status and not the result's words. `TaskActivity.showsResult` turns the words on.
nonisolated struct TaskActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        typealias Phase = TaskActivityPhase

        var phase: Phase
        /// When the work started. The timer counts from here with no update, because the system draws it.
        var started: Date
        /// When the work should end, or nil when the product cannot say. With a date the bar fills and the timer counts
        /// down on their own. Without one the bar waits and the timer counts up.
        var expectedEnd: Date?
        /// The result's words. Nil while the task runs, and nil at the end unless `TaskActivity.showsResult` is on.
        var result: String?
    }

    /// Names one run, so that a run still on the Lock Screen and the next run show side by side.
    var run: UUID
    var title: String
}
#endif
#endif
