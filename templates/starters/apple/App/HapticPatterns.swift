#if MODULE_HAPTICS
import CoreHaptics
import Foundation
import os
#if os(iOS)
import AVFAudio
#endif

/// The feels the system has no name for, each one a file in `App/Haptics` that you can edit. Open one in Xcode, or
/// in any editor that writes JSON, and change the events, their times, their intensity, and their sharpness. Its
/// format is Apple's AHAP, described in "Representing haptic patterns in AHAP files". A pattern with sound has
/// `AudioContinuous` events, which make a tone with no audio file. Set `HapticEngine.playsSound` to false for none.
///
/// Core Haptics plays only on a device with a haptic motor, which an iPhone has and an iPad and a Mac do not. A pattern
/// there plays nothing, and the screen has to say what the haptic would have. Nothing in the app may wait for one.
enum HapticPattern: String, CaseIterable, Identifiable, Sendable {
    case heartbeat = "Heartbeat"
    case ramp = "Ramp"
    case texture = "Texture"
    case roll = "Roll"
    case thud = "Thud"
    case celebration = "Celebration"

    var id: Self { self }

    /// Whether the pattern plays for as long as the app keeps it and changes while it plays, as for a drag. The others
    /// play once.
    var isLive: Bool { self == .ramp || self == .texture }

    /// Whether it has a sound.
    var hasSound: Bool { self == .thud || self == .celebration }

    /// When to use it. These are for a builder, so they are not translated.
    var use: String {
        switch self {
        case .heartbeat: "Something alive settles or begins, such as a recording that starts or a favorite that is kept."
        case .ramp: "A value that grows under a finger: stretching a shape, pulling to refresh, winding something up."
        case .texture: "A surface under a finger: a slider with grain, a dial with a rough track. Its strength follows the speed."
        case .roll: "Something rolls to a stop: a die, a wheel, a list that settles after a flick."
        case .thud: "A heavy thing lands, or a limit is hit hard. A softer limit is the system's own `.bumpedSoft`."
        case .celebration: "A result a person worked toward. Never a routine one, and never more than once for the same result."
        }
    }

    /// The pattern file in the app's resources. Xcode may flatten the folder, so both places are tried.
    func file(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: rawValue, withExtension: "ahap")
            ?? bundle.url(forResource: rawValue, withExtension: "ahap", subdirectory: "Haptics")
    }

    /// The pattern with the strength applied to the intensity of each haptic event and the volume of each sound. The
    /// file is read as it is each time, so a builder's edit takes effect on the next run.
    func pattern(strength: Double, in bundle: Bundle = .main) throws -> CHHapticPattern {
        guard let url = file(in: bundle) else { throw HapticPatternError.missing(rawValue) }
        let scaled = Self.scaled(try JSONSerialization.jsonObject(with: Data(contentsOf: url)), by: strength)
        guard let pattern = scaled as? [String: Any] else { throw HapticPatternError.unreadable(rawValue) }
        return try CHHapticPattern(dictionary: Self.keyed(pattern))
    }

    /// `node`, with every `HapticIntensity` and `AudioVolume` parameter value multiplied by `strength`.
    static func scaled(_ node: Any, by strength: Double) -> Any {
        let factor = min(max(strength, 0), 1)
        switch node {
        case var dictionary as [String: Any]:
            let id = dictionary["ParameterID"] as? String
            if id == "HapticIntensity" || id == "AudioVolume", let value = dictionary["ParameterValue"] as? Double {
                dictionary["ParameterValue"] = value * factor
            }
            return dictionary.mapValues { scaled($0, by: factor) }
        case let array as [Any]:
            return array.map { scaled($0, by: factor) }
        default:
            return node
        }
    }

    /// Core Haptics reads a dictionary keyed by its own key type, at every level.
    private static func keyed(_ dictionary: [String: Any]) -> [CHHapticPattern.Key: Any] {
        Dictionary(uniqueKeysWithValues: dictionary.map { (CHHapticPattern.Key(rawValue: $0.key), keyedValue($0.value)) })
    }

    private static func keyedValue(_ node: Any) -> Any {
        switch node {
        case let dictionary as [String: Any]: keyed(dictionary)
        case let array as [Any]: array.map(keyedValue)
        default: node
        }
    }
}

enum HapticPatternError: Error {
    case missing(String)
    case unreadable(String)
}

/// What the engine does next, as a value so a test can run it with no haptic motor.
///
/// The engine starts when a haptic is wanted, and it stops by itself when idle (`isAutoShutdownEnabled`) and when
/// the system takes it, as it does for a phone call or when the app leaves the screen. A stop is a normal end, so the
/// next haptic starts it again. After a reset, which follows a failure of the system's haptic server, each player is
/// gone too, so `generation` changes and a live player from before is dropped.
struct HapticLifecycle: Equatable, Sendable {
    enum Step: Equatable, Sendable {
        /// The device has no haptic motor. Nothing plays and nothing starts.
        case unavailable
        /// The engine is not running. Start it, then play.
        case start
        /// The engine is running. Play.
        case play
    }

    let isSupported: Bool
    private(set) var isRunning = false
    private(set) var generation = 0

    init(isSupported: Bool) {
        self.isSupported = isSupported
    }

    var step: Step {
        guard isSupported else { return .unavailable }
        return isRunning ? .play : .start
    }

    mutating func started() { isRunning = true }

    /// The engine stopped: idle, interrupted, or told to.
    mutating func stopped() { isRunning = false }

    /// The haptic server failed and came back. Returns whether the engine was running, which means it should start again.
    mutating func reset() -> Bool {
        let wasRunning = isRunning
        isRunning = false
        generation += 1
        return wasRunning
    }
}

/// Plays `HapticPattern`s. Make one call from a place the person causes: a tap, a drag, a result. The first play starts
/// the engine, which takes a moment, so call `prepare()` when a haptic is likely, as a drag begins.
///
/// A device with no haptic motor, `strength` 0, and a pattern that is missing or will not parse all do the same
/// thing: nothing plays and nothing else changes. Apple (Core Haptics, "Preparing your app to play haptics", read
/// 2026-12-15) says to check the hardware, to restart the engine after a reset, and that stopping "is a normal part of
/// the life cycle".
@MainActor
final class HapticEngine {
    static let shared = HapticEngine()

    /// Whether the sound of a pattern plays. It follows the Silent switch and mixes with other audio, because the engine
    /// asks the shared audio session for the `ambient` category. If your app plays audio of its own, change that line in
    /// `makeEngine()` to the category it needs. The change takes effect the next time the engine starts.
    var playsSound = true

    private var lifecycle: HapticLifecycle
    private var engine: CHHapticEngine?
    private var live: (player: CHHapticAdvancedPatternPlayer, generation: Int)?
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "haptics")

    init(isSupported: Bool = CHHapticEngine.capabilitiesForHardware().supportsHaptics) {
        lifecycle = HapticLifecycle(isSupported: isSupported)
    }

    /// Whether this device has a haptic motor to play on.
    var isSupported: Bool { lifecycle.isSupported }

    /// Starts the engine now, so the next haptic plays on time.
    func prepare() {
        _ = running()
    }

    /// Plays a pattern once, at the person's strength from 0 to 1.
    func play(_ pattern: HapticPattern, strength: Double = 1) {
        guard strength > 0, !pattern.isLive, let engine = running() else { return }
        do {
            let player = try engine.makePlayer(with: pattern.pattern(strength: strength))
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            log.error("Playing \(pattern.rawValue, privacy: .public) failed. \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Starts a live pattern, silent until `updateLive` sends it a value. End it with `endLive()`.
    func beginLive(_ pattern: HapticPattern, strength: Double = 1) {
        endLive()
        guard strength > 0, pattern.isLive, let engine = running() else { return }
        do {
            let player = try engine.makeAdvancedPlayer(with: pattern.pattern(strength: strength))
            try player.start(atTime: CHHapticTimeImmediate)
            live = (player, lifecycle.generation)
        } catch {
            log.error("Starting \(pattern.rawValue, privacy: .public) failed. \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Sets how strong the live pattern is, from 0 to 1, and how sharp, from -1 (softer) to 1 (crisper).
    func updateLive(intensity: Double, sharpness: Double = 0) {
        guard let live, live.generation == lifecycle.generation else { return }
        let parameters = [
            CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: Float(min(max(intensity, 0), 1)), relativeTime: 0),
            CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: Float(min(max(sharpness, -1), 1)), relativeTime: 0),
        ]
        do {
            try live.player.sendParameters(parameters, atTime: CHHapticTimeImmediate)
        } catch {
            log.error("Changing the live pattern failed. \(error.localizedDescription, privacy: .public)")
        }
    }

    func endLive() {
        guard let live else { return }
        self.live = nil
        try? live.player.stop(atTime: CHHapticTimeImmediate)
    }

    /// The running engine, started if it had to be, or nil when there is none to play on.
    private func running() -> CHHapticEngine? {
        switch lifecycle.step {
        case .unavailable: return nil
        case .play: return engine
        case .start: return start() ? engine : nil
        }
    }

    private func start() -> Bool {
        do {
            let engine = try engine ?? makeEngine()
            try engine.start()
            self.engine = engine
            lifecycle.started()
            return true
        } catch {
            log.error("Starting the haptic engine failed. \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func makeEngine() throws -> CHHapticEngine {
        #if os(iOS)
        // A recording has the app's one audio session, and a new category would end it. Then the engine keeps a session of its
        // own and makes no sound.
        let session = AVAudioSession.sharedInstance()
        let isRecording = session.category == .record || session.category == .playAndRecord
        if !isRecording { try? session.setCategory(.ambient) }
        let engine = try isRecording ? CHHapticEngine() : CHHapticEngine(audioSession: session)
        engine.playsHapticsOnly = !playsSound || isRecording
        #else
        let engine = try CHHapticEngine()
        engine.playsHapticsOnly = !playsSound
        #endif
        engine.isAutoShutdownEnabled = true
        // The engine calls both handlers on a thread of its own, so they touch nothing and hand the news to the main actor.
        engine.stoppedHandler = { @Sendable [weak self] _ in
            Task { @MainActor in self?.engineStopped() }
        }
        engine.resetHandler = { @Sendable [weak self] in
            Task { @MainActor in self?.engineReset() }
        }
        return engine
    }

    private func engineStopped() {
        lifecycle.stopped()
        live = nil
    }

    private func engineReset() {
        live = nil
        if lifecycle.reset() { _ = start() }
    }
}
#endif
