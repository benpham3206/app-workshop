#if MODULE_VOICE
import AVFAudio
import Foundation

@testable import {{TEST_HOST_NAME}}

// The device, the speech models, and the disk, scripted. `VoiceTests` runs the scenarios below in the app's tests, and
// `tests/voice` compiles this file with `VoiceSession.swift` alone, so a fault planted in the session has to fail one. A
// scenario is here only when what it guards would lose a person's recording or words, keep the microphone on when it should be
// off, or lock the person out.

/// Holds a script's step until the test lets it go, so a test can say what happens before and after it.
final class Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        let all = waiting
        waiting = []
        for each in all { each.resume() }
    }
}

final class ScriptedRecorder: VoiceRecorder {
    var onEvent: ((VoiceDeviceEvent) -> Void)?
    var startError: VoiceFailure?
    var resumeError: VoiceFailure?
    private(set) var isRecording = false
    private(set) var started = 0
    private(set) var finished = 0
    private(set) var file: URL?
    private(set) var seconds: TimeInterval = 0

    func start(writingTo file: URL, audio: (any VoiceAudioSink)?) throws {
        if let startError { throw startError }
        self.file = file
        started += 1
        isRecording = true
    }

    func pause() { isRecording = false }

    func resume() throws {
        if let resumeError { throw resumeError }
        isRecording = true
    }

    func finish() -> TimeInterval {
        isRecording = false
        finished += 1
        return seconds
    }

    /// The person talks for a while. Nothing is recorded while it is paused.
    func talk(for length: TimeInterval) {
        guard isRecording else { return }
        seconds += length
        onEvent?(.meter(level: 0.5, seconds: seconds))
    }

    func report(_ event: VoiceDeviceEvent) { onEvent?(event) }
}

final class ScriptedMicrophone: MicrophonePermission {
    var access: MicrophoneAccess
    var answer = true
    private(set) var asked = 0

    init(_ access: MicrophoneAccess = .notAsked) { self.access = access }

    func ask() async -> Bool {
        asked += 1
        access = answer ? .allowed : .refused
        return answer
    }
}

final class ScriptedStore: VoiceStore {
    var beginError: (any Error)?
    var keepError: (any Error)?
    private(set) var takes: [VoiceTake] = []
    private(set) var words: [UUID: VoiceTranscript] = [:]
    private(set) var discarded: [UUID] = []

    func begin(on entry: UUID) async throws -> VoiceTake {
        if let beginError { throw beginError }
        let take = VoiceTake(id: UUID(), entry: entry, file: URL(filePath: "/voice/\(UUID().uuidString).caf"))
        takes.append(take)
        return take
    }

    func keepWords(_ transcript: VoiceTranscript, for take: VoiceTake) throws {
        if let keepError { throw keepError }
        words[take.id] = transcript
    }

    func discard(_ take: VoiceTake) { discarded.append(take.id) }
}

nonisolated final class SilentSink: VoiceAudioSink {
    func receive(_ buffer: AVAudioPCMBuffer) {}
}

final class ScriptedLive: VoiceLiveWords {
    let sink: any VoiceAudioSink = SilentSink()
    let updates: AsyncStream<WordsUpdate>
    private let continuation: AsyncStream<WordsUpdate>.Continuation
    private(set) var isFinished = false

    init() { (updates, continuation) = AsyncStream.makeStream(of: WordsUpdate.self) }

    func say(_ text: String, final: Bool, from start: TimeInterval? = nil, to end: TimeInterval? = nil) {
        continuation.yield(WordsUpdate(phrase: .init(text: text, start: start, end: end), isFinal: final))
    }

    func finish() async {
        isFinished = true
        continuation.finish()
    }
}

final class ScriptedSpeech: VoiceTranscribing {
    var availability = WordsAvailability.ready
    var live = ScriptedLive()
    var late = VoiceTranscript(phrases: [.init(text: "words that came later")])
    var startError: (any Error)?
    /// The model arrives, and the words of a file can be made, when these are opened.
    let model = Gate()
    let transcribing = Gate()
    private(set) var installs = 0

    func availability(for locale: Locale) async -> WordsAvailability { availability }

    func install(for locale: Locale, progress: @escaping (Double) -> Void) async throws {
        installs += 1
        progress(0.5)
        await model.wait()
        progress(1)
    }

    func startLive(for locale: Locale) async throws -> any VoiceLiveWords {
        if let startError { throw startError }
        return live
    }

    func transcribe(file: URL, for locale: Locale) async throws -> VoiceTranscript {
        await transcribing.wait()
        return late
    }
}

/// A session with everything scripted.
struct VoiceBench {
    let recorder = ScriptedRecorder()
    let speech = ScriptedSpeech()
    let microphone: ScriptedMicrophone
    let store = ScriptedStore()
    let session: VoiceSession
    let entry = UUID()

    init(_ access: MicrophoneAccess = .notAsked, keepsGoingInBackground: Bool = false) {
        microphone = ScriptedMicrophone(access)
        session = VoiceSession(
            recorder: recorder, speech: speech, microphone: microphone, store: store,
            locale: Locale(identifier: "en_US"), keepsGoingInBackground: keepsGoingInBackground)
    }

    /// Record is chosen, and the recording is going.
    func recording() async {
        await session.record(on: entry)
    }

    /// Lets the session's own tasks run, such as the words that were said a moment ago.
    func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }
}

/// Each scenario gives the problems it found, and none when the rule holds.
enum VoiceScenarios {
    struct Problems {
        private(set) var found: [String] = []
        mutating func expect(_ holds: Bool, _ why: @autoclosure () -> String) {
            if !holds { found.append(why()) }
        }
    }

    static let all: [(name: String, run: () async -> [String])] = [
        ("aRecordingNeverWaitsForItsWordsAndEndsWhole", aRecordingNeverWaitsForItsWordsAndEndsWhole),
        ("anInterruptionPausesAndSaysWhy", anInterruptionPausesAndSaysWhy),
        ("wordsThatArriveAfterDoneAreKeptWithTheirOwnRecording", wordsThatArriveAfterDoneAreKeptWithTheirOwnRecording),
        ("aNoToTheMicrophoneLeavesAWorkingApp", aNoToTheMicrophoneLeavesAWorkingApp),
        ("aFullDeviceKeepsWhatWasRecorded", aFullDeviceKeepsWhatWasRecorded),
        ("eraseEverythingStopsTheRecording", eraseEverythingStopsTheRecording),
    ]

    /// Record starts at once while the language's model is still downloading, and Pause, Go On, and Done leave one whole file.
    static func aRecordingNeverWaitsForItsWordsAndEndsWhole() async -> [String] {
        var check = Problems()
        let bench = VoiceBench()
        bench.speech.availability = .needsDownload
        await bench.recording()
        check.expect(bench.session.phase == .recording, "Record did not start while the model downloads: \(bench.session.phase)")
        check.expect(bench.store.takes.count == 1, "no recording was made on the result")
        bench.recorder.talk(for: 3)
        bench.session.pause()
        check.expect(bench.session.phase == .paused && !bench.recorder.isRecording, "Pause did not pause")
        bench.session.resume()
        check.expect(bench.session.phase == .recording && bench.recorder.isRecording, "Go On did not go on")
        bench.recorder.talk(for: 2)
        await bench.session.done()
        check.expect(bench.session.phase == .done, "Done did not keep it: \(bench.session.phase)")
        check.expect(bench.recorder.finished == 1, "the file was closed \(bench.recorder.finished) times, so it may be cut")
        check.expect(bench.session.seconds == 5, "the length was \(bench.session.seconds)")
        check.expect(bench.store.discarded.isEmpty, "a recording that was spoken into was thrown away")
        return check.found
    }

    /// A call, Siri, another app's sound, or lost headphones pause the recording and say why, and Go On waits for the person.
    static func anInterruptionPausesAndSaysWhy() async -> [String] {
        var check = Problems()
        let bench = VoiceBench()
        await bench.recording()
        bench.recorder.talk(for: 2)
        bench.recorder.report(.interrupted)
        check.expect(bench.session.phase == .paused, "an interruption left the phase at \(bench.session.phase)")
        check.expect(!bench.recorder.isRecording, "the recorder went on recording through an interruption")
        check.expect(bench.session.notice == .interrupted, "the pause did not say why: \(String(describing: bench.session.notice))")
        bench.recorder.report(.stopped)
        check.expect(bench.session.notice == .interrupted, "a second report changed the reason")
        bench.recorder.resumeError = .busy
        bench.session.resume()
        check.expect(bench.session.phase == .paused && bench.session.notice == .stillBusy, "Go On during the call did not wait")
        bench.recorder.resumeError = nil
        bench.session.resume()
        check.expect(bench.session.phase == .recording && bench.session.seconds == 2, "Go On did not go on, or lost what was recorded")
        bench.recorder.report(.inputLost)
        check.expect(bench.session.phase == .paused && bench.session.notice == .inputLost, "lost headphones did not pause and say so")
        return check.found
    }

    /// Words that come after Done belong to the recording they were said in, also when another has begun by then.
    static func wordsThatArriveAfterDoneAreKeptWithTheirOwnRecording() async -> [String] {
        var check = Problems()
        let bench = VoiceBench()
        bench.speech.availability = .needsDownload
        await bench.recording()
        bench.recorder.talk(for: 3)
        await bench.session.done()
        let first = bench.store.takes[0]
        check.expect(bench.session.phase == .done, "Done waited for the words: \(bench.session.phase)")
        check.expect(bench.session.writing == [first.id], "it did not say the words are being written")
        // A second recording begins before the first one's words are ready.
        bench.session.screenClosedAfterDone()
        await bench.session.record(on: bench.entry)
        check.expect(bench.session.phase == .recording && bench.store.takes.count == 2, "the second recording did not begin")
        bench.speech.model.open()
        bench.speech.transcribing.open()
        await bench.settle()
        check.expect(bench.store.words[first.id]?.text == "words that came later", "the late words did not reach their recording")
        check.expect(bench.store.words[bench.store.takes[1].id] == nil, "the late words were saved to the recording that was still going")
        return check.found
    }

    /// A refused microphone, and a device with none, leave the app working and the person a way back.
    static func aNoToTheMicrophoneLeavesAWorkingApp() async -> [String] {
        var check = Problems()
        let bench = VoiceBench()
        bench.microphone.answer = false
        await bench.recording()
        check.expect(bench.session.phase == .denied, "a refusal left the phase at \(bench.session.phase)")
        check.expect(bench.recorder.started == 0 && bench.store.takes.isEmpty, "something was made without the microphone")
        // The person is sent to Settings, allows it, and comes back.
        bench.microphone.access = .allowed
        bench.session.appCameBack()
        check.expect(bench.session.phase == .ready, "coming back from Settings did not make Record ready")
        await bench.recording()
        check.expect(bench.session.phase == .recording, "Record did not work after the person allowed it")
        let none = VoiceBench(.allowed)
        none.recorder.startError = .noInput
        await none.recording()
        check.expect(none.session.phase == .unavailable, "no microphone left the phase at \(none.session.phase)")
        check.expect(none.store.discarded == none.store.takes.map(\.id), "an empty recording was left on the result")
        return check.found
    }

    /// A full device ends the recording and keeps what was recorded, with the words so far.
    static func aFullDeviceKeepsWhatWasRecorded() async -> [String] {
        var check = Problems()
        let bench = VoiceBench(.allowed)
        await bench.recording()
        bench.recorder.talk(for: 4)
        bench.speech.live.say("before it was full", final: true)
        bench.recorder.report(.outOfSpace)
        await bench.settle()
        check.expect(bench.session.phase == .failed, "a full device left the phase at \(bench.session.phase)")
        check.expect(bench.session.failure == .outOfSpace, "it did not say the device is full")
        check.expect(bench.recorder.finished == 1, "the file was not closed")
        check.expect(bench.store.discarded.isEmpty, "what was recorded was thrown away")
        check.expect(bench.store.words[bench.store.takes[0].id]?.text == "before it was full", "the words so far were not kept")
        return check.found
    }

    /// Erase Everything stops a recording that is going, so the microphone is not left on and nothing is written after it.
    static func eraseEverythingStopsTheRecording() async -> [String] {
        var check = Problems()
        let bench = VoiceBench()
        await bench.recording()
        bench.recorder.talk(for: 2)
        bench.session.erase()
        check.expect(bench.session.phase == .ready && !bench.recorder.isRecording, "Erase Everything left it \(bench.session.phase)")
        check.expect(bench.session.seconds == 0 && bench.session.transcript.isEmpty, "the recording's time or words stayed")
        check.expect(bench.store.words.isEmpty, "words were saved after everything was erased")
        return check.found
    }
}
#endif
