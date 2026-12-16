#if MODULE_APP_INTENTS
import AppIntents
import Foundation
import Testing
import os

@testable import {{TEST_HOST_NAME}}

/// What Siri, Spotlight, and Shortcuts can ask of the app goes through the code the window uses, so the Start
/// button and the Start intent cannot differ.
///
/// These tests call what the system calls. They do not show that Siri hears a phrase or that Spotlight launches
/// the app; only a device does, and the module's `failures.md` lists each of those as not covered.
struct EntryIntentsTests {
    actor Counter {
        var value = 0
        func increment() { value += 1 }
    }

    /// A store that keeps its file in memory, so a test never reads the app's real file.
    private func store() -> EntryStore {
        MemoryDisk().store()
    }

    private func context(_ task: FirstTask, blocked: IntentFailure? = nil) -> IntentContext {
        IntentContext(task: task, opening: Opening(), blocked: { blocked })
    }

    @Test func theIntentAndTheButtonMakeTheSameResultInTheSameStore() async throws {
        let store = store()
        let counter = Counter()
        let task = FirstTask(store: store) {
            await counter.increment()
            return "done"
        }
        let context = context(task)

        let fromIntent = try await StartRun.run(on: context)
        await task.start().value  // The button's call.

        #expect(await counter.value == 2)
        #expect(task.entries.count == 2)
        #expect(task.entries.map(\.title) == ["done", "done"])
        // The intent's result is the one the list shows, saved in the file the app reads at launch.
        #expect(task.entries.last == fromIntent)
        #expect(store.load() == .entries(task.entries))
        #expect(FirstTask(store: store).entries == task.entries)
    }

    @Test func resultsFromANewerVersionAreLeftAloneAndTheIntentSaysSo() async throws {
        let disk = MemoryDisk()
        let store = disk.store()
        let newer = Data(#"{"version":3,"entries":[{"title":"kept","colour":"red"}],"folders":[]}"#.utf8)
        disk.set(newer, at: store.file)
        let counter = Counter()
        let task = FirstTask(store: store) {
            await counter.increment()
            return "new"
        }

        await #expect(throws: IntentFailure.newer) { try await StartRun.run(on: self.context(task)) }

        #expect(await counter.value == 0)
        #expect(disk.data(store.file) == newer)
        #expect(disk.names == ["entries.json"])
    }

    @Test func resultsThatCannotBeReadYetAreLeftAloneAndTheIntentSaysSo() async throws {
        let disk = MemoryDisk()
        let real = disk.store()
        real.save([Entry(title: "kept")])
        let before = try #require(disk.data(real.file))
        var closed = real
        closed.steps.read = { _ in throw CocoaError(.fileReadNoPermission) }
        let task = FirstTask(store: closed) { "new" }

        await #expect(throws: IntentFailure.locked) { try await StartRun.run(on: self.context(task)) }

        #expect(disk.data(real.file) == before)
        #expect(task.entries.isEmpty)
    }

    @Test func anEntityKeepsTheResultsIdAndHoldsOnlyItsTitleAndDate() {
        let entry = Entry(title: "Élan", created: Date(timeIntervalSince1970: 1_000))
        let entity = EntryEntity(entry)

        #expect(entity.id == entry.id)
        #expect(entity.title == "Élan")
        #expect(entity.created == entry.created)
        // What the person is told leaves the app is this list. A new field is a new thing to say.
        #expect(Mirror(reflecting: entity).children.compactMap(\.label) == ["id", "title", "created"])
    }

    // MARK: Through the dependency
}
#endif
