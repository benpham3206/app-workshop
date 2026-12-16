import Foundation

#if canImport(AVFoundation)
import AVFoundation
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let microphonePurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let microphone = Sensor(
        id: "microphone",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: microphonePurpose,
        note: "Shows how loud it is, and nothing else. Sound is never recorded or kept. The level is relative to the loudest sound the microphone can take, so it is not a measure of sound pressure.",
        live: SensorLive(makeReader: { SensorReader(MicrophoneSource()) })
    ) {
        #if os(watchOS)
        true
        #else
        AVCaptureDevice.default(for: .audio) != nil
        #endif
    }
}

struct MicrophoneValue: Equatable, Sendable {
    /// Decibels relative to full scale, from `SoundLevel.floor` up to 0.
    var decibels: Double
}

/// The loudness of the sound around the device, and nothing of the sound itself.
///
/// This reads the microphone through an audio engine and takes the root mean square of each buffer. It then drops
/// the buffer. It keeps no sample, opens no file, and sends no audio anywhere. `test_sensors_core.py` fails if this
/// file names a type that writes audio. The system still shows its orange microphone indicator while the engine runs.
///
/// Rate: one reading for every 0.2 seconds of sound, five a second. The tap's buffer size is 0.2 seconds of frames, and
/// the header allows 100 to 400 ms (AVAudioNode.h, read 2026-12-15). A level that moves faster than five times a second
/// cannot be read, and a smaller buffer wakes the processor more often. The audio engine runs only while the stream
/// does.
///
/// The tap call is `installTap(onBus:bufferSize:format:block:)`. The header deprecates it in 27.0 for a version that
/// takes an error pointer, but marks that one refined for Swift and the SDK ships no Swift spelling for it (AVAudioNode.h
/// and the AVFAudio Swift interface, read 2026-12-15). The old call stays until one exists. The floor is iOS 26, so no
/// deprecation warning shows.
///
/// Battery and heat: the microphone and the engine run without a pause while the reading does. No header gives their
/// cost, so how much they take is not confirmed. Nothing slows them for Low Power Mode, so they stop when the row
/// leaves the screen or the app leaves the foreground, and a product that listens for long needs a stop of its own.
///
/// Permission: the microphone, asked when the switch goes on. `AVAudioApplication` (iOS 17, macOS 14, watchOS 10) holds
/// the answer on every platform. `AVCaptureDevice` is the only place that reports a restriction, so it is read first
/// where it exists.
struct MicrophoneSource: SensorSource {
    /// Seconds of sound for each reading.
    static let window = 0.2

    #if canImport(AVFoundation)
    func access() -> SensorAccess {
        #if !os(watchOS)
        guard AVCaptureDevice.default(for: .audio) != nil else { return .notAvailable }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .restricted { return .restricted }
        #endif
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined: return .notAsked
        case .denied: return .denied
        case .granted: return .allowed
        @unknown default: return .notAsked
        }
    }

    func requestAccess() async -> SensorAccess {
        (await AVAudioApplication.requestRecordPermission()) ? .allowed : .denied
    }

    func events() -> AsyncStream<SensorEvent<MicrophoneValue>> {
        AsyncStream { continuation in
            let engine = AVAudioEngine()
            nonisolated(unsafe) var observers: [any NSObjectProtocol] = []
            do {
                #if os(iOS) || os(watchOS)
                // Measurement mode turns off the processing that evens out loudness, which is the thing being read.
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.record, mode: .measurement)
                try session.setActive(true)
                #endif
                let input = engine.inputNode
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0 else {
                    Self.release(engine)
                    continuation.finish()
                    return
                }
                // Runs on the audio thread, so it holds nothing but the stream and a function that keeps no state.
                let tap: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { buffer, _ in
                    guard let channel = buffer.floatChannelData?[0] else { return }
                    let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
                    let level = SoundLevel.decibels(rootMeanSquare: SoundLevel.rootMeanSquare(samples))
                    continuation.yield(.reading(Reading(MicrophoneValue(decibels: level))))
                }
                let frames = AVAudioFrameCount(format.sampleRate * Self.window)
                input.installTap(onBus: 0, bufferSize: frames, format: format, block: tap)
                try engine.start()
                // Another app taking the microphone, a call, or a route change ends the reading. The row says so.
                var names: [Notification.Name] = [.AVAudioEngineConfigurationChange]
                #if os(iOS) || os(watchOS)
                names.append(AVAudioSession.interruptionNotification)
                #endif
                observers = names.map { name in
                    NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in continuation.finish() }
                }
            } catch {
                Self.release(engine)
                continuation.finish()
                return
            }
            continuation.onTermination = { _ in
                for observer in observers { NotificationCenter.default.removeObserver(observer) }
                Self.release(engine)
            }
        }
    }

    /// Stops the engine and gives the microphone back. It is safe to call twice.
    private nonisolated static func release(_ engine: AVAudioEngine) {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        #if os(iOS) || os(watchOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
    #else
    func access() -> SensorAccess { .notAvailable }
    func requestAccess() async -> SensorAccess { .notAvailable }
    func events() -> AsyncStream<SensorEvent<MicrophoneValue>> { AsyncStream { $0.finish() } }
    #endif

    func describe(_ value: MicrophoneValue, in locale: Locale) -> SensorText {
        SensorText(words: Self.words(for: value.decibels), numbers: SensorFormat.decibels(value.decibels, in: locale))
    }

    /// Rough bands of a level that is not calibrated. Each device's microphone has its own gain, so these are a guide
    /// for the eye, and a product that needs real sound pressure has to calibrate.
    static func words(for decibels: Double) -> String {
        switch decibels {
        case (-25)...: String(localized: "Loud")
        case (-45)...: String(localized: "Moderate")
        case (-65)...: String(localized: "Quiet")
        default: String(localized: "Silent")
        }
    }
}
