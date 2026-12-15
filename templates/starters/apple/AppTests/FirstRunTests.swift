import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// The first run: answers are saved as given and survive a relaunch, a required question waits for
/// its answer, a date of birth is kept only once the person picks one, and a refused age request
/// never traps anyone.
@MainActor
struct FirstRunTests {
    private let goal = FirstRunQuestion(id: "goal", title: "Goal", help: "Pick one.", kind: .choice([FirstRunChoice(id: "work", title: "Work")]))
    private let name = FirstRunQuestion(id: "name", title: "Name", help: "Optional.", kind: .text, isOptional: true)
    private let birthday = FirstRunQuestion(id: "birthday", title: "Birth date", help: "Why.", kind: .birthDate)
    private let age = FirstRunQuestion(id: "age", title: "Age", help: "A range.", kind: .age([13, 16]))

    /// A store in a folder of its own, so a test never reads the app's real file.
    private func store() -> FirstRunStore {
        FirstRunStore(file: URL.temporaryDirectory.appending(path: "first-run-\(UUID().uuidString)/first-run.json"))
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
        #expect(store.load().answers.isEmpty)

        firstRun.answer(birthday, .day(FirstRunDay(.now)))
        firstRun.next()
        #expect(firstRun.phase == .asking)

        firstRun.answer(birthday, .day(FirstRunDay(year: 1990, month: 5, day: 17)))
        firstRun.next()
        #expect(firstRun.phase == .done)
        #expect(store.load().answers["birthday"] == .day(FirstRunDay(year: 1990, month: 5, day: 17)))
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
        #expect(store.load().current == "goal")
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
