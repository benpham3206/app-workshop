#if MODULE_VOICE
import Foundation

/// The words of one voice note, as phrases. Each phrase says where it sits in the audio when the device told.
///
/// They are saved beside the recording as plain words in `transcript.txt`, which is what a person reads, copies, and exports,
/// and as `.times.json`, which only the player reads, to show the phrase being spoken. The leading dot keeps the times out of
/// the export.
nonisolated struct VoiceTranscript: Equatable, Sendable {
    nonisolated struct Phrase: Codable, Equatable, Sendable {
        var text: String
        /// Seconds into the recording. Nil when the device gave no times.
        var start: TimeInterval?
        var end: TimeInterval?
    }

    private(set) var phrases: [Phrase] = []

    static let textName = "transcript.txt"
    static let timesName = ".times.json"

    var text: String { phrases.map(\.text).joined(separator: " ") }
    var isEmpty: Bool { phrases.isEmpty }
    var hasTimes: Bool { phrases.contains { $0.start != nil } }

    init(phrases: [Phrase] = []) {
        for phrase in phrases { append(phrase) }
    }

    /// Adds a phrase after the ones so far. A phrase of nothing but spaces is not a phrase.
    mutating func append(_ phrase: Phrase) {
        let words = phrase.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        phrases.append(Phrase(text: words, start: phrase.start, end: phrase.end))
    }

    /// The phrase being spoken `time` seconds in: the last that has begun. Nil before the first, and when there are no times.
    func phraseIndex(at time: TimeInterval) -> Int? {
        phrases.lastIndex { ($0.start ?? .infinity) <= time }
    }

    // MARK: Files

    /// What goes in the two files. The times are nil when the device gave none.
    func files() throws -> (text: Data, times: Data?) {
        (Data(text.utf8), hasTimes ? try JSONEncoder().encode(phrases) : nil)
    }

    /// The words saved in an attachment's folder, or nil when none were saved. Empty words are saved on purpose, so that a
    /// recording with nothing in it is told from one whose words were never written.
    static func read(in folder: URL) -> VoiceTranscript? {
        guard let data = try? Data(contentsOf: folder.appending(path: textName)) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        if let times = try? Data(contentsOf: folder.appending(path: timesName)),
            let phrases = try? JSONDecoder().decode([Phrase].self, from: times),
            VoiceTranscript(phrases: phrases).text == text
        {
            return VoiceTranscript(phrases: phrases)
        }
        // Times that do not match the words are not used, since they would point at the wrong place.
        return VoiceTranscript(phrases: [Phrase(text: text)])
    }
}
#endif
