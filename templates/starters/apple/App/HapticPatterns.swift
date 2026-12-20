#if MODULE_HAPTICS
import CoreHaptics
import Foundation
import os
#if os(iOS)
import AVFAudio
import UIKit
#endif

/// Nothing here starts below half strength: on an iPhone 17 Pro a tap at 0.17 could not be felt (2026-12-16).
extension Haptic {
    /// A tap with a body behind it that dies away: two things meet.
    private static func hit(_ strength: Double, sharpness: Double, length: Double) -> Feel {
        .tap(strength, sharpness: sharpness)
            .over(.body(strength * 0.5, sharpness: sharpness * 0.6, length: length, fadeOut: length))
    }

    var feel: Feel {
        switch self {
        case .succeeded: .tap(0.70, sharpness: 0.55).then(.rest(88)).then(.tap(1, sharpness: 0.85))
        case .warned:
            .tap(1, sharpness: 0.20).over(.body(0.80, sharpness: 0.12, length: 150, fadeOut: 80))
                .then(.rest(120)).then(.tap(0.75, sharpness: 0.20))
        case .failed:
            .tap(1, sharpness: 0.90).then(.rest(48)).then(.tap(0.70, sharpness: 0.30))
                .then(.rest(108)).then(.tap(1, sharpness: 0.70))
        case .picked: .tap(0.55, sharpness: 0.80)
        case .switchedOn: .tap(0.50, sharpness: 0.50).repeated(2, gap: 40, endingAt: 2)
        case .switchedOff: Self.switchedOn.feel.reversed()
        case .reachedMinimum: Self.reachedMaximum.feel.scaled(by: 0.7)
        case .reachedMaximum: .tap(1, sharpness: 0.91).over(.body(0.50, sharpness: 0.16, length: 52, fadeOut: 52))
        case .rose: .tap(0.50, sharpness: 0.50).repeated(2, gap: 69, endingAt: 2)
        case .fell: Self.rose.feel.reversed()
        case .started:
            .tap(0.60, sharpness: 0.30).then(.rest(42))
                .then(.body(0.85, sharpness: 0.39, length: 66, fadeIn: 24, fadeOut: 33))
        case .stopped: Self.started.feel.reversed()
        case .snapped: .tap(0.80, sharpness: 0.93)
        case .levelChanged: .tap(0.60, sharpness: 0.63)
        case .pathCompleted: .tap(0.60, sharpness: 0.65).then(.rest(19)).then(.body(0.75, sharpness: 0.49, length: 41, fadeOut: 27))
        case .bumped: Self.bumpedMedium.feel
        case .bumpedLight: Self.hit(0.60, sharpness: 0.72, length: 24)
        case .bumpedMedium: Self.hit(0.80, sharpness: 0.48, length: 46)
        case .bumpedHeavy: Self.hit(1.00, sharpness: 0.22, length: 90)
        case .bumpedRigid: Self.hit(1.00, sharpness: 0.95, length: 18)
        case .bumpedSolid: Self.hit(0.80, sharpness: 0.60, length: 40)
        case .bumpedSoft: .body(0.60, sharpness: 0.10, length: 90, fadeIn: 25, fadeOut: 60)
        case .pressedButton: .tap(0.70, sharpness: 0.64)
        case .pressedIconButton: .tap(0.60, sharpness: 0.80)
        case .pressedSlider: .body(0.60, sharpness: 0.37, length: 32, fadeIn: 6, fadeOut: 19)
        case .pressedToggle: .tap(0.65, sharpness: 0.57)
        case .pressedTab: .tap(0.70, sharpness: 0.43)
        case .releasedSlider: Self.pressedSlider.feel.reversed().scaled(by: 0.7)
        case .nudged: .body(0.75, sharpness: 0.34, length: 83, fadeOut: 72)
        case .buzzed: .body(0.80, sharpness: 0.25, length: 363, fadeIn: 84, fadeOut: 126)
        }
    }
}

enum HapticPattern: String, CaseIterable, Identifiable, Sendable {
    case heartbeat = "Heartbeat"
    case ramp = "Ramp"
    case texture = "Texture"
    case roll = "Roll"
    case thud = "Thud"
    case celebration = "Celebration"

    var id: Self { self }
    var isLive: Bool { self == .ramp || self == .texture }
    var hasSound: Bool { self == .thud || self == .celebration }

    var use: String {
        switch self {
        case .heartbeat: "Something alive settles or begins, such as a recording that starts or a favorite that is kept."
        case .ramp: "A value grows under a finger, as when stretching a shape or pulling to refresh."
        case .texture: "A surface has grain. Its strength follows the speed of a drag."
        case .roll: "Something rolls to a stop, such as a die or a wheel."
        case .thud: "A heavy thing lands, or a limit is hit hard."
        case .celebration: "A result a person worked toward. Play it once for the result."
        }
    }

    var feel: Feel {
        switch self {
        case .heartbeat:
            let beat = Feel.tap(0.90, sharpness: 0.30).over(.body(0.50, sharpness: 0.12, length: 120, fadeOut: 120))
            return beat.then(.rest(130)).then(beat.scaled(by: 0.7))
        case .ramp:
            return Self.rampBody.over(Self.rampGrain)
        case .texture:
            return .grain(0.52, sharpness: 0.62, length: 2_900, rate: 29, unevenness: 0.48)
        case .roll:
            // Each turn comes later and lands softer than the one before it.
            let turn = Feel.tap(0.75, sharpness: 0.50).over(.body(0.30, sharpness: 0.18, length: 40, fadeOut: 40))
            return (0..<9).reduce(Feel()) { feel, step in
                feel.then(turn.scaled(by: pow(0.85, Double(step)))).then(.rest(20 * pow(1.32, Double(step))))
            }
        case .thud:
            return .tap(1, sharpness: 0.10)
                .over(.body(0.75, sharpness: 0.08, length: 340, fadeOut: 340))
                .over(.tone(0.50, pitch: -0.8, brightness: 0.15, length: 250))
        case .celebration:
            let climb = (0..<5).reduce(Feel()) { feel, step in
                let rise = Double(step) / 4
                return feel.then(
                    .tap(0.35 + 0.5 * rise, sharpness: 0.3 + 0.6 * rise)
                        .over(.tone(0.35, pitch: 0.6 * rise, brightness: 0.8, length: 75)))
            }
            let burst = Feel.tap(1, sharpness: 0.60)
                .over(.body(0.70, sharpness: 0.50, length: 260, fadeOut: 260))
                .over(.tone(0.45, pitch: 0.8, brightness: 0.9, length: 260))
            let sparks = (0..<5).reduce(Feel()) { feel, step in
                feel.then(.tap(0.40 * pow(0.8, Double(step)), sharpness: 1)).then(.rest(55 * pow(1.3, Double(step))))
            }
            return climb.then(burst).then(.rest(40)).then(sparks)
        }
    }

    static let rampBody = Feel.body(0.50, sharpness: 0.22, length: 2_900)
    static let rampGrain = Feel.grain(0.72, sharpness: 0.56, length: 2_900, rate: 26, unevenness: 0.31)
}

@MainActor
final class HapticEngine {
    static let shared = HapticEngine()

    /// Set this to false to play the motor without tones.
    var playsSound = true

    private enum Channel { case motor, sound }
    private var engines: [Channel: CHHapticEngine] = [:]
    private var active: Set<Channel> = []
    private var live: [CHHapticAdvancedPatternPlayer] = []
    private let patterns = NSCache<NSString, CHHapticPattern>()
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "haptics")

    let isSupported: Bool = {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        UIDevice.current.userInterfaceIdiom == .phone && CHHapticEngine.capabilitiesForHardware().supportsHaptics
        #else
        false
        #endif
    }()

    private init() { patterns.countLimit = 144 }

    /// Starts the motor without holding up the screen. A haptic that comes sooner waits for it in `running`.
    func prepare() {
        guard isSupported, !active.contains(.motor) else { return }
        Task {
            guard !active.contains(.motor), let engine = try? engines[.motor] ?? makeEngine(.motor) else { return }
            engines[.motor] = engine
            if (try? await engine.start()) != nil { active.insert(.motor) }
        }
    }

    /// The result says whether Core Haptics accepted playback. A caller can offer Apple feedback on failure.
    func play(_ moment: Haptic, strength: Double) -> Bool {
        play(moment.feel, strength: strength, key: String(describing: moment))
    }

    func play(_ pattern: HapticPattern, strength: Double = 1) {
        guard !pattern.isLive else { return }
        _ = play(pattern.feel, strength: strength, key: pattern.rawValue)
    }

    @discardableResult
    func play(_ feel: Feel, strength: Double, key: String? = nil) -> Bool {
        guard strength > 0, isSupported else { return false }
        if feel.hasSound, playsSound, play(feel, strength: strength, key: key, on: .sound) { return true }
        return play(feel, strength: strength, key: key, on: .motor)
    }

    private func play(_ feel: Feel, strength: Double, key: String?, on channel: Channel) -> Bool {
        guard let engine = running(channel) else { return false }
        do {
            let pattern = try compiled(feel, strength: strength, key: key, sound: channel == .sound)
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            log.error("Playing a haptic failed. \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func beginLive(_ pattern: HapticPattern, strength: Double = 1) {
        endLive()
        guard strength > 0, pattern.isLive, let engine = running(.motor) else { return }
        // Ramp lets grain grow faster than the body as the finger raises its intensity.
        let parts =
            pattern == .ramp
            ? [("Ramp body", HapticPattern.rampBody), ("Ramp grain", HapticPattern.rampGrain)]
            : [(pattern.rawValue, pattern.feel)]
        do {
            for (key, feel) in parts {
                let compiled = try compiled(feel, strength: strength, key: key, sound: false, live: true)
                let player = try engine.makeAdvancedPlayer(with: compiled)
                player.isMuted = true
                player.loopEnabled = true
                player.loopEnd = compiled.duration
                try player.start(atTime: CHHapticTimeImmediate)
                live.append(player)
            }
        } catch {
            endLive()
            log.error("Starting a live haptic failed. \(error.localizedDescription, privacy: .public)")
        }
    }

    func updateLive(intensity: Double, sharpness: Double = 0) {
        let gain = Float(Feel.unit(intensity))
        let edge = Float(Feel.bounded(sharpness, -1...1))
        do {
            for (index, player) in live.enumerated() {
                try player.sendParameters(
                    [
                        .init(parameterID: .hapticIntensityControl, value: index == 0 ? gain : gain * gain * gain, relativeTime: 0),
                        .init(parameterID: .hapticSharpnessControl, value: edge, relativeTime: 0),
                    ], atTime: CHHapticTimeImmediate)
                player.isMuted = gain == 0
            }
        } catch {
            endLive()
            log.error("Changing the live haptic failed. \(error.localizedDescription, privacy: .public)")
        }
    }

    func endLive() {
        for player in live { try? player.stop(atTime: CHHapticTimeImmediate) }
        live.removeAll()
    }

    private func compiled(
        _ feel: Feel, strength: Double, key: String?, sound: Bool, live: Bool = false
    ) throws -> CHHapticPattern {
        let strength = Feel.unit(strength)
        let cacheKey = key.map { "\($0)/\(strength)/\(sound)/\(live)" as NSString }
        if let cacheKey, let pattern = patterns.object(forKey: cacheKey) { return pattern }
        let pattern = try feel.pattern(strength: strength, sound: sound, live: live)
        if let cacheKey { patterns.setObject(pattern, forKey: cacheKey) }
        return pattern
    }

    private func running(_ channel: Channel) -> CHHapticEngine? {
        guard isSupported else { return nil }
        do {
            #if os(iOS)
            if channel == .sound {
                let session = AVAudioSession.sharedInstance()
                // A recording or a media player owns its category.
                if session.category == .soloAmbient { try session.setCategory(.ambient) }
                guard session.category == .ambient else { return nil }
            }
            #endif
            guard let engine = try engines[channel] ?? makeEngine(channel) else { return nil }
            engines[channel] = engine
            if !active.contains(channel) {
                try engine.start()
                active.insert(channel)
            }
            return engine
        } catch {
            log.error("Starting the haptic engine failed. \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func makeEngine(_ channel: Channel) throws -> CHHapticEngine? {
        let engine: CHHapticEngine
        if channel == .sound {
            #if os(iOS)
            engine = try CHHapticEngine(audioSession: AVAudioSession.sharedInstance())
            #else
            return nil
            #endif
        } else {
            engine = try CHHapticEngine()
            engine.playsHapticsOnly = true
        }
        engine.isAutoShutdownEnabled = true
        engine.stoppedHandler = { @Sendable [weak self] _ in
            Task { @MainActor in self?.stopped(channel) }
        }
        engine.resetHandler = { @Sendable [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let wasActive = self.active.contains(channel)
                self.stopped(channel)
                if wasActive { _ = self.running(channel) }
            }
        }
        return engine
    }

    private func stopped(_ channel: Channel) {
        active.remove(channel)
        if channel == .motor { live.removeAll() }
    }
}
#endif
