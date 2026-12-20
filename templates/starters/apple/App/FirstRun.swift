#if MODULE_FIRST_RUN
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

/// The answers on disk: `Store.answers`, one JSON file in Application Support.
///
/// `VersionedFile` holds the rules that keep it through an update. When a field of `Saved` or a case
/// of `FirstRunAnswer` changes, raise `Store.answers.version` and add the step from the old form.
struct FirstRunStore: Sendable {
    /// The form on disk today. Version 1 had the same fields and no version number.
    struct Saved: Codable, Equatable {
        var version = Store.answers.version
        var answers: [String: FirstRunAnswer] = [:]
        /// The question on screen, so a relaunch opens there.
        var current: String?
        var isFinished = false
    }

    enum Loaded: Equatable {
        case saved(Saved)
        /// A newer version of the app saved them. The file is left as it is.
        case newer
        /// They cannot be read now, such as before the device is unlocked.
        case locked
    }

    let file: URL
    var steps = VersionedFile.Steps()

    static let standard = FirstRunStore(file: Storage.standard.url(Store.answers.file!))

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "first-run")

    nonisolated static func versionTwo(_ old: Data) throws -> Data {
        guard var object = try JSONSerialization.jsonObject(with: old) as? [String: Any] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        object["version"] = 2
        return try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
    }

    private var versioned: VersionedFile {
        VersionedFile(
            url: file, version: Store.answers.version, protection: Store.answers.protection?.writingOptions ?? [],
            upgrades: [Self.versionTwo], steps: steps)
    }

    func load() -> Loaded {
        switch versioned.read({ try JSONDecoder().decode(Saved.self, from: $0) }) {
        case .missing:
            return .saved(Saved())
        case .value(let saved):
            return .saved(saved)
        case .newer:
            return .newer
        case .locked:
            return .locked
        case .broken(let error):
            Self.log.error("Load answers failed. \(error.localizedDescription, privacy: .private)")
            return .saved(Saved())
        }
    }

    /// False when the write failed, so the caller can say the answers are not saved and write them again.
    @discardableResult
    func save(_ saved: Saved) -> Bool {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            try versioned.write(encoder.encode(saved))
            return true
        } catch {
            Self.log.error("Save answers failed. \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    /// Removes the answers and every copy beside them. False when a file is still there.
    @discardableResult
    func delete() -> Bool {
        Storage.remove(versioned.all)
    }
}

/// The first run: which question is on screen, what was answered, and whether it is done. Every
/// answer is saved as it is given.
@Observable
final class FirstRun {
    /// What the person reads while an answer could not be written. Results use the same sentence.
    static let notSaved = LocalizedStringResource("Your latest changes are not saved yet. If this device is full, make some room and try again.")

    let questions: [FirstRunQuestion]
    private(set) var phase = FirstRunPhase.asking
    private(set) var index = 0
    private(set) var answers: [String: FirstRunAnswer] = [:]
    /// A newer version of the app saved the answers. This one leaves the file as it is and asks nothing.
    private(set) var savedByNewer = false
    /// The answers cannot be read yet. Nothing is written until they are.
    private(set) var isLocked = false
    /// False while the latest answers could not be written, so a relaunch would lose them. They stay on screen, and the
    /// next change and the next time the app becomes active write them again.
    private(set) var isSaved = true
    /// What is on screen while the file does not hold it, or nil when it does. An export reads this.
    var unsaved: [String: FirstRunAnswer]? { isSaved ? nil : answers }
    /// True when Delete Answers could not remove the file. The answers stay, because they are still on disk.
    private(set) var eraseFailed = false
    private let store: FirstRunStore

    init(questions: [FirstRunQuestion] = FirstRunQuestion.all, store: FirstRunStore = .standard) {
        self.questions = questions
        self.store = store
        open(store.load())
    }

    /// Reads the answers again after the device is unlocked, and writes again an answer that could not be written. Call
    /// when the app becomes active.
    func reload() {
        if isLocked {
            open(store.load())
        } else if !isSaved {
            save()
        }
    }

    private func open(_ loaded: FirstRunStore.Loaded) {
        switch loaded {
        case .saved(let saved):
            isLocked = false
            resume(saved)
        case .newer:
            isLocked = false
            savedByNewer = true
            send(.finish)
        case .locked:
            isLocked = true
        }
    }

    private func resume(_ saved: FirstRunStore.Saved) {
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

    /// Deletes every answer and starts the first run again. The file goes first, and what is on screen changes only when
    /// it is gone. False when a saved file is still there: the answers stay, and `eraseFailed` says so.
    @discardableResult
    func erase() -> Bool {
        guard store.delete() else {
            eraseFailed = true
            return false
        }
        eraseFailed = false
        send(.erase)  // Every phase takes it. The file is gone, so what is on screen goes too.
        answers = [:]
        index = 0
        savedByNewer = false
        isLocked = false
        isSaved = true
        return true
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
        guard !isLocked, !savedByNewer else { return }
        isSaved = store.save(.init(answers: answers, current: phase == .done ? nil : question.id, isFinished: phase == .done))
    }

    #if MEASURE
    /// A first run already done, so the speed measures open the app's first screen.
    static func measuring() -> FirstRun {
        FirstRun(questions: [], store: FirstRunStore(file: .temporaryDirectory.appending(path: "first-run-measure.json")))
    }
    #endif
}
#endif
