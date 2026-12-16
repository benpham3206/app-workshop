#if MODULE_FIRST_RUN
import Foundation
import Testing
import os

@testable import {{TEST_HOST_NAME}}

/// The first run: a newer version's answers and a file that cannot be read are never written over, an answer that could
/// not be saved is not lost, Erase Everything says when it could not delete, and a refused age request never traps anyone.
@MainActor
@Suite(.needsAnUnlockedScreen)
struct FirstRunTests {
    private let goal = FirstRunQuestion(id: "goal", title: "Goal", help: "Pick one.", kind: .choice([FirstRunChoice(id: "work", title: "Work")]))
    private let name = FirstRunQuestion(id: "name", title: "Name", help: "Optional.", kind: .text, isOptional: true)
    private let age = FirstRunQuestion(id: "age", title: "Age", help: "A range.", kind: .age([13, 16]))

    /// A store in a folder of its own, so a test never reads the app's real file.
    private func store() -> FirstRunStore {
        FirstRunStore(file: URL.temporaryDirectory.appending(path: "first-run-\(UUID().uuidString)/first-run.json"))
    }

    private func saved(_ store: FirstRunStore) -> FirstRunStore.Saved {
        guard case .saved(let saved) = store.load() else { return .init() }
        return saved
    }

    /// A store that already holds `data`.
    private func store(holding data: Data) throws -> FirstRunStore {
        let store = store()
        try FileManager.default.createDirectory(at: store.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: store.file)
        return store
    }

    /// Version 1, byte for byte as the first run wrote it before the file carried a version.
    static let versionOne = Data(
        #"{"answers":{"age":{"ageRange":{"from":13,"through":17}},"goal":{"choice":{"_0":"work"}},"name":{"text":{"_0":"Sam"}},"no":{"ageNotShared":{}},"open":{"ageRange":{"from":18}},"start":{"day":{"_0":{"day":14,"month":12,"year":2026}}}},"isFinished":true}"#
            .utf8)

    static let answers: [String: FirstRunAnswer] = [
        "age": .ageRange(from: 13, through: 17), "goal": .choice("work"), "name": .text("Sam"), "no": .ageNotShared,
        "open": .ageRange(from: 18, through: nil), "start": .day(FirstRunDay(year: 2026, month: 12, day: 14)),
    ]

    @Test func aNewerVersionsAnswersAreKeptAndNotAskedAgain() throws {
        let newer = Data(#"{"version":3,"answers":{"goal":{"mood":"calm"}},"isFinished":false}"#.utf8)
        let store = try store(holding: newer)

        let firstRun = FirstRun(questions: [goal], store: store)

        #expect(firstRun.phase == .done)
        #expect(firstRun.savedByNewer)
        firstRun.answer(goal, .choice("work"))
        #expect(try Data(contentsOf: store.file) == newer)
        #expect(firstRun.erase())
        #expect(!FileManager.default.fileExists(atPath: store.file.path(percentEncoded: false)))
        #expect(!firstRun.savedByNewer)
    }

    @Test func aRefusedAgeRequestStillLetsThePersonContinue() {
        let firstRun = FirstRun(questions: [age, goal], store: store())
        #expect(firstRun.beginAgeRequest())
        #expect(firstRun.phase == .requesting)
        firstRun.next()
        #expect(firstRun.index == 0)

        firstRun.finishAgeRequest(age, .ageNotShared)
        #expect(firstRun.phase == .asking)
        firstRun.next()
        #expect(firstRun.index == 1)
    }

    // MARK: What a person erased is gone, and what they changed is kept or said not to be

    /// Makes the folder refuse a delete, as a full or locked disk can, and puts it back when the test ends.
    private func refusingDeletes(in store: FirstRunStore) -> () -> Void {
        let folder = store.file.deletingLastPathComponent().path(percentEncoded: false)
        chmod(folder, 0o555)
        return { chmod(folder, 0o755) }
    }

    /// A store whose writes fail while `refuses` holds, as when the disk is full.
    private func store(refusing refuses: OSAllocatedUnfairLock<Bool>) -> FirstRunStore {
        var store = store()
        let real = store.steps
        store.steps.write = { data, url, options in
            if refuses.withLock({ $0 }) { throw POSIXError(.ENOSPC) }
            try real.write(data, url, options)
        }
        return store
    }

    @Test func eraseEverythingThatCannotDeleteTheAnswersSaysSoAndKeepsThemUntilItCan() async {
        let store = store()
        let firstRun = FirstRun(questions: [goal], store: store)
        firstRun.answer(goal, .choice("work"))
        firstRun.next()
        let folder = store.file.deletingLastPathComponent()
        var holdings = Holdings(
            task: FirstTask(), storage: Storage(support: folder, suite: UUID().uuidString),
            crashReports: CrashReports(folder: folder.appending(path: "Reports"), suite: UUID().uuidString) { _, _ in })
        holdings.firstRun = firstRun
        let eraser = Eraser()

        let restore = refusingDeletes(in: store)
        defer { restore() }
        await eraser.erase(holdings)

        #expect(eraser.phase == .failed)
        #expect(firstRun.answers["goal"] == .choice("work"))
        #expect(firstRun.phase == .done)

        restore()
        await eraser.erase(holdings)
        #expect(eraser.phase == .idle)
        #expect(firstRun.answers.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.file.path(percentEncoded: false)))
    }

    @Test func anAnswerThatCouldNotBeSavedStaysOnScreenAndIsSavedAtTheNextChange() {
        let refuses = OSAllocatedUnfairLock(initialState: true)
        let store = store(refusing: refuses)
        let firstRun = FirstRun(questions: [goal, name], store: store)

        firstRun.answer(goal, .choice("work"))

        #expect(!firstRun.isSaved)
        #expect(firstRun.answers["goal"] == .choice("work"))
        #expect(saved(store).answers.isEmpty)

        refuses.withLock { $0 = false }
        firstRun.next()

        #expect(firstRun.isSaved)
        #expect(saved(store).answers["goal"] == .choice("work"))
        #expect(FirstRun(questions: [goal, name], store: store).index == 1)
    }

    /// The rule for `write`: nobody writes before a read in this run succeeded. A file that cannot be read at launch,
    /// such as before the first unlock, is left as it is, and no answer is saved over it.
    @Test func answersAreNeverWrittenOverAFileThatCouldNotBeReadAtLaunch() throws {
        let store = try store(holding: Self.versionOne)
        var locked = store
        let real = locked.steps
        let file = store.file
        locked.steps.read = { url in
            if url == file { throw CocoaError(.fileReadNoPermission) }
            return try real.read(url)
        }

        let firstRun = FirstRun(questions: [goal, name], store: locked)
        #expect(firstRun.isLocked)
        firstRun.answer(goal, .choice("work"))
        firstRun.next()
        firstRun.reload()

        #expect(try Data(contentsOf: store.file) == Self.versionOne)
    }
}
#endif
