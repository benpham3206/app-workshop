import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// The first run: answers are saved as given and survive a relaunch, a required question waits for
/// its answer, a date of birth is kept only once the person picks one, and a refused age request
/// never traps anyone.
@MainActor
@Suite(.needsAnUnlockedScreen)
struct FirstRunTests {
    private let goal = FirstRunQuestion(id: "goal", title: "Goal", help: "Pick one.", kind: .choice([FirstRunChoice(id: "work", title: "Work")]))
    private let name = FirstRunQuestion(id: "name", title: "Name", help: "Optional.", kind: .text, isOptional: true)
    private let birthday = FirstRunQuestion(id: "birthday", title: "Birth date", help: "Why.", kind: .birthDate)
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

    @Test func answersVersionOneWroteOpenWithEveryOne() throws {
        let store = try store(holding: Self.versionOne)

        let firstRun = FirstRun(questions: [goal], store: store)

        #expect(firstRun.phase == .done)
        #expect(firstRun.answers == Self.answers)
        #expect(try VersionedFile.version(of: Data(contentsOf: store.file)) == 2)
        #expect(saved(store).answers == Self.answers)
    }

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

    @Test func eraseEverythingAsksTheFirstRunAgainFromAnyPhase() async {
        let store = store()
        let firstRun = FirstRun(questions: [goal, age], store: store)
        firstRun.answer(goal, .choice("work"))
        firstRun.next()
        #expect(firstRun.beginAgeRequest())

        let task = FirstTask()
        var holdings = Holdings(
            task: task, storage: Storage(support: store.file.deletingLastPathComponent(), suite: UUID().uuidString),
            crashReports: CrashReports(folder: store.file.deletingLastPathComponent().appending(path: "Reports"), suite: UUID().uuidString) { _, _ in })
        holdings.firstRun = firstRun
        await Eraser().erase(holdings)

        #expect(firstRun.phase == .asking)
        #expect(firstRun.index == 0)
        #expect(firstRun.answers.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.file.path(percentEncoded: false)))
    }

    @Test func theExportHoldsEveryAnswer() throws {
        let store = try store(holding: Self.versionOne)
        let storage = Storage(support: store.file.deletingLastPathComponent(), suite: UUID().uuidString)

        let data = try ExportFile(storage: storage).data()

        let export = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let answers = try #require(export["answers"] as? [[String: Any]])
        #expect(answers.compactMap { $0["id"] as? String } == Self.answers.keys.sorted())
        let values = Dictionary(uniqueKeysWithValues: answers.map { ($0["id"] as! String, $0["answer"]!) })
        #expect(values["start"] as? String == "2026-12-14")
        #expect(values["goal"] as? String == "work")
        #expect(values["name"] as? String == "Sam")
        #expect(values["age"] as? [String: Int] == ["from": 13, "through": 17])
        #expect(values["open"] as? [String: Int] == ["from": 18])
        #expect(values["no"] as? String == "not shared")
    }

    @Test func aRequiredQuestionWaitsForItsAnswer() {
        let firstRun = FirstRun(questions: [goal, name], store: store())
        firstRun.next()
        firstRun.skip()
        firstRun.answer(goal, .choice("gone"))
        firstRun.next()
        #expect(firstRun.index == 0)

        firstRun.answer(goal, .choice("work"))
        firstRun.next()
        #expect(firstRun.index == 1)
    }

    @Test func aBirthDateIsKeptOnlyOnceThePersonPicksADayBeforeToday() {
        let store = store()
        let firstRun = FirstRun(questions: [birthday], store: store)
        firstRun.next()
        #expect(firstRun.phase == .asking)
        #expect(saved(store).answers.isEmpty)

        firstRun.answer(birthday, .day(FirstRunDay(.now)))
        firstRun.next()
        #expect(firstRun.phase == .asking)

        firstRun.answer(birthday, .day(FirstRunDay(year: 1990, month: 5, day: 17)))
        firstRun.next()
        #expect(firstRun.phase == .done)
        #expect(saved(store).answers["birthday"] == .day(FirstRunDay(year: 1990, month: 5, day: 17)))
    }

    @Test func aRelaunchOpensOnTheSameQuestionWithTheAnswers() {
        let store = store()
        let first = FirstRun(questions: [goal, name, birthday], store: store)
        first.answer(goal, .choice("work"))
        first.next()
        first.answer(name, .text("Sam"))

        let relaunched = FirstRun(questions: [goal, name, birthday], store: store)
        #expect(relaunched.phase == .asking)
        #expect(relaunched.index == 1)
        #expect(relaunched.answers == first.answers)
    }

    @Test func goingBackKeepsTheAnswers() {
        let store = store()
        let firstRun = FirstRun(questions: [goal, name], store: store)
        firstRun.answer(goal, .choice("work"))
        firstRun.next()
        firstRun.back(to: 0)
        #expect(firstRun.index == 0)
        #expect(firstRun.answers["goal"] == .choice("work"))
        #expect(saved(store).current == "goal")
    }

    @Test func anOptionalQuestionCanBeSkipped() {
        let firstRun = FirstRun(questions: [name], store: store())
        firstRun.answer(name, .text("Sam"))
        firstRun.skip()
        #expect(firstRun.phase == .done)
        #expect(firstRun.answers["name"] == nil)
    }

    @Test func itStaysDoneUntilTheAnswersAreDeleted() {
        let store = store()
        let first = FirstRun(questions: [goal], store: store)
        first.answer(goal, .choice("work"))
        first.next()

        let relaunched = FirstRun(questions: [goal], store: store)
        #expect(relaunched.phase == .done)
        relaunched.erase()
        #expect(relaunched.phase == .asking)
        #expect(relaunched.answers.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.file.path))
    }

    @Test func aRequiredQuestionAddedLaterIsAskedAndAnOptionalOneIsNot() {
        let store = store()
        let first = FirstRun(questions: [goal], store: store)
        first.answer(goal, .choice("work"))
        first.next()

        #expect(FirstRun(questions: [goal, name], store: store).phase == .done)
        let updated = FirstRun(questions: [goal, birthday], store: store)
        #expect(updated.phase == .asking)
        #expect(updated.index == 1)
    }

    @Test func anUnreadableFileIsSetAsideNotOverwritten() throws {
        let store = store()
        try FileManager.default.createDirectory(at: store.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.file)

        let firstRun = FirstRun(questions: [goal], store: store)
        #expect(firstRun.answers.isEmpty)
        #expect(firstRun.phase == .asking)
        let aside = store.file.deletingPathExtension().appendingPathExtension("unreadable.json")
        #expect(try Data(contentsOf: aside) == Data("not json".utf8))
    }

    @Test func aDayIsTheSameDayInEveryTimeZone() throws {
        let day = FirstRunDay(year: 1990, month: 1, day: 1)
        for offset in [-12, 0, 14] {
            let zone = try #require(TimeZone(secondsFromGMT: offset * 3600))
            #expect(FirstRunDay(day.date(in: zone), in: zone) == day)
        }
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
}
