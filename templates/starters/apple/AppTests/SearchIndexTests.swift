#if MODULE_APP_INTENTS
import Foundation
import Testing
import os

@testable import {{TEST_HOST_NAME}}

/// The system's copy of the results follows the app's: nothing is offered until the switch is on, and a deleted
/// result, the switch going off, and Erase Everything each empty what they should.
///
/// The stand-in below holds what it was told to hold and keeps every call, so each test can ask what the index
/// contains after each step. It is not Spotlight: Apple says "Spotlight indexing depends on device behavior that
/// doesn't always match Simulator", so what Spotlight lists, and when it drops a removed result, is for a device.
/// A folder that lives in memory, so a test of what the app saves does not depend on the machine's file protection.
/// A file written with `completeFileProtectionUnlessOpen` could not be read back on the Mac this was written on.
nonisolated final class MemoryDisk: @unchecked Sendable {
    private let lock = NSLock()
    private var files: [URL: Data] = [:]

    func data(_ url: URL) -> Data? { lock.withLock { files[url] } }

    func set(_ data: Data, at url: URL) { lock.withLock { files[url] = data } }

    /// The names of the files it holds.
    var names: [String] { lock.withLock { files.keys.map(\.lastPathComponent).sorted() } }

    /// The steps `VersionedFile` takes, done in memory.
    var steps: VersionedFile.Steps {
        VersionedFile.Steps(
            write: { data, url, _ in self.set(data, at: url) },
            read: { url in
                guard let data = self.data(url) else { throw CocoaError(.fileReadNoSuchFile) }
                return data
            },
            rename: { from, to in
                try self.lock.withLock {
                    guard let data = self.files.removeValue(forKey: from) else { throw POSIXError(.ENOENT) }
                    self.files[to] = data
                }
            })
    }

    /// A results store that keeps its file here.
    func store() -> EntryStore {
        EntryStore(file: URL.temporaryDirectory.appending(path: "memory-\(UUID().uuidString)/entries.json"), steps: steps)
    }
}

struct SearchIndexTests {
    struct Unconfirmed: Error {}

    /// An index that remembers what it holds and what it was asked, and can refuse or wait on request.
    final class RecordingIndex: SearchIndexing {
        enum Call: Equatable {
            case add([Entry.ID])
            case remove([Entry.ID])
            case removeAll
        }

        private(set) var calls: [Call] = []
        private(set) var held: Set<Entry.ID> = []
        var isAvailable = true
        /// While true, every request throws, as when the system does not confirm.
        var refuses = false
        /// While true, an add takes its results and then throws, as a request that half worked does.
        var addsThenThrows = false
        /// While true, the next removal of everything waits until `release()`.
        var holdsRemoveAll = false
        private var waiting: CheckedContinuation<Void, Never>?

        var isHolding: Bool { waiting != nil }

        func add(_ entries: [Entry]) async throws {
            calls.append(.add(entries.map(\.id)))
            if refuses { throw Unconfirmed() }
            held.formUnion(entries.map(\.id))
            if addsThenThrows { throw Unconfirmed() }
        }

        func remove(_ ids: [Entry.ID]) async throws {
            calls.append(.remove(ids))
            if refuses { throw Unconfirmed() }
            held.subtract(ids)
        }

        func removeAll() async throws {
            calls.append(.removeAll)
            if holdsRemoveAll {
                holdsRemoveAll = false
                await withCheckedContinuation { waiting = $0 }
            }
            if refuses { throw Unconfirmed() }
            held = []
        }

        func release() {
            waiting?.resume()
            waiting = nil
        }

        /// Gives the app's own tasks turns until a removal is waiting. It gives up after a fixed number of turns, so a
        /// test of code that never reaches the removal fails on its next check and does not wait forever.
        func untilHolding() async {
            var turns = 0
            while !isHolding, turns < Self.turns, !Task.isCancelled {
                turns += 1
                await Task.yield()
            }
        }

        static let turns = 100_000

        var adds: [Call] { calls.filter { if case .add = $0 { true } else { false } } }
    }

    /// The wait before a retry, which runs when the test fires it.
    final class Clock {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        var isWaiting: Bool { !waiting.isEmpty }

        func wait(_ delay: Duration) async {
            // A test that never fires still ends: after ten seconds of real time the wait is over.
            Task {
                try? await Task.sleep(for: .seconds(10))
                fire()
            }
            await withCheckedContinuation { waiting.append($0) }
        }

        func fire() {
            let ready = waiting
            waiting = []
            for continuation in ready { continuation.resume() }
        }

        /// Gives the app's own tasks turns until a retry is waiting, and gives up after a fixed number of them.
        func untilWaiting() async {
            var turns = 0
            while !isWaiting, turns < RecordingIndex.turns, !Task.isCancelled {
                turns += 1
                await Task.yield()
            }
        }
    }

    /// A task, a stand-in index, and storage of its own, joined the way `AppMain` joins the real ones.
    struct Rig {
        let storage: Storage
        let reports: CrashReports
        let system = RecordingIndex()
        let clock = Clock()
        let task: FirstTask
        let index: ResultsIndex
        let saved: [Entry]

        init(entries: [Entry]? = nil, task: FirstTask? = nil, storage: Storage? = nil, switchedOn: Bool = false) throws {
            let support = URL.temporaryDirectory.appending(path: "search-index-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let suite = "search-index-\(UUID().uuidString)"
            self.storage = storage ?? Storage(support: support, suite: suite)
            reports = CrashReports(folder: support.appending(path: Store.crashReports.folder!), suite: suite) { _, _ in }
            saved = entries ?? [Entry(title: "Alpha"), Entry(title: "Beta")]
            self.task = task ?? FirstTask(sampleEntries: saved) { "Gamma" }
            if switchedOn { self.storage.defaults.set(true, forKey: Store.Key.searchIndexOn) }
            let clock = clock
            index = ResultsIndex(index: system, storage: self.storage, retryDelay: .seconds(30)) { await clock.wait($0) }
        }

        /// Starts following, as launch does, and lets the first pass finish.
        func launch() async {
            index.follow(task)
            await index.settled()
        }

        /// What Erase Everything is given: the stand-ins and this rig's own folder, never the app's real files.
        var holdings: Holdings { Holdings(task: task, storage: storage, crashReports: reports, searchIndex: index) }

        var ids: Set<Entry.ID> { Set(task.entries.map(\.id)) }
        var isUnconfirmed: Bool { storage.defaults.bool(forKey: Store.Key.searchIndexUnconfirmed) }
    }

    // MARK: The switch starts off

    @Test func theSwitchStartsOffAndNothingIsOffered() async throws {
        let rig = try Rig()
        await rig.launch()
        await rig.task.start().value
        await rig.index.idle()

        #expect(!rig.index.isOn)
        #expect(rig.index.phase == .off)
        #expect(rig.system.calls.isEmpty)
        #expect(rig.system.held.isEmpty)
        for key in Store.searchIndex.keys { #expect(rig.storage.defaults.object(forKey: key) == nil, "\(key)") }
    }

    @Test func theSwitchCannotBeTurnedOnWhereTheSystemHasNoIndex() async throws {
        let rig = try Rig()
        rig.system.isAvailable = false
        await rig.launch()

        rig.index.set(true)
        await rig.index.idle()

        #expect(!rig.index.isOn)
        #expect(rig.storage.defaults.object(forKey: Store.Key.searchIndexOn) == nil)
        #expect(rig.system.calls.isEmpty)
    }

    @Test func theSwitchIsKeptForTheNextLaunch() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()

        let next = ResultsIndex(index: RecordingIndex(), storage: rig.storage)
        #expect(next.isOn)
    }

    // MARK: Turning it on

    @Test func turningTheSwitchOnOffersEveryResultAndNothingElse() async throws {
        let rig = try Rig()
        await rig.launch()

        rig.index.set(true)
        await rig.index.idle()

        #expect(rig.system.held == rig.ids)
        #expect(rig.index.phase == .current)
        #expect(rig.system.calls.first == .removeAll)  // The first pass of a launch starts from an empty index.
    }

    @Test func aResultSavedWhileOnReachesTheIndex() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()

        await rig.task.start().value
        await rig.index.idle()

        #expect(rig.task.entries.count == 3)
        #expect(rig.system.held == rig.ids)
    }

    @Test func aSecondPassOffersOnlyWhatIsNew() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()
        let before = rig.system.calls.count

        await rig.task.start().value
        await rig.index.idle()

        let later = rig.system.calls.dropFirst(before)
        #expect(later.count == 1)
        #expect(later.first == .add([rig.task.entries[0].id]))
    }

    // MARK: Each way out

    @Test func aDeletedResultLeavesTheIndex() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()
        let gone = rig.task.entries[0]

        rig.task.remove(gone)
        await rig.index.idle()

        #expect(!rig.system.held.contains(gone.id))
        #expect(rig.system.held == rig.ids)
        #expect(rig.system.calls.contains(.remove([gone.id])))
    }

    /// Undo makes a new result, so the index offers the new id and never the one that was deleted.
    @Test func undoingADeleteOffersTheNewResultAndNotTheDeletedId() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let gone = rig.task.entries[0]

        undo.beginUndoGrouping()
        rig.task.remove(gone, undo: undo)
        undo.endUndoGrouping()
        await rig.index.idle()
        #expect(!rig.system.held.contains(gone.id))

        undo.undo()
        await rig.index.idle()
        let back = try #require(rig.task.entries.first { $0.title == gone.title && $0.created == gone.created })
        #expect(back.id != gone.id)
        #expect(rig.system.held.contains(back.id))
        #expect(!rig.system.held.contains(gone.id), "the deleted id came back")
        #expect(rig.system.held == rig.ids)

        undo.redo()
        await rig.index.idle()
        #expect(!rig.system.held.contains(back.id))
        #expect(rig.system.held == rig.ids)
    }

    @Test func turningTheSwitchOffEmptiesTheIndexAndLaterResultsStayOut() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()
        let offered = rig.system.adds.count

        rig.index.set(false)
        await rig.index.idle()
        #expect(rig.system.held.isEmpty)
        #expect(rig.index.phase == .off)
        #expect(!rig.isUnconfirmed)

        await rig.task.start().value
        await rig.index.idle()
        #expect(rig.system.held.isEmpty)
        #expect(rig.system.adds.count == offered)
    }

    @Test func eraseEverythingEmptiesTheIndexAndForgetsTheSwitch() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()
        #expect(!rig.system.held.isEmpty)

        let eraser = Eraser()
        await eraser.erase(rig.holdings)

        #expect(eraser.phase == .idle)
        #expect(rig.system.held.isEmpty)
        #expect(rig.task.entries.isEmpty)
        #expect(!rig.index.isOn)
        for key in Store.searchIndex.keys { #expect(rig.storage.defaults.object(forKey: key) == nil) }
    }

    @Test func eraseEverythingOffersNothingWhenTheSwitchWasNeverOn() async throws {
        let rig = try Rig()
        await rig.launch()

        let eraser = Eraser()
        await eraser.erase(rig.holdings)

        #expect(eraser.phase == .idle)
        #expect(rig.system.calls.isEmpty)  // Nothing was offered, so nothing is owed and nothing is asked.
        #expect(rig.system.held.isEmpty)
    }

    @Test func theConfirmationNamesTheIndex() {
        #expect(Store.searchIndex.isInThisApp)
        #expect(Eraser.message.contains(String(localized: Store.searchIndex.holds)))
    }

    // MARK: The system does not confirm

    @Test func aRemovalTheSystemDoesNotConfirmIsReportedAndTriedAgain() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()
        rig.system.refuses = true

        let eraser = Eraser()
        await eraser.erase(rig.holdings)

        // Erase says so, and the record that a removal is owed outlives it.
        #expect(eraser.phase == .failed)
        #expect(rig.isUnconfirmed)
        #expect(rig.index.phase == .leftover)
        #expect(!rig.system.held.isEmpty)
        await rig.clock.untilWaiting()

        // The system answers on the next try, and the app asks again without being told to.
        rig.system.refuses = false
        rig.clock.fire()
        await rig.index.idle()

        #expect(rig.system.held.isEmpty)
        #expect(!rig.isUnconfirmed)
        #expect(rig.index.phase == .off)
    }

    @Test func eraseEverythingChosenAgainFinishesTheRemoval() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()
        rig.system.refuses = true
        let holdings = rig.holdings
        let eraser = Eraser()
        await eraser.erase(holdings)
        #expect(eraser.phase == .failed)

        rig.system.refuses = false
        await eraser.erase(holdings)

        #expect(eraser.phase == .idle)
        #expect(rig.system.held.isEmpty)
        #expect(!rig.isUnconfirmed)
    }

    @Test func anAddTheSystemDoesNotConfirmIsReportedAndTriedAgain() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.system.refuses = true
        rig.index.set(true)
        await rig.index.settled()
        #expect(rig.index.phase == .behind)
        #expect(SearchIndexSection.status(for: rig.index) != nil)

        rig.system.refuses = false
        await rig.clock.untilWaiting()
        rig.clock.fire()
        await rig.index.idle()

        #expect(rig.index.phase == .current)
        #expect(rig.system.held == rig.ids)
        #expect(SearchIndexSection.status(for: rig.index) == nil)
    }

    @Test func aLaunchThatFindsAnUnconfirmedRemovalEmptiesTheIndexBeforeAddingAnything() async throws {
        let rig = try Rig(switchedOn: true)
        rig.storage.defaults.set(true, forKey: Store.Key.searchIndexUnconfirmed)

        await rig.launch()

        #expect(rig.system.calls.first == .removeAll)
        #expect(rig.system.held == rig.ids)
        #expect(!rig.isUnconfirmed)
    }

    @Test func aLaunchWithTheSwitchOffFinishesARemovalLeftOver() async throws {
        let rig = try Rig()
        rig.storage.defaults.set(true, forKey: Store.Key.searchIndexUnconfirmed)

        await rig.launch()

        #expect(rig.system.calls == [.removeAll])
        #expect(!rig.isUnconfirmed)
        #expect(rig.index.phase == .off)
    }

    // MARK: What the person erased is gone, whatever the disk and the system did

    /// The app stops right after the switch is saved, before the work that follows it runs. The stand-in for the
    /// stopped run is an index that never follows the results, so its worker has nothing to do.
    private func stoppedRun(_ rig: Rig) -> ResultsIndex {
        ResultsIndex(index: RecordingIndex(), storage: rig.storage)
    }

    private func nextLaunch(_ rig: Rig) async -> ResultsIndex {
        let next = ResultsIndex(index: rig.system, storage: rig.storage, retryDelay: .seconds(30)) { [clock = rig.clock] in await clock.wait($0) }
        next.follow(rig.task)
        await next.settled()
        return next
    }

    @Test func turningTheSwitchOffThenQuittingBeforeTheRemovalRunsStillEmptiesTheIndexAtTheNextLaunch() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()
        #expect(rig.system.held == rig.ids)

        stoppedRun(rig).set(false)  // The switch is saved. The app quits before anything else happens.
        let next = await nextLaunch(rig)

        #expect(rig.system.held.isEmpty)
        #expect(next.phase == .off)
        #expect(!rig.isUnconfirmed)
    }

    @Test func eraseEverythingThenQuittingBeforeTheRemovalRunsLeavesTheRecordAndSaysNotDone() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()

        let done = await stoppedRun(rig).erase()

        #expect(!done)  // The index still holds the results, so this is not done.
        #expect(rig.isUnconfirmed)
        let next = await nextLaunch(rig)
        #expect(rig.system.held.isEmpty)
        #expect(next.phase == .off)
        #expect(!rig.isUnconfirmed)
    }

    @Test func aStopAfterTheRecordAndBeforeTheSwitchOffersTheResultsAgainAndLosesNothing() async throws {
        // The record is written first, so this is the state a stop between the two writes leaves: the switch still on.
        let rig = try Rig(switchedOn: true)
        rig.storage.defaults.set(true, forKey: Store.Key.searchIndexUnconfirmed)

        _ = await nextLaunch(rig)

        #expect(rig.system.calls.first == .removeAll)
        #expect(rig.system.held == rig.ids)
        #expect(!rig.isUnconfirmed)
    }

    @Test func eraseEverythingWhileTheSystemHasNoIndexIsNotDoneAndIsFinishedWhenItReturns() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()
        rig.system.isAvailable = false

        let eraser = Eraser()
        await eraser.erase(rig.holdings)

        #expect(eraser.phase == .failed)
        #expect(rig.isUnconfirmed)  // The record outlives the erase until the system confirms.
        #expect(rig.index.phase == .leftover)
        #expect(!rig.system.held.isEmpty)

        rig.system.isAvailable = true
        await rig.clock.untilWaiting()
        rig.clock.fire()
        await rig.index.idle()

        #expect(rig.system.held.isEmpty)
        #expect(!rig.isUnconfirmed)
        #expect(rig.index.phase == .off)
    }

    @Test func aLaunchWhileTheSystemHasNoIndexKeepsTheRecordOfARemovalOwed() async throws {
        let rig = try Rig()
        rig.storage.defaults.set(true, forKey: Store.Key.searchIndexUnconfirmed)
        rig.system.isAvailable = false

        await rig.launch()

        #expect(rig.isUnconfirmed)
        #expect(rig.index.phase == .leftover)
        #expect(rig.system.calls.isEmpty)
    }

    @Test func eraseEverythingOwesAndCallsNothingWhenTheSwitchWasNeverOnEvenWithNoIndex() async throws {
        let rig = try Rig()
        rig.system.isAvailable = false
        await rig.launch()

        let eraser = Eraser()
        await eraser.erase(rig.holdings)

        #expect(eraser.phase == .idle)
        #expect(!rig.isUnconfirmed)
        #expect(rig.system.calls.isEmpty)
    }

    @Test func eraseEverythingAfterTheSwitchWasTurnedOffAndConfirmedCallsNothing() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()
        rig.index.set(false)
        await rig.index.idle()
        let before = rig.system.calls.count

        let eraser = Eraser()
        await eraser.erase(rig.holdings)

        #expect(eraser.phase == .idle)
        #expect(rig.system.calls.count == before)
    }

    @Test func aDeleteAfterARequestThatHalfWorkedStillRemovesTheResultFromTheIndex() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()

        rig.system.addsThenThrows = true  // The system takes the new result and does not confirm.
        await rig.task.start().value
        await rig.index.settled()
        #expect(rig.index.phase == .behind)
        rig.system.addsThenThrows = false

        let gone = rig.task.entries[0]
        rig.task.remove(gone)
        await rig.index.settled()

        #expect(!rig.system.held.contains(gone.id))
        #expect(rig.system.held == rig.ids)
    }

    // MARK: A result saved while something else runs

    @Test(.timeLimit(.minutes(1)))
    func aResultSavedWhileTheSwitchGoesOffIsNotOffered() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()
        let offered = rig.system.adds.count

        rig.system.holdsRemoveAll = true
        rig.index.set(false)
        await rig.system.untilHolding()
        await rig.task.start().value  // Saved while the removal waits.
        rig.system.release()
        await rig.index.idle()

        #expect(rig.system.held.isEmpty)
        #expect(rig.system.adds.count == offered)
    }

    @Test(.timeLimit(.minutes(1)))
    func aResultSavedWhileTheSwitchGoesOffIsOfferedIfItGoesBackOn() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()

        rig.system.holdsRemoveAll = true
        rig.index.set(false)
        await rig.system.untilHolding()
        await rig.task.start().value
        rig.index.set(true)
        rig.system.release()
        await rig.index.idle()

        #expect(rig.index.isOn)
        #expect(rig.system.held == rig.ids)
        #expect(rig.task.entries.count == 3)
    }

    // MARK: Results the app cannot read

    @Test func resultsThatCannotBeReadYetAreNotOfferedAndAreOnceTheyCan() async throws {
        let kept = [Entry(title: "Kept")]
        let real = MemoryDisk().store()
        real.save(kept)
        let locked = OSAllocatedUnfairLock(initialState: true)
        let steps = real.steps
        var closed = real
        closed.steps.read = { url in
            if locked.withLock({ $0 }) { throw CocoaError(.fileReadNoPermission) }
            return try steps.read(url)
        }
        let rig = try Rig(task: FirstTask(store: closed), switchedOn: true)
        #expect(rig.task.stored == .locked)

        await rig.launch()
        await rig.index.idle()
        #expect(rig.system.calls.isEmpty)  // An empty list must not wipe the index.

        locked.withLock { $0 = false }
        rig.task.reload()
        await rig.index.idle()

        #expect(rig.task.stored == .readable)
        #expect(rig.system.held == Set(kept.map(\.id)))
    }

    @Test func resultsFromANewerVersionAreNotOffered() async throws {
        let disk = MemoryDisk()
        let store = disk.store()
        disk.set(Data(#"{"version":3,"entries":[{"title":"kept","colour":"red"}],"folders":[]}"#.utf8), at: store.file)
        let rig = try Rig(task: FirstTask(store: store), switchedOn: true)
        #expect(rig.task.stored == .newer)

        await rig.launch()

        #expect(rig.system.calls.isEmpty)
    }

    // MARK: The chart

    @Test func aPhaseThatDoesNotExpectAnEventStaysWhereItIs() {
        #expect(SearchIndexPhase.off.next(.changed) == nil)
        #expect(SearchIndexPhase.current.next(.turnedOn) == nil)
        #expect(SearchIndexPhase.removing.next(.changed) == nil)
    }
}
#endif
