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

    struct Broken: LocalizedError {
        var errorDescription: String? { "The connection dropped." }
    }

    /// A store that keeps its file in memory, so a test never reads the app's real file.
    private func store() -> EntryStore {
        MemoryDisk().store()
    }

    private func context(_ task: FirstTask, blocked: IntentFailure? = nil) -> IntentContext {
        IntentContext(task: task, opening: Opening(), blocked: { blocked })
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
        let buttonDisk = MemoryDisk()
        let viaButton = buttonDisk.store()
        let button = FirstTask(store: viaButton) { "done" }
        await button.start().value

        let intentDisk = MemoryDisk()
        let viaIntent = intentDisk.store()
        let task = FirstTask(store: viaIntent) { "done" }
        _ = try await StartRun.run(on: context(task))

        let intentFile = try Self.titlesAndVersion(#require(intentDisk.data(viaIntent.file)))
        let buttonFile = try Self.titlesAndVersion(#require(buttonDisk.data(viaButton.file)))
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
        let disk = MemoryDisk()
        let store = disk.store()
        let task = FirstTask(store: store) {
            await counter.increment()
            return "done"
        }

        await #expect(throws: IntentFailure.firstRunOpen) { try await StartRun.run(on: self.context(task, blocked: .firstRunOpen)) }

        #expect(await counter.value == 0)
        #expect(task.entries.isEmpty)
        #expect(disk.data(store.file) == nil)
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
        #expect(!words(.newer).isEmpty)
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

    /// The system can start the app with no window while the device is locked, and keep it running. No window becomes
    /// active when the person unlocks, so each request reads again.
    @Test func aRequestAfterAnUnlockWorksWithNoWindowOpen() async throws {
        let real = store()
        real.save([Entry(title: "kept")])
        let locked = OSAllocatedUnfairLock(initialState: true)
        let read = real.steps.read
        var closed = real
        closed.steps.read = { url in
            if locked.withLock({ $0 }) { throw CocoaError(.fileReadNoPermission) }
            return try read(url)
        }
        guard case .entries(let saved) = real.load(), let kept = saved.first else {
            Issue.record("the kept result was not saved")
            return
        }
        let context = context(FirstTask(store: closed) { "new" })

        // While it is locked, no request says that a result is gone.
        #expect(throws: IntentFailure.locked) { try OpenRun.run(kept.id, on: context) }
        #expect(throws: IntentFailure.locked) { try context.entities(for: [kept.id]) }
        #expect(throws: IntentFailure.locked) { try context.entities(matching: "kept") }

        locked.withLock { $0 = false }

        #expect(try context.entities(for: [kept.id]).map(\.id) == [kept.id])
        try OpenRun.run(kept.id, on: context)
        #expect(context.opening.request == kept.id)
        _ = try await StartRun.run(on: context)
        #expect(context.task.entries.map(\.title) == ["new", "kept"])
        #expect(real.load() == .entries(context.task.entries))
    }

    #if MODULE_FIRST_RUN
    @Test func lockedAnswersAskForAnUnlockAndNotForTheFirstQuestions() {
        let locked = OSAllocatedUnfairLock(initialState: true)
        var store = FirstRunStore(file: URL.temporaryDirectory.appending(path: "locked-\(UUID().uuidString).json"))
        store.steps.read = { _ in
            if locked.withLock({ $0 }) { throw CocoaError(.fileReadNoPermission) }
            return Data(#"{"version":2,"answers":{},"isFinished":true}"#.utf8)
        }
        let firstRun = FirstRun(questions: [], store: store)
        #expect(firstRun.standsInTheWay == .locked)

        locked.withLock { $0 = false }
        #expect(firstRun.standsInTheWay == nil)
    }

    @Test func openFirstQuestionsStandInTheWay() {
        let store = FirstRunStore(file: URL.temporaryDirectory.appending(path: "open-\(UUID().uuidString)/first-run.json"))
        let required = FirstRunQuestion.all.filter { !$0.isOptional }
        #expect(FirstRun(questions: required.isEmpty ? FirstRunQuestion.all : required, store: store).standsInTheWay == .firstRunOpen)
    }
    #endif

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
        #expect(try relaunched.entities(for: [id]).map(\.id) == [id])

        let gone = UUID()
        #expect(try relaunched.entities(for: [id, gone]).map(\.id) == [id])
        #expect(try relaunched.entities(for: [gone]).isEmpty)
    }

    @Test func theSystemsQueryUsesTheSearchFieldsRule() throws {
        let task = FirstTask(sampleEntries: [Entry(title: "Élan"), Entry(title: "Beta"), Entry(title: "Elan Two")])
        let context = context(task)

        for typed in ["elan", "ÉLAN", " elan ", "", "zzz"] {
            #expect(try context.entities(matching: typed).map(\.id) == task.entries.matching(typed).map(\.id), "\(typed)")
        }
        #expect(try context.entities(matching: "elan").count == 2)
        #expect(try context.entities(matching: "zzz").isEmpty)
    }

    @Test func aDeletedResultIsNoLongerSuggested() throws {
        let task = FirstTask(sampleEntries: [Entry(title: "A"), Entry(title: "B")])
        let context = context(task)
        let gone = task.entries[0]

        task.remove(gone)

        #expect(try context.suggested().map(\.id) == task.entries.map(\.id))
        #expect(try context.entities(for: [gone.id]).isEmpty)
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

    // MARK: Through the dependency

    /// The system fills `@Dependency` in its own perform flow, which a test cannot enter, so this sets it by hand
    /// and calls what the system calls. That the system finds the context `AppMain` registers is for a device, or
    /// for Apple's App Intents Testing framework, which needs a signed UI test run.
    @Test func theIntentsAndTheQueryRunTheCodeTheWindowRuns() async throws {
        let task = FirstTask(store: store()) { "from the intent" }
        let context = context(task)

        let start = StartTaskIntent()
        start.context = context
        _ = try await start.perform()
        let query = EntryQuery()
        query.context = context
        let found = try await query.entities(matching: "intent")
        let open = OpenEntryIntent()
        open.context = context
        open.target = try #require(found.first)
        _ = try await open.perform()

        #expect(task.entries.map(\.title) == ["from the intent"])
        #expect(found.map(\.id) == [task.entries[0].id])
        #expect(context.opening.request == task.entries[0].id)
    }
}
#endif
