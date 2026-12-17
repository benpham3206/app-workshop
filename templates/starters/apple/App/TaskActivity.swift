#if MODULE_ACTIVE_ACTIVITY
#if os(iOS)
import ActivityKit
import SwiftUI
import os

/// Keeps the Live Activity in step with the task: it starts when the task starts and ends, with an alert, when the
/// task ends.
///
/// A Live Activity is for work with a beginning and an end, so it starts only while the task works, ends when the task
/// does, and leaves the Lock Screen soon after. Several can show at once: the run that works now, and a run that
/// ended a moment ago and still shows its last state.
///
/// When the person has turned Live Activities off, in the app's settings or in the Settings app, nothing starts and the
/// app works the same without it.
enum TaskActivity {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "live-activity")

    /// How long the task usually takes, or nil when your product cannot say. With a time, the Lock Screen and the
    /// Dynamic Island fill a bar and count down by themselves, with no update from the app. Without one they count up.
    static let expectedDuration: Duration? = nil
    /// How long past the expected end the activity waits before the system marks it out of date. Used with `expectedDuration`.
    static let staleGrace = Duration.seconds(30)
    /// How long a finished run stays on the Lock Screen before the system takes it off.
    static let lingers = Duration.seconds(15 * 60)
    /// Whether the result's own words go on the Lock Screen when the task ends. Off: the Lock Screen says "Done".
    /// Anyone who holds the phone can read the Lock Screen, so turn this on only when the words are safe there.
    static let showsResult = false
    /// How updates reach the activity. `nil` updates it from the app only, which needs nothing from Apple or a server.
    /// `.token` gives each activity a push token for `TaskActivityPush`, and needs the push capability and a server.
    static let pushType: PushType? = nil

    /// The run that works now. `id` is nil in the moment before the system has made its activity.
    private struct Run {
        var id: String?
        /// Tells this run from the next one.
        let token = UUID()
        /// The newest result when the run began, which tells a run that saved a result from one that was stopped.
        let before: Entry.ID?
    }
    private static var run: Run?

    /// `stop` is what the Stop button on the Live Activity calls. It stops the work that is running.
    /// `expected` is how long this run takes, when it is known better than `expectedDuration` says.
    static func follow(
        _ phase: TaskPhase, latest: Entry?, expected: Duration? = expectedDuration, stop: (@MainActor () -> Void)? = nil
    ) {
        switch phase {
        case .working:
            start(before: latest?.id, expected: expected, stop: stop)
        case .idle:
            finish(latest: latest, failed: false)
        case .failed:
            finish(latest: latest, failed: true)
        }
    }

    /// Takes every Live Activity off the Lock Screen at once, since one can show a result.
    @concurrent
    static func removeAll() async {
        for activity in Activity<TaskActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private static func start(before: Entry.ID?, expected: Duration?, stop: (@MainActor () -> Void)?) {
        guard run == nil else { return }
        let mine = Run(before: before)
        run = mine
        TaskActivityActions.stop = stop
        guard TaskActivitySetting.isOn, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        Task {
            // An activity an earlier launch left running belongs to work that is gone.
            await TaskActivityEnd.running(as: .stopped, dismiss: .immediate)
            // A short task can be over by now, and nothing would ever end an activity made for it.
            guard run?.token == mine.token else { return }
            let now = Date.now
            let end = expected.map { now.addingTimeInterval($0.seconds) }
            let state = TaskActivityAttributes.ContentState(phase: .working, started: now, expectedEnd: end, result: nil)
            let stale = end.map { $0.addingTimeInterval(staleGrace.seconds) }
            do {
                let activity = try Activity.request(
                    attributes: TaskActivityAttributes(run: UUID(), title: Product.name),
                    content: ActivityContent(state: state, staleDate: stale), pushType: pushType)
                run?.id = activity.id
                if pushType != nil {
                    Task {
                        for await token in activity.pushTokenUpdates {
                            TaskActivityPush.tokenChanged(token, activity: activity.id)
                        }
                    }
                }
            } catch {
                log.error("Start Live Activity failed. \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    /// Ends what is still on. A task that saved a result is done, one that failed needs attention, and one the person
    /// stopped just stops. The first two make a sound and light the screen once, and the third does not, since the person
    /// did it.
    private static func finish(latest: Entry?, failed: Bool) {
        let before = run?.before
        let ending = TaskActivityEnding(
            wasWorking: run != nil, savedAResult: latest?.id != before, failed: failed, latest: latest?.title,
            showsResult: showsResult)
        run = nil
        TaskActivityActions.stop = nil
        Task {
            await TaskActivityEnd.running(
                as: ending.phase, result: ending.words, alert: alert(for: ending.phase),
                dismiss: ending.phase == .stopped ? .immediate : .after(.now.addingTimeInterval(lingers.seconds)))
        }
    }

    private static func alert(for phase: TaskActivityPhase) -> AlertConfiguration? {
        switch phase {
        case .done:
            AlertConfiguration(
                title: LocalizedStringResource("Done"), body: LocalizedStringResource("\(Product.name) has a new result."),
                sound: .default)
        case .failed:
            AlertConfiguration(
                title: LocalizedStringResource("Needs Attention"),
                body: LocalizedStringResource("\(Product.name) could not finish."), sound: .default)
        case .working, .stopped:
            nil
        }
    }
}

/// The app's own switch for Live Activities, on until the person turns it off. The Settings app has one too, and either
/// one off means nothing starts.
enum TaskActivitySetting {
    static let key = Store.Key.liveActivityOn
    static var isOn: Bool { Storage.standard.defaults.object(forKey: key) as? Bool ?? true }
}

/// The switch, in the settings sheet. Turning it off takes away what shows now, too.
struct TaskActivitySection: View {
    @AppStorage(TaskActivitySetting.key) private var isOn = true

    var body: some View {
        Section {
            Toggle(isOn: $isOn) {
                Text("Live Activities")
                Text("Dynamic Island and Lock Screen")
            }
            .onChange(of: isOn) { _, on in
                if !on { Task { await TaskActivity.removeAll() } }
            }
        }
    }
}

#if DEBUG
extension TaskActivity {
    private static let tryLength = Duration.seconds(25)

    /// A task of 25 seconds, to see the Live Activity with. The starter's own task is over before one can start, and the
    /// system gives an app about half a minute after the person leaves it.
    fileprivate static func tryIt() {
        guard run == nil else { return }
        let work = Task {
            let app = UIApplication.shared
            let held = app.beginBackgroundTask(withName: "Live Activity")
            defer { app.endBackgroundTask(held) }
            try? await Task.sleep(for: tryLength)
            finish(latest: Task.isCancelled ? nil : Entry(title: "Try"), failed: false)
        }
        follow(.working, latest: nil, expected: tryLength) { work.cancel() }
    }
}

/// A builder's tool. A Release build has none.
struct TaskActivityTry: View {
    var body: some View {
        Section {
            Button {
                TaskActivity.tryIt()
            } label: {
                Label {
                    Text(verbatim: "Try the Dynamic Island")
                } icon: {
                    Image(systemName: "timer")
                }
            }
        } footer: {
            Text(verbatim: "Runs for 25 seconds. Leave the app to see it.")
        }
    }
}
#endif

/// The one function that receives a push token. This starter has no server and nothing calls this with `pushType` nil.
enum TaskActivityPush {
    /// Called with the activity's push token each time the system issues or renews it, and with the activity's id.
    /// Send them to your server, which pushes each update to that token. The token stays out of the log on purpose.
    static func tokenChanged(_ token: Data, activity id: String) {
        // Connect your server here.
    }
}

extension Duration {
    /// The length in seconds, for the dates an activity carries.
    fileprivate var seconds: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
#endif
#endif
