import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// What the first task keeps when a save fails, a store cannot be read, or a removal is undone.
struct FirstTaskTests {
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
        #expect(task.entries.map(\.title) == ["kept"] && task.save == .owed, "the result stays on screen and the save is owed")

        task.reload()
        #expect(task.save == .owed)

        disk.isFull = false
        task.reload()
        #expect(task.save == .saved)
        #expect(disk.kept == task.entries)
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
}
