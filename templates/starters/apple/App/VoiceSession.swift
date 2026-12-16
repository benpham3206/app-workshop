#if MODULE_VOICE
import AVFAudio
import Foundation
import Observation

// This file is the rules of a voice note, and nothing that touches a device: the microphone, the speech models, and the
// disk are behind the four protocols below. `VoiceDevice.swift`, `VoiceSpeech.swift`, and `VoiceStore` in `VoiceViews.swift`
// hold the real ones, and `AppTests/VoiceScripts.swift` the scripted ones that the tests use. Keep SwiftUI, `Entry`, and
// `AttachmentShelf` out of it, so that `tests/voice` can compile it alone with a Swift compiler.

/// Where one recording lives: the attachment made for it when Record began, and the file the recorder writes into.
nonisolated struct VoiceTake: Hashable, Sendable {
    /// The attachment's id.
    let id: UUID
    let entry: UUID
    let file: URL
}

nonisolated enum MicrophoneAccess: Equatable, Sendable {
    case notAsked, allowed, refused
}

/// The person's answer to the system's question about the microphone.
protocol MicrophonePermission: AnyObject {
    var access: MicrophoneAccess { get }
    /// Asks the system, which shows its question once. True when the person allows it.
    func ask() async -> Bool
}

/// Why a recording could not start or go on.
nonisolated enum VoiceFailure: Error, Equatable, Sendable {
    /// This device has no microphone to record with.
    case noInput
    case outOfSpace
    /// A call or another app has the microphone.
    case busy
    case other
}

/// Why a recording paused when the person did not ask for it.
nonisolated enum VoiceNotice: Equatable, Sendable {
    /// A call, Siri, an alarm, or another app's sound took the microphone.
    case interrupted
    /// The headphones or the microphone being used went away.
    case inputLost
    /// The app left the screen, and the app does not have the audio background mode.
    case leftTheApp
    /// The system stopped the microphone.
    case stopped
    /// The person chose Go On, and the microphone was still not free.
    case stillBusy
}

/// What a recorder reports. It reports on the main actor.
nonisolated enum VoiceDeviceEvent: Equatable, Sendable {
    /// How loud it is now, 0 to 1, and how long the recording is, counted from the frames written.
    case meter(level: Double, seconds: TimeInterval)
    case interrupted
    case inputLost
    /// The system stopped the engine for a reason it did not give.
    case stopped
    /// A write failed because the device is full.
    case outOfSpace
}

/// Takes the audio as it is recorded, on the audio thread. It copies what it needs and returns at once.
nonisolated protocol VoiceAudioSink: AnyObject, Sendable {
    func receive(_ buffer: AVAudioPCMBuffer)
}

/// Records into a file that stays whole if the app is killed. The recorder opens the file once and keeps it open across
/// pauses, since a file that is closed while the device is locked cannot be opened again.
protocol VoiceRecorder: AnyObject {
    var onEvent: ((VoiceDeviceEvent) -> Void)? { get set }
    /// Opens `file` and starts the microphone. Throws a `VoiceFailure`.
    func start(writingTo file: URL, audio: (any VoiceAudioSink)?) throws
    func pause()
    /// Takes the microphone again. Throws `VoiceFailure.busy` when a call or another app still has it.
    func resume() throws
    /// Stops, closes the file, and gives the seconds that were recorded.
    func finish() -> TimeInterval
}

nonisolated enum WordsAvailability: Equatable, Sendable {
    /// The language's model is on the device.
    case ready
    /// The language is supported, and its model has to be fetched.
    case needsDownload
    /// This device has no model for the language, or none for any.
    case unsupported
}

nonisolated struct WordsUpdate: Equatable, Sendable {
    var phrase: VoiceTranscript.Phrase
    /// False while the device is still making up its mind about the phrase.
    var isFinal: Bool
}

/// Words made while the recording goes on.
protocol VoiceLiveWords: AnyObject {
    var sink: any VoiceAudioSink { get }
    var updates: AsyncStream<WordsUpdate> { get }
    /// Ends the audio, waits for the last words, and ends `updates`.
    func finish() async
}

/// Makes words from speech on the device. Nothing goes to a server: the system may fetch a language's model.
protocol VoiceTranscribing: AnyObject {
    func availability(for locale: Locale) async -> WordsAvailability
    /// Fetches the language's model. `progress` runs from 0 to 1.
    func install(for locale: Locale, progress: @escaping (Double) -> Void) async throws
    func startLive(for locale: Locale) async throws -> any VoiceLiveWords
    /// The words of a whole file, for a recording whose words were not made as it went.
    func transcribe(file: URL, for locale: Locale) async throws -> VoiceTranscript
}

/// Where the recordings and their words are kept. The real one is an `AttachmentShelf`.
protocol VoiceStore: AnyObject {
    /// Puts a whole, empty recording on the result and gives the file to write into. From then on a recording that is cut
    /// short is already the person's.
    func begin(on entry: UUID) async throws -> VoiceTake
    /// Saves the words beside the recording. Throws when the recording is gone or the device is full.
    func keepWords(_ transcript: VoiceTranscript, for take: VoiceTake) throws
    /// Takes away a recording nobody spoke into.
    func discard(_ take: VoiceTake)
}

/// What the person is told about the words.
nonisolated enum VoiceWordsState: Equatable, Sendable {
    case unknown
    /// The device has no model for this language. Nothing promises words.
    case unsupported
    /// The model is being fetched. The recording works, and the words come later.
    case downloading(Double)
    /// The words come as they are said.
    case live
    /// The words will be written after Done.
    case later
}

/// One voice note at a time, for the whole app: its phase, its time, its level, and its words.
///
/// `phase` changes only through `VoicePhase.next`, and `docs/ux/STATES.md` draws the chart. The session lives beside the
/// attachment shelf, not in the screen, so a recording goes on when the screen is pulled down, and the app can say so.
@Observable
final class VoiceSession {
    private(set) var phase = VoicePhase.ready
    private(set) var entry: UUID?
    private(set) var seconds: TimeInterval = 0
    private(set) var level = 0.0
    private(set) var notice: VoiceNotice?
    private(set) var failure: VoiceFailure?
    private(set) var words = VoiceWordsState.unknown
    /// The phrases the device is sure of, and the one it is still making up its mind about.
    private(set) var transcript = VoiceTranscript()
    private(set) var spoken = ""
    /// Recordings whose words are still being written, so that a player can say so.
    private(set) var writing: Set<UUID> = []
    /// How many screens show the recorder now. With none, the app shows a bar instead.
    private(set) var screens = 0

    /// What is still being heard, ready to follow `transcript.text` on the screen.
    var pendingWords: String { transcript.isEmpty || spoken.isEmpty ? spoken : " " + spoken }

    /// The recording in progress, so the open screen of that recording is the recorder and not the player.
    var recordingID: UUID? { isActive ? take?.id : nil }

    var isActive: Bool {
        switch phase {
        case .starting, .recording, .paused, .finishing: true
        case .ready, .done, .denied, .unavailable, .failed: false
        }
    }

    @ObservationIgnored private let recorder: any VoiceRecorder
    @ObservationIgnored private let speech: any VoiceTranscribing
    @ObservationIgnored private let microphone: any MicrophonePermission
    @ObservationIgnored private let store: any VoiceStore
    @ObservationIgnored private let locale: Locale
    @ObservationIgnored private let keepsGoingInBackground: Bool
    @ObservationIgnored private var take: VoiceTake?
    @ObservationIgnored private var live: (any VoiceLiveWords)?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var installing: Task<Bool, Never>?

    /// - Parameter keepsGoingInBackground: Whether the app may record while it is not on screen, which on iOS needs `audio`
    ///   under `UIBackgroundModes`. Without it the app pauses when it leaves the screen.
    init(
        recorder: any VoiceRecorder, speech: any VoiceTranscribing, microphone: any MicrophonePermission,
        store: any VoiceStore, locale: Locale = .current, keepsGoingInBackground: Bool
    ) {
        self.recorder = recorder
        self.speech = speech
        self.microphone = microphone
        self.store = store
        self.locale = locale
        self.keepsGoingInBackground = keepsGoingInBackground
        recorder.onEvent = { [weak self] event in self?.handle(event) }
    }

    @discardableResult
    private func send(_ event: VoiceEvent) -> Bool {
        guard let next = phase.next(event) else { return false }
        phase = next
        return true
    }

    // MARK: Record

    /// The Record button. It asks for the microphone the first time, makes the recording, and starts.
    func record(on entry: UUID) async {
        guard send(.recordTapped) else { return }
        reset(for: entry)
        switch microphone.access {
        case .refused:
            send(.refused)
            return
        case .notAsked:
            guard await microphone.ask() else {
                send(.refused)
                return
            }
        case .allowed:
            break
        }
        // Erase Everything can come while the system asks.
        guard phase == .starting else { return }
        let made: VoiceTake
        do {
            made = try await store.begin(on: entry)
        } catch {
            failed(Self.failure(of: error))
            return
        }
        guard phase == .starting else {
            store.discard(made)
            return
        }
        let liveWords = await prepareWords()
        guard phase == .starting else {
            store.discard(made)
            await liveWords?.finish()
            return
        }
        do {
            try recorder.start(writingTo: made.file, audio: liveWords?.sink)
        } catch {
            store.discard(made)
            await liveWords?.finish()
            let reason = Self.failure(of: error)
            if reason == .noInput { send(.noMicrophone) } else { failed(reason) }
            return
        }
        take = made
        if let liveWords { follow(liveWords) }
        send(.started)
    }

    private func reset(for entry: UUID) {
        self.entry = entry
        seconds = 0
        level = 0
        notice = nil
        failure = nil
        words = .unknown
        transcript = VoiceTranscript()
        spoken = ""
        take = nil
    }

    private func failed(_ reason: VoiceFailure) {
        failure = reason
        send(.couldNotStart)
    }

    private static func failure(of error: any Error) -> VoiceFailure {
        if let known = error as? VoiceFailure { return known }
        if let cocoa = error as? CocoaError, cocoa.code == .fileWriteOutOfSpace { return .outOfSpace }
        return .other
    }

    /// Decides how the words will be made, before the microphone starts.
    private func prepareWords() async -> (any VoiceLiveWords)? {
        switch await speech.availability(for: locale) {
        case .unsupported:
            words = .unsupported
        case .needsDownload:
            // The recording does not wait for the model. Its words are made from the file when it is there.
            words = .downloading(0)
            installing = Task { [weak self, speech, locale] in
                do {
                    try await speech.install(for: locale) { done in
                        Task { @MainActor in self?.downloaded(done) }
                    }
                    return true
                } catch {
                    return false
                }
            }
        case .ready:
            do {
                let started = try await speech.startLive(for: locale)
                words = .live
                return started
            } catch {
                words = .later
            }
        }
        return nil
    }

    private func downloaded(_ done: Double) {
        guard case .downloading = words else { return }
        words = .downloading(done)
    }

    /// Takes the words as the device makes them.
    private func follow(_ liveWords: any VoiceLiveWords) {
        live = liveWords
        listening = Task { [weak self] in
            for await update in liveWords.updates {
                self?.heard(update)
            }
        }
    }

    private func heard(_ update: WordsUpdate) {
        if update.isFinal {
            transcript.append(update.phrase)
            spoken = ""
        } else {
            spoken = update.phrase.text
        }
    }

    // MARK: Pause, go on, done

    /// The person's Pause.
    func pause() {
        guard phase == .recording else { return }
        recorder.pause()
        notice = nil
        send(.paused)
    }

    /// A pause the person did not ask for. The line that says why stays until they go on.
    private func pause(because reason: VoiceNotice) {
        guard phase == .recording else { return }
        recorder.pause()
        notice = reason
        send(.paused)
    }

    /// Go On. The microphone may still be busy, and then the recording stays paused and says so.
    func resume() {
        guard phase == .paused else { return }
        do {
            try recorder.resume()
        } catch {
            notice = .stillBusy
            return
        }
        notice = nil
        send(.resumed)
    }

    /// Done: closes the recording and keeps it with its words.
    func done() async {
        guard let take, send(.doneTapped) else { return }
        let length = recorder.finish()
        let heard = await endWords()
        guard length > 0 else {
            // Nobody spoke, so there is nothing to keep.
            store.discard(take)
            self.take = nil
            send(.nothingHeard)
            return
        }
        self.take = nil
        seconds = length
        do {
            try keepWords(heard, of: take)
        } catch {
            failure = .outOfSpace
            send(.couldNotKeep)
            return
        }
        send(.kept)
    }

    /// The words of the take that just ended, or nil when they are made later.
    private func endWords() async -> VoiceTranscript? {
        defer {
            live = nil
            listening = nil
        }
        guard let live else { return nil }
        await live.finish()
        await listening?.value
        return transcript
    }

    /// Saves the words now, or sets up their writing for when the model is there.
    private func keepWords(_ heard: VoiceTranscript?, of take: VoiceTake) throws {
        if let heard {
            try store.keepWords(heard, for: take)
        } else if words != .unsupported {
            catchUp(take, after: installing)
        }
        installing = nil
    }

    /// Writes the words of a recording from its file, when the model is there. It belongs to the recording it was made for,
    /// also when another recording has begun by then.
    private func catchUp(_ take: VoiceTake, after install: Task<Bool, Never>?) {
        writing.insert(take.id)
        Task { [self, speech, store, locale] in
            let installed = await install?.value ?? true
            if installed, let found = try? await speech.transcribe(file: take.file, for: locale) {
                try? store.keepWords(found, for: take)
            }
            self.writing.remove(take.id)
        }
    }

    /// For a recording that has no words, such as one that was cut off, or made while its language had no model: writes
    /// them from the file now.
    func writeWords(of take: VoiceTake) {
        guard !writing.contains(take.id) else { return }
        catchUp(take, after: nil)
    }

    // MARK: The app and the device

    /// The app went to the background. Without the audio background mode the system would stop the microphone, so the app
    /// pauses it first and says so.
    func appLeftTheScreen() {
        guard !keepsGoingInBackground else { return }
        pause(because: .leftTheApp)
    }

    /// The app is on screen again. A person who allowed the microphone in Settings finds the Record button ready.
    func appCameBack() {
        guard phase == .denied, microphone.access == .allowed else { return }
        send(.allowedInSettings)
    }

    /// The screen that shows the recorder closed after Done. The next Record starts fresh.
    func screenClosedAfterDone() {
        send(.recordAnother)
    }

    func screenAppeared() { screens += 1 }
    func screenDisappeared() { screens = max(0, screens - 1) }

    /// Erase Everything: stops without keeping. The folder is deleted by the erase, so nothing here deletes.
    func erase() {
        guard send(.erased) else { return }
        if take != nil { _ = recorder.finish() }
        take = nil
        installing?.cancel()
        installing = nil
        listening?.cancel()
        listening = nil
        let ending = live
        live = nil
        if let ending { Task { await ending.finish() } }
        writing = []
        seconds = 0
        level = 0
        notice = nil
        failure = nil
        words = .unknown
        transcript = VoiceTranscript()
        spoken = ""
    }

    private func handle(_ event: VoiceDeviceEvent) {
        switch event {
        case .meter(let heard, let length):
            guard phase == .recording else { return }
            level = heard
            seconds = length
        case .interrupted:
            pause(because: .interrupted)
        case .inputLost:
            pause(because: .inputLost)
        case .stopped:
            pause(because: .stopped)
        case .outOfSpace:
            guard phase == .recording, let take else { return }
            // What was written stays on the result. The words that came are kept if there is room for them.
            self.take = nil
            failure = .outOfSpace
            seconds = recorder.finish()
            send(.ranOutOfSpace)
            Task { [self] in
                let heard = await endWords()
                if let heard { try? store.keepWords(heard, for: take) }
            }
        }
    }
}
#endif
