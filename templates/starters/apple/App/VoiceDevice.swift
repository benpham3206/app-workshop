#if MODULE_VOICE
import AVFAudio
import Foundation
import os

// The microphone, the file, and the audio session: the part of a voice note that only a device can run. The rules are in
// `VoiceSession.swift`, which this file answers to through `VoiceRecorder` and `MicrophonePermission`. Nothing here has been
// run on a device by the workshop's checks. `modules/voice/README.md` lists what that leaves open.

/// What the system says about the microphone, and the one question it asks.
final class SystemMicrophone: MicrophonePermission {
    var access: MicrophoneAccess {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .allowed
        case .denied: .refused
        case .undetermined: .notAsked
        @unknown default: .notAsked
        }
    }

    func ask() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }
}

/// Whether this app may record while it is not on screen: always on a Mac, and on iOS only with `audio` under
/// `UIBackgroundModes`. The contract lists the key. Reading it here means the app does what the project declares.
func appRecordsInTheBackground(_ bundle: Bundle = .main) -> Bool {
    #if os(macOS)
    true
    #else
    (bundle.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])?.contains("audio") ?? false
    #endif
}

/// Writes what the tap hears, on the thread the engine calls it on. It is not main-actor code, so nothing in it touches the
/// session or a view: it reports through `report`, which hops to the main actor.
///
/// The file is a CAF of 16-bit samples. A CAF's data chunk can run to the end of the file, so a recording that was cut off
/// by a crash or a kill opens with every sample that was written. An m4a puts its index at the end, and a cut one does not
/// open. `VoiceTests` shows both on the Mac.
nonisolated final class AudioTap: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var sink: (any VoiceAudioSink)?
    /// Other headphones can hear at another rate than the file was opened with, and a file takes only its own.
    private let converter: AudioConverter
    private var isPaused = false
    private var frames: AVAudioFramePosition = 0
    private var sinceMeter: AVAudioFramePosition = 0
    private let sampleRate: Double
    private let report: @Sendable (VoiceDeviceEvent) -> Void

    init(file: AVAudioFile, sink: (any VoiceAudioSink)?, sampleRate: Double, report: @escaping @Sendable (VoiceDeviceEvent) -> Void) {
        self.file = file
        self.sink = sink
        converter = AudioConverter(to: file.processingFormat)
        self.sampleRate = sampleRate
        self.report = report
    }

    /// How long the recording is, from the frames that were written.
    var seconds: TimeInterval {
        lock.withLock { Double(frames) / sampleRate }
    }

    var paused: Bool {
        get { lock.withLock { isPaused } }
        set { lock.withLock { isPaused = newValue } }
    }

    /// Closes the file, which makes it whole. Calls after the first do nothing.
    func close() {
        lock.withLock {
            file = nil
            sink = nil
        }
    }

    func install(on node: AVAudioInputNode, format: AVAudioFormat) {
        node.installTap(onBus: 0, bufferSize: 4096, format: format) { [self] buffer, _ in
            write(buffer)
        }
    }

    func write(_ heard: AVAudioPCMBuffer) {
        guard let buffer = converter.convert(heard) else { return }
        var event: VoiceDeviceEvent?
        let listener: (any VoiceAudioSink)?
        lock.lock()
        if isPaused || file == nil {
            lock.unlock()
            return
        }
        listener = sink
        do {
            try file?.write(from: buffer)
            frames += AVAudioFramePosition(buffer.frameLength)
            sinceMeter += AVAudioFramePosition(buffer.frameLength)
            if Double(sinceMeter) >= sampleRate / 15 {
                sinceMeter = 0
                event = .meter(level: Self.level(of: buffer), seconds: Double(frames) / sampleRate)
            }
        } catch {
            // A file that cannot be written ends the recording. What was written stays, and the engine stops with the file.
            file = nil
            event = Self.isFull(error) ? .outOfSpace : .stopped
        }
        lock.unlock()
        listener?.receive(heard)
        if let event { report(event) }
    }

    /// 0 to 1 from the root mean square of the first channel, on a scale of 50 decibels.
    private static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
        let root = (sum / Float(buffer.frameLength)).squareRoot()
        guard root > 0 else { return 0 }
        return Double(min(1, max(0, (20 * log10(root) + 50) / 50)))
    }

    /// Whether a write failed for want of room. The code AVAudioFile gives is not confirmed, so this reads the codes that
    /// mean a full disk in Foundation's and the C library's words, and any error that carries one.
    static func isFull(_ error: any Error) -> Bool {
        let found = error as NSError
        if found.domain == NSCocoaErrorDomain && found.code == CocoaError.fileWriteOutOfSpace.rawValue { return true }
        if found.domain == NSPOSIXErrorDomain && found.code == Int(ENOSPC) { return true }
        if let inner = found.userInfo[NSUnderlyingErrorKey] as? NSError { return isFull(inner) }
        return false
    }
}

/// Turns what the microphone hears into the one format that its taker wants. It runs on the engine's thread.
nonisolated final class AudioConverter: @unchecked Sendable {
    private let lock = NSLock()
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to format: AVAudioFormat) {
        self.format = format
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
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

/// Records the microphone with `AVAudioEngine` into a CAF in the attachment's folder.
final class EngineRecorder: VoiceRecorder {
    var onEvent: ((VoiceDeviceEvent) -> Void)?

    private let engine = AVAudioEngine()
    private var tap: AudioTap?
    private var observers: [any NSObjectProtocol] = []
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "voice")

    func start(writingTo file: URL, audio: (any VoiceAudioSink)?) throws {
        #if SENSORS
        SensorUse.microphoneIsTaken = true
        defer { if tap == nil { SensorUse.microphoneIsTaken = false } }
        #endif
        #if !os(macOS)
        try Self.activate()
        #endif
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            #if !os(macOS)
            Self.deactivate()
            #endif
            throw VoiceFailure.noInput
        }
        let target: AVAudioFile
        do {
            target = try Self.openRecording(at: file, format: format)
        } catch {
            Self.log.error("Open recording failed. \(error.localizedDescription, privacy: .private)")
            #if !os(macOS)
            Self.deactivate()
            #endif
            throw AudioTap.isFull(error) ? VoiceFailure.outOfSpace : VoiceFailure.other
        }
        if let protection = Store.attachments.protection {
            try? FileManager.default.setAttributes([.protectionKey: protection], ofItemAtPath: file.path(percentEncoded: false))
        }
        let tap = AudioTap(file: target, sink: audio, sampleRate: format.sampleRate) { [weak self] event in
            Task { @MainActor in self?.onEvent?(event) }
        }
        tap.install(on: input, format: format)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            Self.log.error("Start microphone failed. \(error.localizedDescription, privacy: .private)")
            input.removeTap(onBus: 0)
            tap.close()
            #if !os(macOS)
            Self.deactivate()
            #endif
            throw VoiceFailure.busy
        }
        self.tap = tap
        observe()
    }

    /// Opens the writer without starting or reading the microphone.
    nonisolated static func openRecording(at file: URL, format: AVAudioFormat) throws -> AVAudioFile {
        // Use the microphone's rate and channels so each buffer can be written as it comes.
        try AVAudioFile(
            forWriting: file,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ],
            commonFormat: format.commonFormat, interleaved: format.isInterleaved)
    }

    func pause() {
        tap?.paused = true
        engine.pause()
        #if !os(macOS)
        // Other apps' sound comes back while the person thinks. Go On asks for the microphone again.
        Self.deactivate()
        #endif
    }

    func resume() throws {
        #if !os(macOS)
        try Self.activate()
        #endif
        // The microphone may be another one by now, such as headphones that were just connected, with a rate of its own.
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            #if !os(macOS)
            Self.deactivate()
            #endif
            throw VoiceFailure.busy
        }
        tap?.install(on: input, format: format)
        do {
            try engine.start()
        } catch {
            Self.log.error("Resume microphone failed. \(error.localizedDescription, privacy: .private)")
            #if !os(macOS)
            Self.deactivate()
            #endif
            throw VoiceFailure.busy
        }
        tap?.paused = false
    }

    func finish() -> TimeInterval {
        let length = tap?.seconds ?? 0
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        tap?.close()
        tap = nil
        #if SENSORS
        SensorUse.microphoneIsTaken = false
        #endif
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        #if !os(macOS)
        Self.deactivate()
        #endif
        return length
    }

    // MARK: What the system tells it

    private func observe() {
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                // The route or the sample rate changed under the engine, which stops it.
                MainActor.assumeIsolated { self?.onEvent?(.stopped) }
            })
        #if !os(macOS)
        let session = AVAudioSession.sharedInstance()
        if #available(iOS 27, *) {
            observers.append(
                center.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: session, queue: .main) { [weak self] note in
                    let context = note.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext
                    let bySystem = context?.source == .system
                    MainActor.assumeIsolated { if bySystem { self?.onEvent?(.interrupted) } }
                })
        } else {
            observers.append(
                center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
                    let began =
                        (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                        .flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began
                    MainActor.assumeIsolated { if began { self?.onEvent?(.interrupted) } }
                })
        }
        observers.append(
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
                let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                    .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
                MainActor.assumeIsolated { if reason == .oldDeviceUnavailable { self?.onEvent?(.inputLost) } }
            })
        #endif
    }

    #if !os(macOS)
    /// Record and play, with other apps' sound ducked while this one has the microphone. Spoken-audio mode keeps the person's
    /// own voice clear. Throws `busy` when a call or another app has the session.
    private static func activate() throws {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.duckOthers, .allowBluetoothHFP])
            try session.setActive(true)
        } catch {
            log.error("Activate audio session failed. \(error.localizedDescription, privacy: .private)")
            throw VoiceFailure.busy
        }
    }

    /// Lets other apps' sound back to full. Failing to deactivate leaves nothing to do.
    private static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    #endif
}
#endif
