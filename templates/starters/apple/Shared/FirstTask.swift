import Foundation
import os

/// One owner for the first task's state. A view sends a named action; this owner runs an
/// injected operation (storage, sensor, network) and keeps the results.
///
/// `phase` changes only through `TaskPhase.next`, so the task is never in a phase the
/// statechart does not name. `docs/ux/STATES.md` draws the chart.
///
/// State lives here, outside the views, so it survives a layout change: a rotation, a resized
/// window, or iPhone Duo opening and closing. With a store, every change to the results is
/// saved as it happens, so they also survive a relaunch. Replace `operation` with your
/// product's first useful result.
@Observable
final class FirstTask {
    private(set) var phase = TaskPhase.idle
    /// What went wrong, for the person to read while `phase` is `.failed`.
    private(set) var failure = ""
    /// Newest first. Saved after every change when the task has a store.
    private(set) var entries: [Entry] {
        didSet { store?.save(entries) }
    }
    /// True once the work has run longer than `patience`. Views show progress only then, so
    /// work that ends in a blink never flashes a spinner.
    private(set) var isSlow = false
    /// How many results the work has returned since launch. Views watch it to mark the moment.
    private(set) var finished = 0

    private var work: Task<Void, Never>?
    private(set) var patienceTimer: Task<Void, Never>?
    private let store: EntryStore?
    private let patience: Duration
    private let operation: @Sendable () async throws -> String
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "first-task")

    /// Tests and previews can supply entries for a task without a store.
    init(
        store: EntryStore? = nil, sampleEntries: [Entry] = [], patience: Duration = .milliseconds(300),
        operation: @escaping @Sendable () async throws -> String = { String(localized: "It works.") }
    ) {
        self.store = store
        self.patience = patience
        self.operation = operation
        entries = store?.load() ?? sampleEntries
    }

    /// A repeated tap while the task runs returns the running work instead of starting a second copy.
    @discardableResult
    func start() -> Task<Void, Never> {
        if let work { return work }
        send(.start)
        log.info("first task started")
        patienceTimer = Task {
            try? await Task.sleep(for: patience)
            if !Task.isCancelled { isSlow = true }
        }
        let work = Task {
            defer {
                self.work = nil
                patienceTimer?.cancel()
                isSlow = false
            }
            do {
                entries.insert(Entry(title: try await operation()), at: 0)
                finished += 1
                send(.succeeded)
            } catch is CancellationError {
                send(.stopped)
            } catch {
                // Interpolated strings are redacted unless marked public; keep user data private.
                log.error("first task failed: \(error.localizedDescription, privacy: .private)")
                failure = error.localizedDescription
                send(.failed)
            }
        }
        self.work = work
        return work
    }

    /// Stops the running work. The task returns to idle and adds no result.
    func cancel() {
        work?.cancel()
    }

    /// Call when the person closes the failure message without trying again.
    func dismissFailure() {
        send(.dismissed)
    }

    /// Moves to the phase the chart names for `event`. A phase that does not expect the event stays as it is.
    private func send(_ event: TaskEvent) {
        if let next = phase.next(event) { phase = next }
    }

    func entry(_ id: Entry.ID?) -> Entry? {
        entries.first { $0.id == id }
    }

    /// Removes an entry. With an undo manager, Undo puts it back where it was and Redo removes it again.
    func remove(_ entry: Entry, undo: UndoManager? = nil) {
        guard let index = entries.firstIndex(of: entry) else { return }
        entries.remove(at: index)
        undo?.registerUndo(withTarget: self) { task in
            task.insert(entry, at: index, undo: undo)
        }
    }

    private func insert(_ entry: Entry, at index: Int, undo: UndoManager?) {
        entries.insert(entry, at: min(index, entries.count))
        undo?.registerUndo(withTarget: self) { task in
            task.remove(entry, undo: undo)
        }
    }
}
