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

    /// A result the disk could not take was reported as made and was gone after a relaunch, and a deleted one came back.
    /// Each now stays as the screen shows it, the task says the save is owed, and the next try saves it.
    @Test func aChangeThatCouldNotBeSavedStaysOnScreenAndIsSavedWhenTheDiskHasRoom() async throws {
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
}
