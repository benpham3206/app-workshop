#if MODULE_VOICE
import AVFAudio
import CoreMedia
import Foundation
import Speech
import os

// Words from speech, made on the device with `SpeechTranscriber` and `SpeechAnalyzer`. The rules that decide when to use them
// are in `VoiceSession.swift`. Nothing here has been run on a device by the workshop's checks.

/// The system's on-device speech models. The system may fetch a language's model from Apple the first time; the audio and
/// the words never leave the device. Apple's pages name no permission for these types besides the microphone's.
final class DeviceSpeech: VoiceTranscribing {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "voice")

    func availability(for locale: Locale) async -> WordsAvailability {
        guard SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            return .unsupported
        }
        let installed = await SpeechTranscriber.installedLocales
        return installed.contains { $0.identifier(.bcp47) == supported.identifier(.bcp47) } ? .ready : .needsDownload
    }

    func install(for locale: Locale, progress: @escaping (Double) -> Void) async throws {
        let transcriber = try await Self.transcriber(for: locale, live: false)
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else { return }
        // The request reports its progress through `Progress`, which this reads a few times a second.
        let watching = Task {
            while !Task.isCancelled {
                progress(request.progress.fractionCompleted)
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        defer { watching.cancel() }
        try await request.downloadAndInstall()
    }

    func startLive(for locale: Locale) async throws -> any VoiceLiveWords {
        let transcriber = try await Self.transcriber(for: locale, live: true)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw VoiceFailure.other
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (input, builder) = AsyncStream<AnalyzerInput>.makeStream()
        let words = LiveSpeech(transcriber: transcriber, analyzer: analyzer, sink: AnalyzerSink(format: format, builder: builder))
        try await analyzer.start(inputSequence: input)
        return words
    }

    func transcribe(file: URL, for locale: Locale) async throws -> VoiceTranscript {
        let transcriber = try await Self.transcriber(for: locale, live: false)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let audio = try AVAudioFile(forReading: file)
        let collecting = Task {
            var found = VoiceTranscript()
            for try await result in transcriber.results { found.append(Self.phrase(of: result)) }
            return found
        }
        do {
            if let last = try await analyzer.analyzeSequence(from: audio) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            collecting.cancel()
            Self.log.error("Write words from a file failed. \(error.localizedDescription, privacy: .private)")
            throw error
        }
        return try await collecting.value
    }

    /// A transcriber for the supported language that is nearest to `locale`. The person is not asked, since the words follow
    /// the language the device is set to.
    fileprivate static func transcriber(for locale: Locale, live: Bool) async throws -> SpeechTranscriber {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { throw VoiceFailure.other }
        return SpeechTranscriber(
            locale: supported, transcriptionOptions: [], reportingOptions: live ? [.volatileResults] : [], attributeOptions: [])
    }

    fileprivate static func phrase(of result: SpeechTranscriber.Result) -> VoiceTranscript.Phrase {
        let range = result.range
        let hasTimes = range.start.isNumeric && range.end.isNumeric
        return VoiceTranscript.Phrase(
            text: String(result.text.characters), start: hasTimes ? range.start.seconds : nil,
            end: hasTimes ? range.end.seconds : nil)
    }
}

/// The words of one recording as it goes on.
final class LiveSpeech: VoiceLiveWords {
    let sink: any VoiceAudioSink
    let updates: AsyncStream<WordsUpdate>
    private let continuation: AsyncStream<WordsUpdate>.Continuation
    private let analyzer: SpeechAnalyzer
    private let analyzerSink: AnalyzerSink
    private var reading: Task<Void, Never>?

    fileprivate init(transcriber: SpeechTranscriber, analyzer: SpeechAnalyzer, sink: AnalyzerSink) {
        self.analyzer = analyzer
        self.sink = sink
        analyzerSink = sink
        (updates, continuation) = AsyncStream.makeStream(of: WordsUpdate.self)
        let continuation = continuation
        reading = Task {
            do {
                for try await result in transcriber.results {
                    continuation.yield(WordsUpdate(phrase: DeviceSpeech.phrase(of: result), isFinal: result.isFinal))
                }
            } catch {
                // The words stop here. The recording does not depend on them.
            }
            continuation.finish()
        }
    }

    func finish() async {
        analyzerSink.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await reading?.value
    }
}

/// Converts what the microphone hears to the format the analyzer wants, and hands it over. It runs on the engine's thread.
nonisolated final class AnalyzerSink: VoiceAudioSink, @unchecked Sendable {
    private let lock = NSLock()
    private let format: AVAudioFormat
    private let builder: AsyncStream<AnalyzerInput>.Continuation
    private var converter: AVAudioConverter?

    init(format: AVAudioFormat, builder: AsyncStream<AnalyzerInput>.Continuation) {
        self.format = format
        self.builder = builder
    }

    func receive(_ buffer: AVAudioPCMBuffer) {
        guard let converted = convert(buffer) else { return }
        builder.yield(AnalyzerInput(buffer: converted))
    }

    func finish() {
        builder.finish()
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        lock.lock()
        defer { lock.unlock() }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            // The first samples lose a little quality so that the times do not drift from the audio.
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up))
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var offered = false
        var failure: NSError?
        let status = converter.convert(to: output, error: &failure) { _, state in
            // The block can be called again, and it has one buffer to give.
            defer { offered = true }
            state.pointee = offered ? .noDataNow : .haveData
            return offered ? nil : buffer
        }
        return status == .error ? nil : output
    }
}
#endif
