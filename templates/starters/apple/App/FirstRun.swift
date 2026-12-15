import Foundation
import Observation
import os

/// One question of the first run. `product.json` declares the questions under `first_run`, and the
/// workshop writes them into `FirstRunQuestions.swift`.
struct FirstRunQuestion: Identifiable {
    enum Kind {
        case choice([FirstRunChoice])
        /// Any day. The picker opens on today.
        case date
        /// The person's date of birth. Nothing is kept until they pick a day before today.
        case birthDate
        case text
        /// The ages that split the ranges, such as 13 and 16. Apple returns a range and no date of birth.
        case age([Int])
    }

    let id: String
    let title: LocalizedStringResource
    /// A line under the question, when the builder wrote one.
    var help: LocalizedStringResource? = nil
    let kind: Kind
    var isOptional = false

    /// Whether `answer` answers this question. A missing, stale, or impossible answer does not.
    func accepts(_ answer: FirstRunAnswer?, today: Date = .now) -> Bool {
        switch (kind, answer) {
        case (.choice(let choices), .choice(let chosen)): choices.contains { $0.id == chosen }
        case (.date, .day): true
        case (.birthDate, .day(let day)): day < FirstRunDay(today)
        case (.text, .text(let text)): !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case (.age, .ageRange), (.age, .ageNotShared): true
        default: false
        }
    }
}

struct FirstRunChoice: Identifiable {
    let id: String
    let title: LocalizedStringResource
}

/// What a person answered.
enum FirstRunAnswer: Codable, Equatable {
    case choice(String)
    case day(FirstRunDay)
    case text(String)
    /// The bounds of the range the person shared. Apple leaves one open below the first age and above the last.
    case ageRange(from: Int?, through: Int?)
    /// The person did not share a range, or this device could not give one.
    case ageNotShared
}

/// A day on the Gregorian calendar. Keeping the day, not a moment, keeps a birthday on the same day
/// when the person changes time zone.
struct FirstRunDay: Codable, Equatable, Comparable {
    let year: Int
    let month: Int
    let day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init(_ date: Date, in timeZone: TimeZone = .current) {
        let parts = Self.calendar(timeZone).dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// Noon on this day, so a picker shows the same day in any time zone.
    func date(in timeZone: TimeZone = .current) -> Date {
        Self.calendar(timeZone).date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .now
    }

    static func < (lhs: FirstRunDay, rhs: FirstRunDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

/// The answers on disk: one JSON file in Application Support, so deleting the app deletes them.
///
/// The write is atomic, so a save that is cut short leaves the last complete file. A file this
/// build cannot read is set aside, never overwritten.
struct FirstRunStore: Sendable {
    struct Saved: Codable, Equatable {
        var answers: [String: FirstRunAnswer] = [:]
        /// The question on screen, so a relaunch opens there.
        var current: String?
        var isFinished = false
    }

    let file: URL

    static let standard = FirstRunStore(file: .applicationSupportDirectory.appending(path: "first-run.json"))

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "first-run")

    func load() -> Saved {
        guard let data = try? Data(contentsOf: file) else { return Saved() }
        do {
            return try JSONDecoder().decode(Saved.self, from: data)
        } catch {
            let aside = file.deletingPathExtension().appendingPathExtension("unreadable.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            Self.log.error("Load answers failed. \(error.localizedDescription, privacy: .private)")
            return Saved()
        }
    }

    func save(_ saved: Saved) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(saved).write(to: file, options: .atomic)
        } catch {
            Self.log.error("Save answers failed. \(error.localizedDescription, privacy: .private)")
        }
    }

    func delete() {
        do {
            try FileManager.default.removeItem(at: file)
        } catch CocoaError.fileNoSuchFile {
            // Nothing was saved yet.
        } catch {
            Self.log.error("Delete answers failed. \(error.localizedDescription, privacy: .private)")
        }
    }
}

/// The first run: which question is on screen, what was answered, and whether it is done. Every
/// answer is saved as it is given.
@Observable
final class FirstRun {
    let questions: [FirstRunQuestion]
    private(set) var phase = FirstRunPhase.asking
    private(set) var index = 0
    private(set) var answers: [String: FirstRunAnswer]
    private let store: FirstRunStore

    init(questions: [FirstRunQuestion] = FirstRunQuestion.all, store: FirstRunStore = .standard) {
        let saved = store.load()
        self.questions = questions
        self.store = store
        answers = saved.answers
        // A question added or changed by an update is asked again only when it is required.
        let unanswered = questions.firstIndex { !$0.isOptional && !$0.accepts(saved.answers[$0.id]) }
        if questions.isEmpty || (saved.isFinished && unanswered == nil) {
            send(.finish)
        } else if saved.isFinished {
            index = unanswered ?? 0
        } else if let current = questions.firstIndex(where: { $0.id == saved.current }) {
            // Never past a required question that has no answer.
            index = min(current, unanswered ?? current)
        }
    }

    var question: FirstRunQuestion { questions[index] }

    /// Keeps an answer the moment it is given. nil removes it.
    func answer(_ question: FirstRunQuestion, _ value: FirstRunAnswer?) {
        answers[question.id] = value
        save()
    }

    func next() {
        guard question.accepts(answers[question.id]) else { return }
        advance(.next)
    }

    func skip() {
        guard phase == .asking, question.isOptional else { return }
        answers[question.id] = nil
        advance(.skip)
    }

    /// Returns to an earlier question, keeping every answer.
    func back(to earlier: Int) {
        while index > max(earlier, 0), send(.back) {
            index -= 1
        }
        save()
    }

    /// The system's age sheet is going up. False when a request is already under way.
    @discardableResult
    func beginAgeRequest() -> Bool {
        send(.request)
    }

    func finishAgeRequest(_ question: FirstRunQuestion, _ value: FirstRunAnswer) {
        guard send(.received) else { return }
        answer(question, value)
    }

    /// Deletes every answer and starts the first run again.
    func erase() {
        guard send(.erase) else { return }
        answers = [:]
        index = 0
        store.delete()
    }

    private func advance(_ event: FirstRunEvent) {
        if index + 1 < questions.count {
            guard send(event) else { return }
            index += 1
        } else {
            guard send(.finish) else { return }
        }
        save()
    }

    /// The one place the phase changes, through the chart's function.
    @discardableResult
    private func send(_ event: FirstRunEvent) -> Bool {
        guard let next = phase.next(event) else { return false }
        phase = next
        return true
    }

    private func save() {
        store.save(.init(answers: answers, current: phase == .done ? nil : question.id, isFinished: phase == .done))
    }

    #if MEASURE
    /// A first run already done, so the speed measures open the app's first screen.
    static func measuring() -> FirstRun {
        FirstRun(questions: [], store: FirstRunStore(file: .temporaryDirectory.appending(path: "first-run-measure.json")))
    }
    #endif
}
