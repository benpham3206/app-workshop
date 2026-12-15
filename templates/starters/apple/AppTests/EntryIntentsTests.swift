import AppIntents
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// What Siri, Spotlight, and Shortcuts can ask of the app goes through the code the window uses, so the Start
/// button and the Start intent cannot differ.
///
/// These tests call what the system calls. They do not show that Siri hears a phrase or that Spotlight launches
/// the app; only a device does, and the module's `failures.md` lists each of those as not covered.
@Suite(.serialized)
struct EntryIntentsTests {
    actor Counter {
        var value = 0
        func increment() { value += 1 }
    }

    struct Broken: LocalizedError {
        var errorDescription: String? { "The connection dropped." }
    }

    /// A store in a folder of its own, so a test never reads the app's real file.
    private func store() -> EntryStore {
        let folder = URL.temporaryDirectory.appending(path: "entry-intents-\(UUID().uuidString)")
        return EntryStore(file: folder.appending(path: "entries.json"))
    }

    private func context(_ task: FirstTask, isSetUp: Bool = true) -> IntentContext {
        IntentContext(task: task, opening: Opening(), isSetUp: { isSetUp })
    }

    private func words(_ failure: IntentFailure) -> String {
        String(localized: failure.localizedStringResource)
    }

    // MARK: Start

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

    @Test func theIntentAndTheButtonSaveTheSameFile() async throws {
        let viaButton = store()
        let button = FirstTask(store: viaButton) { "done" }
        await button.start().value

        let viaIntent = store()
        let task = FirstTask(store: viaIntent) { "done" }
        _ = try await StartRun.run(on: context(task))

        let intentFile = try Self.titlesAndVersion(Data(contentsOf: viaIntent.file))
        let buttonFile = try Self.titlesAndVersion(Data(contentsOf: viaButton.file))
        #expect(intentFile == buttonFile)
        #expect(intentFile == "2: [\"done\"]")
    }

    /// The saved file without the ids and dates, which differ on every run.
    private static func titlesAndVersion(_ file: Data) throws -> String {
        let object = try #require(try JSONSerialization.jsonObject(with: file) as? [String: Any])
        let entries = try #require(object["entries"] as? [[String: Any]])
        return "\(object["version"] ?? "none"): \(entries.compactMap { $0["title"] as? String })"
    }

    @Test func aFailureHasTheSameWordsFromTheIntentAndTheButton() async throws {
        let button = FirstTask { throw Broken() }
        await button.start().value
        #expect(button.phase == .failed)

        let task = FirstTask { throw Broken() }
        let failure = await #expect(throws: IntentFailure.self) { try await StartRun.run(on: self.context(task)) }

        #expect(failure == .failed(button.failure))
        #expect(words(try #require(failure)) == button.failure)
        // The words went to the person through the intent, so no alert waits for the next time the app opens.
        #expect(task.phase == .idle)
    }

    @Test func theIntentWillNotSkipTheFirstQuestions() async throws {
        let counter = Counter()
        let store = store()
        let task = FirstTask(store: store) {
            await counter.increment()
            return "done"
        }

        await #expect(throws: IntentFailure.firstRunOpen) { try await StartRun.run(on: self.context(task, isSetUp: false)) }

        #expect(await counter.value == 0)
        #expect(task.entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.file.path(percentEncoded: false)))
    }

    @Test func twoRequestsAtOnceMakeOneResult() async throws {
        let counter = Counter()
        let task = FirstTask {
            await counter.increment()
            try await Task.sleep(for: .milliseconds(50))
            return "done"
        }
        let context = context(task)

        async let first = StartRun.run(on: context)
        async let second = StartRun.run(on: context)
        let results = try await [first, second]

        #expect(await counter.value == 1)
        #expect(task.entries.count == 1)
        #expect(results.map(\.id) == [task.entries[0].id, task.entries[0].id])
    }

    @Test func resultsFromANewerVersionAreLeftAloneAndTheIntentSaysSo() async throws {
        let store = store()
        try FileManager.default.createDirectory(at: store.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let newer = Data(#"{"version":3,"entries":[{"title":"kept","colour":"red"}],"folders":[]}"#.utf8)
        try newer.write(to: store.file)
        let counter = Counter()
        let task = FirstTask(store: store) {
            await counter.increment()
            return "new"
        }

        await #expect(throws: IntentFailure.newer) { try await StartRun.run(on: self.context(task)) }

        #expect(await counter.value == 0)
        #expect(try Data(contentsOf: store.file) == newer)
        #expect(!words(.newer).isEmpty)
    }

    @Test func resultsThatCannotBeReadYetAreLeftAloneAndTheIntentSaysSo() async throws {
        let real = store()
        try FileManager.default.createDirectory(at: real.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        real.save([Entry(title: "kept")])
        let before = try Data(contentsOf: real.file)
        var closed = real
        closed.steps.read = { _ in throw CocoaError(.fileReadNoPermission) }
        let task = FirstTask(store: closed) { "new" }

        await #expect(throws: IntentFailure.locked) { try await StartRun.run(on: self.context(task)) }

        #expect(try Data(contentsOf: real.file) == before)
        #expect(task.entries.isEmpty)
    }

    @Test func stoppingTheTaskEndsTheIntentWithNoResult() async throws {
        let task = FirstTask {
            try await Task.sleep(for: .seconds(60))
            return "never"
        }
        let context = context(task)

        let run = Task { try await StartRun.run(on: context) }
        while task.phase != .working { await Task.yield() }
        task.cancel()

        await #expect(throws: IntentFailure.stopped) { try await run.value }
        #expect(task.entries.isEmpty)
    }

    // MARK: Results as entities

    @Test func anEntityKeepsTheResultsIdAndHoldsOnlyItsTitleAndDate() {
        let entry = Entry(title: "Élan", created: Date(timeIntervalSince1970: 1_000))
        let entity = EntryEntity(entry)

        #expect(entity.id == entry.id)
        #expect(entity.title == "Élan")
        #expect(entity.created == entry.created)
        // What the person is told leaves the app is this list. A new field is a new thing to say.
        #expect(Mirror(reflecting: entity).children.compactMap(\.label) == ["id", "title", "created"])
    }

    @Test func aResultIsFoundByIdAfterARelaunchAndAGoneOneIsLeftOut() async throws {
        let store = store()
        let first = FirstTask(store: store) { "kept" }
        await first.start().value
        let id = try #require(first.entries.first?.id)

        let relaunched = context(FirstTask(store: store))
        #expect(relaunched.entities(for: [id]).map(\.id) == [id])

        let gone = UUID()
        #expect(relaunched.entities(for: [id, gone]).map(\.id) == [id])
        #expect(relaunched.entities(for: [gone]).isEmpty)
    }

    @Test func theSystemsQueryUsesTheSearchFieldsRule() {
        let task = FirstTask(sampleEntries: [Entry(title: "Élan"), Entry(title: "Beta"), Entry(title: "Elan Two")])
        let context = context(task)

        for typed in ["elan", "ÉLAN", " elan ", "", "zzz"] {
            #expect(context.entities(matching: typed).map(\.id) == task.entries.matching(typed).map(\.id), "\(typed)")
        }
        #expect(context.entities(matching: "elan").count == 2)
        #expect(context.entities(matching: "zzz").isEmpty)
    }

    @Test func aDeletedResultIsNoLongerSuggested() async throws {
        let task = FirstTask(sampleEntries: [Entry(title: "A"), Entry(title: "B")])
        let context = context(task)
        let gone = task.entries[0]

        task.remove(gone)

        #expect(context.suggested().map(\.id) == task.entries.map(\.id))
        #expect(context.entities(for: [gone.id]).isEmpty)
    }

    // MARK: Opening one

    @Test func openingAResultAsksTheWindowToShowIt() throws {
        let task = FirstTask(sampleEntries: [Entry(title: "A")])
        let context = context(task)
        let id = task.entries[0].id

        try OpenRun.run(id, on: context)

        #expect(context.opening.request == id)
        #expect(context.opening.take() == id)
        #expect(context.opening.request == nil)
        #expect(context.opening.take() == nil)
    }

    @Test func openingAResultThatIsGoneSaysSoAndShowsNothing() {
        let context = context(FirstTask(sampleEntries: [Entry(title: "A")]))

        #expect(throws: IntentFailure.gone) { try OpenRun.run(UUID(), on: context) }

        #expect(context.opening.request == nil)
        #expect(!words(.gone).isEmpty)
    }

    // MARK: Through the system's own door

    /// Registers the context the way `AppMain` does and calls the intents and the query as the system does, so
    /// the `@Dependency` each one reads is the one the app made.
    @Test func theIntentsAndTheQueryReadTheContextTheAppRegistered() async throws {
        let task = FirstTask(store: store()) { "from the intent" }
        let context = context(task)
        context.register()

        _ = try await StartTaskIntent().perform()
        let found = try await EntryQuery().entities(matching: "intent")
        let open = OpenEntryIntent()
        open.target = try #require(found.first)
        _ = try await open.perform()

        #expect(task.entries.map(\.title) == ["from the intent"])
        #expect(found.map(\.id) == [task.entries[0].id])
        #expect(context.opening.request == task.entries[0].id)
    }
}
