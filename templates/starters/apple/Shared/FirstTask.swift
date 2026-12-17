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
///
/// A save that fails loses nothing. The result, or the removal, stays on screen and `save` says `.owed`, which the
/// list shows as a row with Try Again. The next change, becoming active, and Try Again offer the store the same
/// `saved` list again, so what could not be written goes in with the next change as one write.
///
/// `stored` says whether the saved results could be read. While they cannot, the task starts no
/// work and writes nothing, so a newer version's results and a locked device lose nothing.
@Observable
final class FirstTask {
    private(set) var phase = TaskPhase.idle
    private(set) var stored = ResultsPhase.readable
    /// Whether everything on screen is saved. `.owed` while a change could not be written.
    private(set) var save = SavePhase.saved
    /// What went wrong, for the person to read while `phase` is `.failed`.
    private(set) var failure = ""
    /// Newest first. Saved after every change when the task has a store.
    private(set) var entries: [Entry] {
        // Nothing is written over results this build has not read.
        didSet {
            if stored == .readable { persist() }
            onChange?()
        }
    }
    /// What is on screen while the store does not hold it, or nil when the store holds it all. An export reads this, or
    /// it would leave out a result the person can see and hold one they deleted.
    var unsaved: [Entry]? { save == .owed ? entries : nil }
    /// The results as the store last accepted them. A save that fails leaves it as it was, so the store is always
    /// handed what the screen changed since, and never has to work a removal out by comparing the two.
    @ObservationIgnored private var saved: [Entry] = []
    /// The last Undo, so a view that held the removed result's id can follow the new one.
    private(set) var restoration: Restoration?
    /// Each id that Undo replaced, with the one that took its place. An Undo set up under the old id finds its result here.
    @ObservationIgnored private var replaced: [Entry.ID: Entry.ID] = [:]
    /// Called after the results change or become readable. The search index follows through this, so a result
    /// the Start intent saves with no window open reaches it too.
    @ObservationIgnored var onChange: (() -> Void)?
    /// What keeps something beside a result, under the result's id. `tell` adds one.
    @ObservationIgnored private var followers: [any ResultFollower] = []
    /// True once the work has run longer than `patience`. Views show progress only then, so
    /// work that ends in a blink never flashes a spinner.
    private(set) var isSlow = false
    /// How many results the work has returned since launch. Views watch it to mark the moment.
    private(set) var finished = 0

    private var work: Task<Void, Never>?
    /// The undo managers that hold a removed result, so Erase Everything can make them forget it.
    private let undoManagers = NSHashTable<UndoManager>.weakObjects()
    private(set) var patienceTimer: Task<Void, Never>?
    private let store: (any ResultsStore)?
    private let patience: Duration
    private let operation: @Sendable () async throws -> String
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "first-task")

    /// Tests and previews can supply entries for a task without a store.
    init(
        store: (any ResultsStore)? = nil, sampleEntries: [Entry] = [], patience: Duration = .milliseconds(300),
        operation: @escaping @Sendable () async throws -> String = { String(localized: "It works.") }
    ) {
        self.store = store
        self.patience = patience
        self.operation = operation
        switch store?.load() {
        case .entries(let loaded):
            entries = loaded
            saved = loaded
        case .newer:
            entries = []
            send(.newer)
        case .locked:
            entries = []
            send(.locked)
        case nil:
            entries = sampleEntries
        }
    }

    /// Start is offered while nothing runs and the saved results can be read.
    var canStart: Bool { phase != .working && stored == .readable }

    /// A repeated tap while the task runs returns the running work instead of starting a second copy.
    @discardableResult
    func start() -> Task<Void, Never> {
        if let work { return work }
        guard stored == .readable else { return Task {} }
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

    /// Reads the results again after the device is unlocked, and saves again what could not be saved. Call when the app
    /// becomes active.
    func reload() {
        trySavingAgain()
        guard stored == .locked else { return }
        switch store?.load() {
        case .entries(let loaded):
            entries = loaded  // Still `.locked`, so this writes nothing back.
            saved = loaded
            send(.read)
            onChange?()  // Now readable, which the call above did not know.
        case .newer:
            send(.newer)
        case .locked, nil:
            break
        }
    }

    /// For pull to refresh. The results are on this device, so there is nothing to fetch until you add a server: call it
    /// here. The short wait keeps the spinner on screen long enough to be seen.
    func refresh() async {
        reload()
        try? await Task.sleep(for: .milliseconds(600))
    }

    /// Removes every result for good. Work in flight stops first, so it cannot save one afterwards.
    /// False when a saved file is still there.
    func erase() async -> Bool {
        while let work {
            work.cancel()
            await work.value
        }
        for manager in undoManagers.allObjects { manager.removeAllActions(withTarget: self) }
        dismissFailure()
        failure = ""
        entries = []
        let erased = store?.erase() ?? true
        // What was owed goes with everything else, and is never written after this.
        saved = []
        send(.erase)
        send(.erased)
        return erased
    }

    /// Offers the store everything it has not accepted. For the Try Again button, and for the next launch of the app.
    func trySavingAgain() {
        guard save == .owed, stored == .readable else { return }
        persist()
    }

    private func persist() {
        guard let store else { return }
        if store.save(from: saved, to: entries) {
            saved = entries
            send(.written)
        } else {
            send(.refused)
        }
    }

    /// Call when the person closes the failure message without trying again.
    func dismissFailure() {
        send(.dismissed)
    }

    /// Moves to the phase the chart names for `event`. A phase that does not expect the event stays as it is.
    private func send(_ event: TaskEvent) {
        if let next = phase.next(event) { phase = next }
    }

    private func send(_ event: ResultsEvent) {
        if let next = stored.next(event) { stored = next }
    }

    private func send(_ event: SaveEvent) {
        if let next = save.next(event) { save = next }
    }

    func entry(_ id: Entry.ID?) -> Entry? {
        entries.first { $0.id == id }
    }

    typealias Restoration = EntryRestoration

    /// Tells `follower` of each removal and each Undo from now on, as they happen and not through a view, which can miss the
    /// first of two that come together. Every window may ask. True the first time, and later calls do nothing.
    @discardableResult
    func tell(_ follower: any ResultFollower) -> Bool {
        guard !followers.contains(where: { $0 === follower }) else { return false }
        followers.append(follower)
        return true
    }

    /// Removes an entry. With an undo manager, Undo puts it back where it was and Redo removes it again.
    ///
    /// Undo makes a new result with the removed one's title and date and a new id, and Redo removes that one. A deleted
    /// id stays deleted: with sync the store keeps it as deleted, so nothing that held the old id can bring it back.
    /// `restoration` names the pair, for what held the old id, such as a view's selection.
    func remove(_ entry: Entry, undo: UndoManager? = nil) {
        guard let index = entries.firstIndex(of: entry) else { return }
        entries.remove(at: index)
        for follower in followers { follower.resultWasRemoved(entry.id) }
        if let undo { undoManagers.add(undo) }
        undo?.registerUndo(withTarget: self) { task in
            task.restore(entry, at: index, undo: undo)
        }
    }

    #if MODULE_INTELLIGENCE || MODULE_NOTIFICATIONS
    /// Changes a result's title. With an undo manager, Undo puts the old title back and Redo takes the new one again.
    /// The result keeps its id, so a view that holds it still does. A result that is gone is left alone.
    ///
    /// Only the intelligence module and a notification's reply field ask for this, because nothing else in the starter changes a title. A product that
    /// lets a person edit a result takes the same action and removes the condition.
    func rename(_ id: Entry.ID, to title: String, undo: UndoManager? = nil) {
        var latest = id
        while let next = replaced[latest] { latest = next }
        guard let index = entries.firstIndex(where: { $0.id == latest }), entries[index].title != title else { return }
        let old = entries[index].title
        entries[index].title = title
        if let undo { undoManagers.add(undo) }
        undo?.registerUndo(withTarget: self) { task in
            task.rename(id, to: old, undo: undo)
        }
    }
    #endif

    private func restore(_ removed: Entry, at index: Int, undo: UndoManager?) {
        let restored = Entry(title: removed.title, created: removed.created)
        let restoration = Restoration(old: removed.id, new: restored.id)
        replaced[removed.id] = restored.id
        // Before the result is on screen, so a view that shows it finds what belongs to it.
        for follower in followers { follower.resultCameBack(restoration) }
        entries.insert(restored, at: min(index, entries.count))
        self.restoration = restoration
        undo?.registerUndo(withTarget: self) { task in
            task.remove(restored, undo: undo)
        }
    }
}
