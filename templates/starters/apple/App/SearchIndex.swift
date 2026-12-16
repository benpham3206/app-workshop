#if MODULE_APP_INTENTS
import CoreSpotlight
import Foundation
import os

/// What the app asks of the system's index of the results. A test gives its own that records every call, so it
/// can ask what the index holds after each step.
protocol SearchIndexing: Sendable {
    /// False when the system has no index to offer, such as on a device with indexing turned off.
    var isAvailable: Bool { get }
    /// Adds the results. One already in the index is updated in place.
    func add(_ entries: [Entry]) async throws
    func remove(_ ids: [Entry.ID]) async throws
    /// Removes every result the app added.
    func removeAll() async throws
}

/// Core Spotlight's index of the results, in a named index of its own. Apple asks apps to "use a named
/// CSSearchableIndex type and not the default index", which is for prototypes (Making app entities available in
/// Spotlight, read 2026-12-14):
/// https://developer.apple.com/documentation/appintents/making-app-entities-available-in-spotlight
///
/// The system's index belongs to the system, not to the app, so the app removes from it what a person removes.
/// `ResultsIndex` does that. Only a device shows what Spotlight lists, because Apple says "Spotlight indexing
/// depends on device behavior that doesn't always match Simulator".
struct SystemSearchIndex: SearchIndexing {
    /// A handle on the named index. Each request opens its own, so no handle is shared between the app's actor and
    /// the system's, and the index it reaches is the same.
    private func opened() -> sending CSSearchableIndex {
        // The index is protected like the results file it copies.
        CSSearchableIndex(name: "\(Bundle.main.bundleIdentifier ?? "app").results", protectionClass: Store.results.protection)
    }

    var isAvailable: Bool { CSSearchableIndex.isIndexingAvailable() }

    func add(_ entries: [Entry]) async throws {
        try await opened().indexAppEntities(entries.map(EntryEntity.init))
    }

    func remove(_ ids: [Entry.ID]) async throws {
        try await opened().deleteAppEntities(identifiedBy: ids, ofType: EntryEntity.self)
    }

    func removeAll() async throws {
        try await opened().deleteAppEntities(ofType: EntryEntity.self)
        // The request is "journaled", and "may not have completed", per Apple's page on deleteAllSearchableItems.
        try await opened().deleteAllSearchableItems()
    }
}

/// Keeps the system's index in step with the results, and only while the person has turned the switch on.
///
/// The switch starts off, and until it is on this makes no call to the index. It works from the switch and the
/// results as they are now, one pass at a time, so a result saved while a removal runs is judged by the switch as
/// it stands when the removal ends. The index is not the app's cache. Deleting a result, turning the switch off, and
/// Erase Everything remove from it. A removal the system does not confirm leaves a record in `Store.searchIndex`, and
/// the app tries again, as it does for crash reports.
///
/// That record is a debt: it is written before the switch is saved off or forgotten, and it is cleared only when the
/// system confirms a removal. A stop at any point between two writes leaves the debt, and the next launch pays it. An
/// app whose switch was never on offered nothing, so it owes nothing and calls nothing.
///
/// `phase` changes only through `SearchIndexPhase.next`; `docs/ux/STATES.md` draws the chart.
@Observable
final class ResultsIndex {
    private(set) var phase = SearchIndexPhase.off
    private(set) var isOn: Bool
    var isAvailable: Bool { index.isAvailable }

    private let index: any SearchIndexing
    private let storage: Storage
    private let retryDelay: Duration
    private let wait: Wait
    @ObservationIgnored private weak var task: FirstTask?
    private var worker: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var changed = false
    private var eraseRequested = false
    /// The ids this run knows are in the index. Nil means unknown, so the next pass starts from an empty index. It is
    /// nil after any request that threw, because a request that threw may have done part of its work.
    private var synced: Set<Entry.ID>?
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "search-index")

    private struct Unconfirmed: Error {}

    /// How the app waits before it asks the system again. A test gives its own, so a retry runs when the test says.
    typealias Wait = (Duration) async -> Void

    init(
        index: any SearchIndexing = SystemSearchIndex(), storage: Storage = .standard, retryDelay: Duration = .seconds(30),
        wait: @escaping Wait = { try? await Task.sleep(for: $0) }
    ) {
        self.index = index
        self.storage = storage
        self.retryDelay = retryDelay
        self.wait = wait
        isOn = storage.defaults.bool(forKey: Store.Key.searchIndexOn)
    }

    /// Starts following the task's results. A switch left on, or a removal left unconfirmed, is carried on from here.
    func follow(_ task: FirstTask) {
        self.task = task
        task.onChange = { [weak self] in self?.settle() }
        settle()
    }

    /// The person's choice. Turning it on needs an index the system offers.
    func set(_ on: Bool) {
        guard on != isOn, !on || index.isAvailable else { return }
        // Turning it off owes the index a removal. The record goes first, so a quit right after the switch is saved
        // still finds it at the next launch.
        if !on { owe() }
        isOn = on
        storage.defaults.set(on, forKey: Store.Key.searchIndexOn)
        settle()
    }

    /// For Erase Everything: turns the switch off, forgets it, and empties the index. False when the system has not
    /// confirmed the removal. The record stays and the app tries again.
    func erase() async -> Bool {
        // The same order as turning it off: the record of what is owed goes before the switch is forgotten.
        if isOn { owe() }
        isOn = false
        storage.defaults.removeObject(forKey: Store.Key.searchIndexOn)
        eraseRequested = true
        settle()
        await settled()
        return phase == .off && !isUnconfirmed
    }

    /// Waits until the changes made so far have reached the index. A retry waiting for its turn is not waited for.
    func settled() async {
        while let worker { await worker.value }
    }

    /// Waits until nothing is running and no retry is waiting. For a test that clears the fault first.
    func idle() async {
        repeat {
            await settled()
            await retry?.value
        } while worker != nil || retry != nil
    }

    private var isUnconfirmed: Bool { storage.defaults.bool(forKey: Store.Key.searchIndexUnconfirmed) }

    /// Writes down that the index may hold results the app must remove. Only a confirmed removal clears it.
    private func owe() {
        storage.defaults.set(true, forKey: Store.Key.searchIndexUnconfirmed)
    }

    private func settle() {
        changed = true
        guard worker == nil else { return }
        worker = Task { [self] in
            while changed {
                changed = false
                await pass()
            }
            worker = nil
        }
    }

    /// One look at the switch and the results, and the calls that make the index match.
    private func pass() async {
        guard let task else { return }
        guard isOn else {
            // Off, or erased: empty the index when something is owed, and call nothing when nothing is. What is
            // owed is written down before the switch goes off, so the record is the whole answer.
            let erased = eraseRequested
            eraseRequested = false
            guard isUnconfirmed || phase != .off else { return }
            send(erased ? .erased : (phase == .current || phase == .behind) ? .turnedOff : .retried)
            let confirmed = await clear()
            send(confirmed ? .confirmed : .failed)
            return
        }
        // While the results cannot be read, the index stays as it is: an empty list would wipe it, and a newer
        // version's list is not this one's to offer.
        guard task.stored == .readable, index.isAvailable else { return }
        if phase == .leftover {
            // A removal is still owed. It finishes before anything is offered again.
            send(.turnedOn)
            let confirmed = await clear()
            send(confirmed ? .confirmed : .failed)
            guard confirmed else { return }
        }
        send(phase == .behind ? .retried : phase == .off ? .turnedOn : .changed)
        let entries = task.entries
        do {
            if synced == nil || isUnconfirmed {
                // The first pass of this launch, or one after a removal the system did not confirm: start from an
                // empty index, so nothing the person removed is left in it.
                guard await clear() else { throw Unconfirmed() }
                try await index.add(entries)
            } else if let known = synced {
                let gone = known.subtracting(entries.map(\.id))
                if !gone.isEmpty { try await removeConfirmed(Array(gone)) }
                let added = entries.filter { !known.contains($0.id) }
                if !added.isEmpty { try await index.add(added) }
            }
            synced = Set(entries.map(\.id))
            send(.confirmed)
        } catch {
            log.error("Update search index failed. \(error.localizedDescription, privacy: .private)")
            // A request that threw may have done part of its work, so what the index holds is unknown. The next pass
            // starts from an empty one, and a result deleted in between is not left behind.
            synced = nil
            send(.failed)
        }
    }

    /// Empties the index. The record that a removal is owed is written first and cleared when the system confirms,
    /// so a quit in between leaves it for the next launch. Only called when something is owed.
    private func clear() async -> Bool {
        synced = nil
        owe()
        // The system has no index to reach, so it cannot confirm anything. The debt stays and the app asks again.
        guard index.isAvailable else { return false }
        do {
            try await index.removeAll()
            storage.defaults.removeObject(forKey: Store.Key.searchIndexUnconfirmed)
            return true
        } catch {
            log.error("Clear search index failed. \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    private func removeConfirmed(_ ids: [Entry.ID]) async throws {
        storage.defaults.set(true, forKey: Store.Key.searchIndexUnconfirmed)
        try await index.remove(ids)
        storage.defaults.removeObject(forKey: Store.Key.searchIndexUnconfirmed)
    }

    private func send(_ event: SearchIndexEvent) {
        guard let next = phase.next(event) else { return }
        phase = next
        switch next {
        case .behind, .leftover:
            tryAgainLater()
        case .off, .current:
            retry?.cancel()
            retry = nil
        case .adding, .removing:
            break
        }
    }

    private func tryAgainLater() {
        guard retry == nil else { return }
        retry = Task { [self, retryDelay, wait] in
            await wait(retryDelay)
            guard !Task.isCancelled else { return }
            retry = nil
            // Looking again is the retry: the pass reads the record and the results afresh.
            settle()
        }
    }
}
#endif
