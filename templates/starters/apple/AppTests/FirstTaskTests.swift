import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// Test the state transitions of the first task, not SwiftUI layout.
struct FirstTaskTests {
    actor Counter {
        var value = 0
        func increment() { value += 1 }
    }

    struct Failure: Error {}

    @Test func aResultBecomesTheNewestEntry() async {
        let task = FirstTask { "done" }
        await task.start().value
        #expect(task.entries.map(\.title) == ["done"])
        #expect(task.phase == .idle)
    }

    @Test func repeatedStartRunsOperationOnce() async {
        let counter = Counter()
        let task = FirstTask {
            await counter.increment()
            return "ok"
        }
        let first = task.start()
        let second = task.start()
        await first.value
        await second.value
        #expect(await counter.value == 1)
        #expect(task.entries.count == 1)
    }

    @Test func failureCanBeRetried() async {
        let task = FirstTask { throw Failure() }
        await task.start().value
        #expect(task.phase == .failed)
        #expect(!task.failure.isEmpty)
        task.start()
        #expect(task.phase == .working)
    }

    @Test func anEventAPhaseDoesNotExpectChangesNothing() {
        let task = FirstTask { "done" }
        task.dismissFailure()
        #expect(task.phase == .idle)
        #expect(TaskPhase.working.next(.dismissed) == nil)
    }

    @Test func aDismissedFailureReturnsToIdle() async {
        let task = FirstTask { throw Failure() }
        await task.start().value
        task.dismissFailure()
        #expect(task.phase == .idle)
    }

    @Test func stoppingReturnsToIdleAndAddsNoResult() async {
        let task = FirstTask {
            try await Task.sleep(for: .seconds(60))
            return "late"
        }
        let work = task.start()
        task.cancel()
        await work.value
        #expect(task.phase == .idle)
        #expect(task.entries.isEmpty)
    }

    @Test func quickWorkNeverShowsProgressAndSlowWorkDoes() async {
        let (hold, release) = AsyncStream<Void>.makeStream()
        let quick = FirstTask(patience: .seconds(60)) {
            for await _ in hold { break }
            return "done"
        }
        let running = quick.start()
        await Task.yield()
        #expect(quick.phase == .working)
        #expect(!quick.isSlow, "work that has only just started shows no progress")
        release.yield()
        await running.value
        #expect(!quick.isSlow)

        let (gate, open) = AsyncStream<Void>.makeStream()
        let slow = FirstTask(patience: .zero) {
            for await _ in gate { break }
            return "done"
        }
        let work = slow.start()
        await slow.patienceTimer?.value
        #expect(slow.isSlow)
        open.yield()
        await work.value
        #expect(!slow.isSlow, "progress leaves with the work")
    }

    @Test func onlyAResultCountsAsFinished() async {
        let task = FirstTask { "done" }
        await task.start().value
        #expect(task.finished == 1)
        let failing = FirstTask { throw Failure() }
        await failing.start().value
        #expect(failing.finished == 0)
    }

    /// Undo makes a new result with the removed one's title and date, so a deleted id stays deleted in every store.
    @Test func undoMakesANewResultInTheSamePlaceAndRedoRemovesIt() async throws {
        let task = FirstTask { "kept" }
        let undo = UndoManager()
        undo.groupsByEvent = false
        await task.start().value
        await task.start().value
        let entry = try #require(task.entries.last)
        let other = task.entries[0]

        undo.beginUndoGrouping()
        task.remove(entry, undo: undo)
        undo.endUndoGrouping()
        #expect(task.entries == [other])

        undo.undo()
        let back = try #require(task.entries.last)
        #expect(task.entries.count == 2 && task.entries[0] == other)
        #expect(back.title == entry.title && back.created == entry.created)
        #expect(back.id != entry.id)
        #expect(task.restoration == FirstTask.Restoration(old: entry.id, new: back.id))

        undo.redo()
        #expect(task.entries == [other])
    }

    @Test func aViewThatHeldTheRemovedIdFollowsTheNewOne() {
        let (old, new, other) = (Entry.ID(), Entry.ID(), Entry.ID())
        let restoration = FirstTask.Restoration(old: old, new: new)

        #expect(restoration.following(old) == new)
        #expect(restoration.following(other) == other)
        #expect(restoration.following(nil) == nil)
    }

    // MARK: A save that fails

    /// A store whose disk can be full, and that records what it was asked to save.
    final class FullDisk: ResultsStore {
        var isFull = false
        var erasures = 0
        var kept: [Entry] = []
        private(set) var saves: [(old: [Entry], new: [Entry])] = []

        func load() -> EntryStore.Loaded { .entries(kept) }

        func save(from old: [Entry], to new: [Entry]) -> Bool {
            saves.append((old, new))
            guard !isFull else { return false }
            kept = new
            return true
        }

        func erase() -> Bool {
            erasures += 1
            kept = []
            return true
        }
    }

    @Test func aSaveThatFailsLeavesTheResultOnScreenAndSaysItIsOwed() async {
        let disk = FullDisk()
        let task = FirstTask(store: disk) { "kept" }
        disk.isFull = true

        await task.start().value

        #expect(task.entries.map(\.title) == ["kept"])
        #expect(task.save == .owed)
        #expect(disk.kept.isEmpty)
    }

    @Test func theNextChangeOffersTheStoreEverythingItHasNotAccepted() async throws {
        let disk = FullDisk()
        let task = FirstTask(store: disk) { "kept" }
        await task.start().value
        let accepted = task.entries
        disk.isFull = true
        await task.start().value
        let owed = task.entries[0]
        #expect(task.save == .owed)

        disk.isFull = false
        let removed = try #require(accepted.first)
        task.remove(removed)

        let last = try #require(disk.saves.last)
        #expect(last.old == accepted, "the store is offered the list it accepted, not the one it refused")
        #expect(last.new == [owed])
        #expect(disk.kept == [owed])
        #expect(task.save == .saved)
    }

    @Test func becomingActiveSavesWhatWasOwedAndKeepsOwingWhileTheDiskIsFull() async {
        let disk = FullDisk()
        let task = FirstTask(store: disk) { "kept" }
        disk.isFull = true
        await task.start().value

        task.reload()
        #expect(task.save == .owed)

        disk.isFull = false
        task.reload()
        #expect(task.save == .saved)
        #expect(disk.kept == task.entries)
    }

    @Test func tryAgainSavesInOneWrite() async {
        let disk = FullDisk()
        let task = FirstTask(store: disk) { "kept" }
        disk.isFull = true
        await task.start().value
        await task.start().value
        let tries = disk.saves.count

        disk.isFull = false
        task.trySavingAgain()

        #expect(disk.saves.count == tries + 1)
        #expect(disk.kept == task.entries && task.entries.count == 2)
        #expect(task.save == .saved)
        task.trySavingAgain()
        #expect(disk.saves.count == tries + 1, "nothing is owed, so nothing is written")
    }

    @Test func eraseEverythingClearsWhatIsOwed() async {
        let disk = FullDisk()
        let task = FirstTask(store: disk) { "kept" }
        disk.isFull = true
        await task.start().value
        #expect(task.save == .owed)

        #expect(await task.erase())
        disk.isFull = false
        let writes = disk.saves.count
        task.reload()
        task.trySavingAgain()

        #expect(task.save == .saved)
        #expect(disk.saves.count == writes, "an erase left a save to make")
        #expect(disk.erasures == 1 && disk.kept.isEmpty && task.entries.isEmpty)
    }

    @Test func aStoreThatCannotBeReadIsNeverOwedAnything() {
        let task = FirstTask(store: LockedStore())

        task.trySavingAgain()

        #expect(task.stored == .locked && task.save == .saved)
    }

    struct LockedStore: ResultsStore {
        func load() -> EntryStore.Loaded { .locked }
        func save(from old: [Entry], to new: [Entry]) -> Bool { false }
        func erase() -> Bool { true }
    }

    @Test func aTaskWithNoStoreOwesNothing() async {
        let task = FirstTask { "done" }

        await task.start().value

        #expect(task.save == .saved)
    }
}
