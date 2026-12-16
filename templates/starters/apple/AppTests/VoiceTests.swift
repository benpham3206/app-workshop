#if MODULE_VOICE
import AVFAudio
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// What would lose a person's recording or leave the microphone on, and what the compiler would not catch.
@Suite(.needsAnUnlockedScreen)
struct VoiceTests {
    /// The session's rules against a scripted microphone and scripted speech models, in `VoiceScripts.swift`.
    @Test func aRecordingIsKeptThroughACallAFullDeviceAndLateWordsAndStopsForEraseEverything() async {
        for scenario in VoiceScenarios.all {
            let problems = await scenario.run()
            #expect(problems.isEmpty, "\(scenario.name): \(problems.joined(separator: "; "))")
        }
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
}
#endif
