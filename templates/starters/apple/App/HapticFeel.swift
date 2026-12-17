#if MODULE_HAPTICS
import CoreHaptics
import Foundation

/// An editable timeline. Times in this vocabulary are in milliseconds.
struct Feel: Sendable, Equatable {
    struct Pulse: Sendable, Equatable {
        enum Kind: Sendable { case tap, body, tone }

        let kind: Kind
        var start = 0.0
        var length: Double
        var strength: Double
        var sharpness: Double
        var pitch = 0.0
        var fadeIn = 0.0
        var fadeOut = 0.0

        var end: Double { start + length }

        func gain(at time: Double) -> Double {
            let attack = fadeIn > 0 ? (time - start) / fadeIn : 1
            let release = fadeOut > 0 ? (end - time) / fadeOut : 1
            return Feel.unit(min(attack, release))
        }
    }

    private(set) var pulses: [Pulse] = []
    private(set) var length = 0.0
    var hasSound: Bool { pulses.contains { $0.kind == .tone } }

    /// A tap reserves twelve milliseconds in a sequence. The motor supplies the impulse itself.
    static func tap(_ strength: Double, sharpness: Double = 0.5) -> Self {
        pulse(.init(kind: .tap, length: 12, strength: unit(strength), sharpness: unit(sharpness)))
    }

    static func body(
        _ strength: Double, sharpness: Double, length: Double, fadeIn: Double = 0, fadeOut: Double = 0
    ) -> Self {
        let duration = bounded(length, 0...30_000)
        let attack = bounded(fadeIn, 0...duration)
        return pulse(
            .init(
                kind: .body, length: duration, strength: unit(strength), sharpness: unit(sharpness),
                fadeIn: attack, fadeOut: bounded(fadeOut, 0...(duration - attack))))
    }

    static func grain(
        _ strength: Double, sharpness: Double, length: Double, rate: Double, unevenness: Double = 0
    ) -> Self {
        let duration = bounded(length, 0...30_000)
        let spacing = 1_000 / bounded(rate, 1...60)
        let spread = unit(unevenness)
        var seed: UInt32 = 638_419
        func sample() -> Double {
            seed = 1_664_525 &* seed &+ 1_013_904_223
            return Double(seed) / Double(UInt32.max)
        }
        let taps: [Pulse] = stride(from: 0.0, to: duration, by: spacing).compactMap { beat in
            let start = beat + sample() * spacing * 0.55 * spread
            let weight = unit(strength) * (1 - sample() * 0.65 * spread)
            guard start + 12 <= duration else { return nil }
            return Pulse(kind: .tap, start: start, length: 12, strength: weight, sharpness: unit(sharpness))
        }
        return Self(pulses: taps, length: duration)
    }

    /// A note that dies away by itself. Pitch runs from -1, the lowest, to 1.
    static func tone(_ volume: Double, pitch: Double, brightness: Double, length: Double) -> Self {
        pulse(
            .init(
                kind: .tone, length: bounded(length, 0...30_000), strength: unit(volume), sharpness: unit(brightness),
                pitch: bounded(pitch, -1...1)))
    }

    static func rest(_ milliseconds: Double) -> Self {
        Self(length: bounded(milliseconds, 0...30_000))
    }

    func then(_ next: Self) -> Self {
        Self(
            pulses: pulses
                + next.pulses.map { pulse in
                    var placed = pulse
                    placed.start += length
                    return placed
                }, length: length + next.length)
    }

    func over(_ other: Self) -> Self {
        Self(pulses: pulses + other.pulses, length: max(length, other.length))
    }

    func scaled(by factor: Double) -> Self {
        mapping { $0.strength = Self.unit($0.strength * Self.bounded(factor, 0...100)) }
    }

    func stretched(by factor: Double) -> Self {
        let ratio = Self.bounded(factor, 0.01...100)
        let stretched = mapping {
            $0.start *= ratio
            $0.length *= ratio
            $0.fadeIn *= ratio
            $0.fadeOut *= ratio
        }
        return Self(pulses: stretched.pulses, length: length * ratio)
    }

    func sharpened(by offset: Double) -> Self {
        mapping { if $0.kind != .tone { $0.sharpness = Self.unit($0.sharpness + offset) } }
    }

    func grained(rate: Double) -> Self {
        guard rate > 0 else { return self }
        return over(.grain(0.26, sharpness: 0.57, length: length, rate: rate, unevenness: 0.45))
    }

    func softenedEdges(by fraction: Double) -> Self {
        let amount = Self.unit(fraction)
        return mapping {
            if $0.kind == .body {
                let spare = $0.length - $0.fadeIn - $0.fadeOut
                $0.fadeIn += spare * amount / 2
                $0.fadeOut += spare * amount / 2
            }
        }
    }

    func reversed() -> Self {
        mapping {
            $0.start = max(0, length - $0.end)
            swap(&$0.fadeIn, &$0.fadeOut)
        }
    }

    func repeated(_ count: Int, gap: Double = 0, endingAt factor: Double = 1) -> Self {
        let count = min(max(count, 1), 32)
        return (1..<count).reduce(self) { feel, index in
            let gain = 1 + (Self.bounded(factor, 0...100) - 1) * Double(index) / Double(count - 1)
            return feel.then(.rest(gap)).then(scaled(by: gain))
        }
    }

    private static func pulse(_ pulse: Pulse) -> Self {
        Self(pulses: pulse.length > 0 ? [pulse] : [], length: pulse.length)
    }

    private func mapping(_ change: (inout Pulse) -> Void) -> Self {
        Self(
            pulses: pulses.map { pulse in
                var changed = pulse
                change(&changed)
                return changed
            }, length: length)
    }

    static func unit(_ value: Double) -> Double { bounded(value, 0...1) }

    static func bounded(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        value.isNaN ? range.lowerBound : min(max(value, range.lowerBound), range.upperBound)
    }

    struct Fade {
        let start: Double
        let end: Double
        let from: Double
        let to: Double
    }

    /// Core Haptics shares one intensity curve across the motor. The strongest body sets it wherever bodies overlap.
    var motorFades: [Fade] {
        let bodies = pulses.filter { $0.kind == .body && $0.strength > 0 }
        guard bodies.contains(where: { $0.fadeIn > 0 || $0.fadeOut > 0 }) else { return [] }

        let times = Set([0, length] + bodies.flatMap { [$0.start, $0.start + $0.fadeIn, $0.end - $0.fadeOut, $0.end] })
            .sorted()
        return zip(times, times.dropFirst()).map { start, end in
            let body = bodies.filter { $0.start <= start && $0.end > start }.max { $0.strength < $1.strength }
            return Fade(start: start, end: end, from: body?.gain(at: start) ?? 1, to: body?.gain(at: end) ?? 1)
        }
    }

    /// A live loop uses pulses without fades so its player can set the gain.
    func pattern(strength: Double = 1, sound: Bool = true, live: Bool = false) throws -> CHHapticPattern {
        let limit = min(length, 30_000)
        let gain = Self.unit(strength)
        var events = pulses.compactMap { pulse -> CHHapticEvent? in
            guard pulse.start < limit, pulse.strength > 0, sound || pulse.kind != .tone else { return nil }
            let type: CHHapticEvent.EventType
            let parameters: [CHHapticEventParameter]
            switch pulse.kind {
            case .tap, .body:
                type = pulse.kind == .tap ? .hapticTransient : .hapticContinuous
                parameters = [
                    .init(parameterID: .hapticIntensity, value: Float(pulse.strength * gain)),
                    .init(parameterID: .hapticSharpness, value: Float(pulse.sharpness)),
                ]
            case .tone:
                type = .audioContinuous
                parameters = [
                    .init(parameterID: .audioVolume, value: Float(pulse.strength * gain)),
                    .init(parameterID: .audioPitch, value: Float(pulse.pitch)),
                    .init(parameterID: .audioBrightness, value: Float(pulse.sharpness)),
                    .init(parameterID: .decayTime, value: 0.3),
                    .init(parameterID: .sustained, value: 0),
                ]
            }
            return CHHapticEvent(
                eventType: type, parameters: parameters, relativeTime: pulse.start / 1_000,
                duration: type == .hapticTransient ? 0 : min(pulse.length, limit - pulse.start) / 1_000)
        }
        // A silent event holds a rest at the end of a phrase or the full length of a loop.
        let lastPulse = live ? 0 : (pulses.map(\.end).max() ?? 0)
        if limit > lastPulse {
            events.append(
                .init(
                    eventType: .hapticContinuous, parameters: [.init(parameterID: .hapticIntensity, value: 0)],
                    relativeTime: lastPulse / 1_000, duration: (limit - lastPulse) / 1_000))
        }
        if live { return try CHHapticPattern(events: events, parameters: []) }
        let curves = motorFades.compactMap { fade -> CHHapticParameterCurve? in
            let span = min(fade.end, limit) - fade.start
            guard span >= 0.001 else { return nil }
            let endValue = fade.from + (fade.to - fade.from) * span / (fade.end - fade.start)
            return CHHapticParameterCurve(
                parameterID: .hapticIntensityControl,
                controlPoints: [
                    .init(relativeTime: 0, value: Float(fade.from)),
                    .init(relativeTime: span / 1_000, value: Float(endValue)),
                ], relativeTime: fade.start / 1_000)
        }
        return try CHHapticPattern(events: events, parameterCurves: curves)
    }
}
#endif
