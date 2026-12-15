import Foundation
import Testing
import os

@testable import {{TEST_HOST_NAME}}

/// Results outlive the app: saved on every change, read back at launch, never overwritten when unreadable.
@Suite(.needsAnUnlockedScreen)
struct EntryStoreTests {
    /// A store in a folder of its own, so a test never reads the app's real file.
    private func store() -> EntryStore {
        let folder = URL.temporaryDirectory.appending(path: "entry-store-\(UUID().uuidString)")
        return EntryStore(file: folder.appending(path: "entries.json"))
    }

    @Test func aResultIsThereAfterARelaunch() async {
        let store = store()
        let first = FirstTask(store: store) { "kept" }
        await first.start().value

        let relaunched = FirstTask(store: store)
        #expect(relaunched.entries == first.entries)
        #expect(relaunched.entries.map(\.title) == ["kept"])
    }

    @Test func aRemovedResultStaysRemovedAndUndoMakesANewOne() async throws {
        let store = store()
        let task = FirstTask(store: store) { "kept" }
        let undo = UndoManager()
        undo.groupsByEvent = false
        await task.start().value
        let entry = try #require(task.entries.first)

        undo.beginUndoGrouping()
        task.remove(entry, undo: undo)
        undo.endUndoGrouping()
        #expect(store.load() == .entries([]))

        undo.undo()
        let back = try #require(task.entries.first)
        #expect(back.title == entry.title && back.created == entry.created && back.id != entry.id)
        #expect(store.load() == .entries([back]))
    }

    // MARK: A disk that is full

    /// The store with its disk full while the lock is true.
    private func full(_ store: EntryStore, _ isFull: OSAllocatedUnfairLock<Bool>) -> EntryStore {
        let real = VersionedFile.Steps()
        var full = store
        full.steps.write = { data, url, options in
            if isFull.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) }
            try real.write(data, url, options)
        }
        return full
    }

    /// A result the disk could not take was reported as made and was gone after a relaunch. It now stays on screen,
    /// the task says it is owed, and the next try saves it.
    @Test func aNewResultThatCouldNotBeSavedStaysOnScreenAndIsSavedWhenTheDiskHasRoom() async {
        let isFull = OSAllocatedUnfairLock(initialState: true)
        let store = store()
        let task = FirstTask(store: full(store, isFull)) { "kept" }

        await task.start().value

        #expect(task.entries.map(\.title) == ["kept"] && task.save == .owed)
        #expect(FirstTask(store: store).entries.isEmpty, "a relaunch before the retry loses it, so the person is told")

        isFull.withLock { $0 = false }
        task.trySavingAgain()

        #expect(task.save == .saved)
        #expect(FirstTask(store: store).entries == task.entries)
    }

    /// A deleted result left the screen and was back after a relaunch. It now stays deleted on screen, the task says
    /// the delete is owed, and the next try saves it.
    @Test func aDeleteThatCouldNotBeSavedStaysOnScreenAndIsSavedWhenTheDiskHasRoom() async throws {
        let isFull = OSAllocatedUnfairLock(initialState: false)
        let store = store()
        let task = FirstTask(store: full(store, isFull)) { "kept" }
        await task.start().value
        let entry = try #require(task.entries.first)

        isFull.withLock { $0 = true }
        task.remove(entry)

        #expect(task.entries.isEmpty && task.save == .owed)
        #expect(FirstTask(store: store).entries == [entry], "a relaunch before the retry brings it back, so the person is told")

        isFull.withLock { $0 = false }
        task.reload()

        #expect(task.save == .saved)
        #expect(FirstTask(store: store).entries.isEmpty)
    }

    @Test func theNextChangeSavesWhatWasOwedInOneWrite() async {
        let isFull = OSAllocatedUnfairLock(initialState: false)
        let writes = OSAllocatedUnfairLock(initialState: 0)
        let store = store()
        var counted = full(store, isFull)
        let write = counted.steps.write
        counted.steps.write = { data, url, options in
            writes.withLock { $0 += 1 }
            try write(data, url, options)
        }
        let task = FirstTask(store: counted) { "kept" }
        isFull.withLock { $0 = true }
        await task.start().value

        isFull.withLock { $0 = false }
        writes.withLock { $0 = 0 }
        await task.start().value

        #expect(task.entries.count == 2 && task.save == .saved)
        #expect(writes.withLock { $0 } == 1)
        #expect(FirstTask(store: store).entries == task.entries)
    }

    @Test func eraseEverythingClearsWhatIsOwedAndWritesNothingAfterwards() async {
        let isFull = OSAllocatedUnfairLock(initialState: true)
        let store = store()
        let task = FirstTask(store: full(store, isFull)) { "kept" }
        await task.start().value
        #expect(task.save == .owed)

        #expect(await task.erase())
        isFull.withLock { $0 = false }
        task.reload()
        task.trySavingAgain()

        #expect(task.save == .saved)
        #expect(!FileManager.default.fileExists(atPath: store.file.path(percentEncoded: false)))
    }

    @Test func aFileThisBuildCannotReadIsSetAsideNotOverwritten() async throws {
        let store = store()
        try FileManager.default.createDirectory(at: store.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let unreadable = Data("not the results".utf8)
        try unreadable.write(to: store.file)

        let task = FirstTask(store: store) { "new" }
        #expect(task.entries.isEmpty)
        await task.start().value

        let aside = store.file.deletingPathExtension().appendingPathExtension("unreadable.json")
        #expect(try Data(contentsOf: aside) == unreadable)
        #expect(store.load() == .entries(task.entries))
        #expect(task.entries.map(\.title) == ["new"])
    }
}
