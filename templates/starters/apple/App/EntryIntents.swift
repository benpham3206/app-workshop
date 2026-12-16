#if MODULE_APP_INTENTS
import AppIntents
import Foundation

/// The objects the intents act on. They are the ones the windows use, handed over when the app starts (see
/// `AppMain.swift`), so an intent that runs with no window open still changes the results the app shows.
@MainActor
final class IntentContext {
    let task: FirstTask
    let opening: Opening
    /// What in the first run stands in the way, read afresh, or nil. A request from outside must not skip the
    /// first questions, and on a locked device their answers cannot be read.
    let blocked: () -> IntentFailure?

    init(task: FirstTask, opening: Opening, blocked: @escaping () -> IntentFailure? = { nil }) {
        self.task = task
        self.opening = opening
        self.blocked = blocked
    }

    /// The task with its saved results read, or the reason they cannot be. The system can keep the app running
    /// with no window from before an unlock, and only a window reads again by itself, so each request does.
    func readable() throws -> FirstTask {
        task.reload()
        switch task.stored {
        case .newer: throw IntentFailure.newer
        case .locked: throw IntentFailure.locked
        case .readable: return task
        }
    }

    /// Makes the context the one `@Dependency` hands to every intent and query. Call it once, as the app starts.
    func register() {
        AppDependencyManager.shared.add(dependency: self)
    }
}

/// A request to show one result, left by the open intent for the window to take.
@Observable
final class Opening {
    var request: Entry.ID?

    /// The result to show, once. A window that takes it clears it, so a second window does not show it again.
    func take() -> Entry.ID? {
        defer { request = nil }
        return request
    }
}

/// Why an intent could not do its job, in words Siri can say and Shortcuts can show. Each says what to do next.
enum IntentFailure: Error, Equatable, CustomLocalizedStringResourceConvertible {
    case firstRunOpen
    case locked
    case newer
    case stopped
    case gone
    /// The task failed. These are the words the failure alert shows.
    case failed(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .firstRunOpen: "Finish the first questions in the app, then try again."
        case .locked: "Your results are safe, and this device is locked. Unlock it, then try again."
        case .newer: "A newer version saved your results. Update the app, then try again."
        case .stopped: "The task stopped before it saved a result."
        case .gone: "That result is no longer saved."
        case .failed(let words): LocalizedStringResource("\(words)")
        }
    }
}

#if MODULE_FIRST_RUN
extension FirstRun {
    /// Why the first run keeps an intent from starting, or nil when it is done. It reads the answers again first,
    /// because they may have been locked when the app started.
    var standsInTheWay: IntentFailure? {
        reload()
        if isLocked { return .locked }
        return phase == .done ? nil : .firstRunOpen
    }
}
#endif

/// Runs the first task for the system, through the same `FirstTask.start` the Start button calls. The result, the
/// saved file, and the failure words are the task's, so the button and the intent cannot differ.
@MainActor
enum StartRun {
    static func run(on context: IntentContext) async throws -> Entry {
        if let failure = context.blocked() { throw failure }
        let task = try context.readable()
        let before = task.finished
        // A second request while the work runs gets the running work, not a second copy.
        await task.start().value
        if task.phase == .failed {
            let words = task.failure
            // The words go to the person through the intent. Closing the alert here leaves no failure waiting
            // for the next time the app opens.
            task.dismissFailure()
            throw IntentFailure.failed(words)
        }
        guard task.finished > before, let entry = task.entries.first else { throw IntentFailure.stopped }
        return entry
    }
}

/// Asks the window to show a result.
@MainActor
enum OpenRun {
    static func run(_ id: Entry.ID, on context: IntentContext) throws {
        guard try context.readable().entry(id) != nil else { throw IntentFailure.gone }
        context.opening.request = id
    }
}

/// Starts the task, as the Start button does, and answers with the result it saved.
struct StartTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Start"
    static let description = IntentDescription("Runs the first task and saves its result, as the Start button does.")
    // Nothing here needs the app on screen. The result is saved and told back.
    static let supportedModes: IntentModes = .background

    @Dependency var context: IntentContext

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<EntryEntity> & ProvidesDialog {
        let entry = try await StartRun.run(on: context)
        let saved: LocalizedStringResource = "Saved \(entry.title)"
        return .result(value: EntryEntity(entry), dialog: IntentDialog(saved))
    }
}

/// Shows one result in the app. Spotlight runs it when a person taps a result there.
struct OpenEntryIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Result"
    static let description = IntentDescription("Shows a saved result in the app.")

    @Parameter(title: "Result") var target: EntryEntity
    @Dependency var context: IntentContext

    @MainActor
    func perform() async throws -> some IntentResult {
        try OpenRun.run(target.id, on: context)
        return .result()
    }
}

/// The phrases that start the task by voice. Apple asks for brief phrases that include the app's name
/// (App Shortcuts, read 2026-12-14), and says App Shortcuts are not supported in macOS.
struct EntryShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartTaskIntent(),
            phrases: ["Start in \(.applicationName)", "Start a result in \(.applicationName)"],
            shortTitle: "Start", systemImageName: "plus")
    }
}
#endif
