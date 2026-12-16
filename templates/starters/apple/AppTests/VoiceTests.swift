#if MODULE_VOICE
import AVFAudio
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// Each check is for a break that would lose a person's recording or words, leave the microphone on, or lock them out of
/// recording, and that the compiler would not catch. The session's rules run against a scripted microphone and scripted
/// speech models in `VoiceScripts.swift`. The others use a real file and a real shelf.
@Suite(.needsAnUnlockedScreen)
struct VoiceTests {
    private let storage: Storage
    private let shelf: AttachmentShelf
    private let task: FirstTask
    private var latest: Entry { task.entries[0] }

    init() {
        storage = Storage(support: .temporaryDirectory.appending(path: "voice-\(UUID().uuidString)"), suite: "voice-\(UUID().uuidString)")
        shelf = AttachmentShelf(storage: storage)
        task = FirstTask(sampleEntries: [Entry(title: "One"), Entry(title: "Two")])
        shelf.follow(task)
    }

    /// Runs one scenario of the scripted session and reports what it found.
    private func scenario(_ name: String) async throws {
        let found = try #require(VoiceScenarios.all.first { $0.name == name })
        let problems = await found.run()
        #expect(problems.isEmpty, "\(problems.joined(separator: "; "))")
    }

    @Test func aRecordingNeverWaitsForItsWordsAndEndsWhole() async throws {
        try await scenario("aRecordingNeverWaitsForItsWordsAndEndsWhole")
    }

    @Test func anInterruptionPausesAndSaysWhy() async throws {
        try await scenario("anInterruptionPausesAndSaysWhy")
    }

    @Test func wordsThatArriveAfterDoneAreKeptWithTheirOwnRecording() async throws {
        try await scenario("wordsThatArriveAfterDoneAreKeptWithTheirOwnRecording")
    }

    @Test func aNoToTheMicrophoneLeavesAWorkingApp() async throws {
        try await scenario("aNoToTheMicrophoneLeavesAWorkingApp")
    }

    @Test func aFullDeviceKeepsWhatWasRecorded() async throws {
        try await scenario("aFullDeviceKeepsWhatWasRecorded")
    }

    @Test func eraseEverythingStopsTheRecording() async throws {
        try await scenario("eraseEverythingStopsTheRecording")
    }

    /// A recording the app was killed in the middle of: the file copied while the writer still has it open, and never closed.
    /// 16-bit PCM at the microphone's rate in a CAF, as `EngineRecorder` writes it. An m4a copied the same way did not open.
    @Test func aRecordingThatWasCutShortOpensWithEverythingThatWasWritten() throws {
        let folder = URL.temporaryDirectory.appending(path: "voice-kill-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "take.caf")
        // The shelf makes the attachment with an empty file before the recorder has opened it.
        try Data().write(to: file)
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false))
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        let writer = try AVAudioFile(forWriting: file, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)

        var written: AVAudioFramePosition = 0
        for chunk in 0..<30 {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
            buffer.frameLength = 4_800
            for frame in 0..<4_800 { buffer.floatChannelData?[0][frame] = Float(sin(Double(chunk * 4_800 + frame) * 0.05)) * 0.3 }
            try writer.write(from: buffer)
            written += 4_800
        }

        // The app is killed here: whatever is on the disk is all there is.
        let cut = folder.appending(path: "cut.caf")
        try FileManager.default.copyItem(at: file, to: cut)
        let opened = try AVAudioFile(forReading: cut)

        #expect(opened.length == written, "the cut file held \(opened.length) of \(written) frames")
        withExtendedLifetime(writer) {}
    }

    /// Headphones that were connected during a pause hear at a rate and with channels of their own. The file was opened with
    /// another, and AVAudioFile ends the app when it is given a buffer of a format that is not its own.
    @Test func aRecordingGoesOnWhenOtherHeadphonesHearAtAnotherRate() throws {
        let file = URL.temporaryDirectory.appending(path: "voice-rate-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: file) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16]
        let target = try AVAudioFile(forWriting: file, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let tap = AudioTap(file: target, sink: nil, sampleRate: 48_000) { _ in }

        for (rate, channels) in [(48_000.0, AVAudioChannelCount(1)), (24_000.0, 1), (44_100.0, 2)] {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
            for _ in 0..<10 {
                let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate / 10)))
                buffer.frameLength = buffer.frameCapacity
                tap.write(buffer)
            }
        }

        #expect(abs(tap.seconds - 3) < 0.1, "three seconds were heard, and the file holds \(tap.seconds)")
        tap.close()
    }

    /// The words go beside their own recording, nothing the shelf keeps for the attachment can be written over, and the
    /// export carries the words.
    @Test func wordsAreKeptBesideTheirOwnRecordingAndNeverOverItsFiles() async throws {
        let store = ShelfVoiceStore(shelf: shelf)
        let first = try await store.begin(on: latest.id)
        let second = try await store.begin(on: latest.id)
        var spoken = VoiceTranscript()
        spoken.append(.init(text: "Remember the keys.", start: 0, end: 2))

        try store.keepWords(spoken, for: first)

        let folders = Dictionary(uniqueKeysWithValues: shelf.attachments(of: latest.id).map { ($0.id, $0) })
        let one = try #require(folders[first.id])
        let two = try #require(folders[second.id])
        #expect(VoiceTranscript.read(in: one.folder) == spoken)
        #expect(VoiceTranscript.read(in: two.folder) == nil, "the other recording has no words")
        for name in ["", "a/b", "info.json", "preview.png", one.info.name] {
            #expect(throws: (any Error).self, "\(name) belongs to the shelf") { try shelf.write(Data(), named: name, beside: one) }
        }
        store.discard(second)
        #expect(throws: (any Error).self, "a recording that is gone gets no words") { try store.keepWords(spoken, for: second) }

        _ = EntryStore(file: storage.url(Store.results.file!)).save(task.entries)
        let json = try ExportFile(storage: storage).data()
        let zip = try await ExportArchive.make(name: "Try Data", data: json, storage: storage)
        let read = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        let listed = try #require(read["attachments"] as? [[String: Any]])
        #expect(listed.first?["beside"] as? [String] == [ExportArchive.path(of: one, file: "transcript.txt")])
        let bytes = try Data(contentsOf: zip)
        #expect(bytes.range(of: Data("transcript.txt".utf8)) != nil, "the words are in the zip")
    }
}
#endif
