#if MODULE_HAPTICS
import SwiftUI

/// Gives a `Slider` a feel: a tick each time the thumb passes a detent, a low texture under the thumb while it moves,
/// and a soft stop at either end.
///
///     Slider(value: $level, in: 0...1) { Text("Level") }
///         .hapticSlider(value: level, in: 0...1, ticks: 4)
///
/// Detents use `.picked`, or `.snapped` on Mac. Stops use `.bumpedSoft`.
/// Texture follows the thumb on iPhone and falls silent when the thumb rests.
/// A system slider may already play feedback. Set `ticks` to zero if you feel two ticks at a detent.
extension View {
    func hapticSlider(value: Double, in range: ClosedRange<Double> = 0...1, ticks: Int = 0, texture: Bool = true) -> some View {
        modifier(HapticFeel(value: value, range: range, ticks: ticks, texture: texture))
    }
}

/// Where a value is among its detents, and whether it is at an end.
struct HapticPosition: Equatable {
    enum Limit: Equatable { case none, minimum, maximum }

    let tick: Int
    let limit: Limit

    init(value: Double, range: ClosedRange<Double>, ticks: Int) {
        let span = range.upperBound - range.lowerBound
        let fraction = span > 0 ? min(max((value - range.lowerBound) / span, 0), 1) : 0
        tick = ticks > 0 ? Int((fraction * Double(ticks)).rounded(.down)) : 0
        limit = fraction <= 0 ? .minimum : fraction >= 1 ? .maximum : .none
    }
}

private struct HapticFeel: ViewModifier {
    let value: Double
    let range: ClosedRange<Double>
    let ticks: Int
    let texture: Bool

    @Environment(\.hapticStrength) private var strength
    @State private var last: (value: Double, time: Date)?
    @State private var rest: Task<Void, Never>?

    private var position: HapticPosition { HapticPosition(value: value, range: range, ticks: ticks) }

    /// A Mac's trackpad plays `.snapped`, not `.picked`.
    private var tick: Haptic {
        #if os(macOS)
        .snapped
        #else
        .picked
        #endif
    }

    func body(content: Content) -> some View {
        content
            .haptic(tick, trigger: position.tick) { _, _ in ticks > 0 }
            // Under a texture a tick and a stop are felt at a part of their strength, so these are softer there.
            .environment(\.hapticStrength, texture ? strength * 0.3 : strength)
            .haptic(.bumpedSoft, trigger: position.limit) { _, limit in limit != .none }
            .environment(\.hapticStrength, texture ? strength * 0.7 : strength)
            .onChange(of: value) { _, new in
                if texture { follow(new) }
            }
            .onChange(of: strength) { _, strength in
                if strength <= 0, last != nil { end() }
            }
            .onDisappear { end() }
    }

    /// Keeps the texture running while the value moves, as strong as the thumb is fast, and ends it once the value rests.
    private func follow(_ new: Double) {
        guard strength > 0 else { return }
        let engine = HapticEngine.shared
        let now = Date()
        if last == nil { engine.beginLive(.texture) }
        let span = max(range.upperBound - range.lowerBound, .leastNonzeroMagnitude)
        // Fractions of the range a second. Crossing the whole range in a second is full strength.
        let speed = last.map { abs(new - $0.value) / span / max(now.timeIntervalSince($0.time), 0.001) } ?? 0
        last = (new, now)
        engine.updateLive(intensity: Feel.unit(speed) * Feel.unit(strength))
        rest?.cancel()
        rest = Task {
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { end() }
        }
    }

    private func end() {
        rest?.cancel()
        last = nil
        HapticEngine.shared.endLive()
    }
}

/// A dial that turns through 270 degrees, from a stop at the lower left to a stop at the lower right, and ticks at each
/// of its `ticks` detents as it turns. Drag around it, or focus it and use the arrow keys. VoiceOver and Switch Control
/// see a slider. It has no animation, so Reduce Motion changes nothing in it.
///
/// Use it for a value that goes round, such as a volume, a temperature, or a duration. The starter has no such
/// value, so only the gallery shows it. The system's own `Slider` is the better control for anything that goes
/// from one side to the other.
struct HapticDial<Label: View>: View {
    @Binding var value: Double
    var ticks = 20
    @ViewBuilder var label: Label

    @ScaledMetric(relativeTo: .title) private var size = 120.0
    private let sweep = 270.0

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.secondary.opacity(0.15))
            Circle()
                .strokeBorder(Color.secondary, lineWidth: 2)
            ForEach(0...max(ticks, 1), id: \.self) { index in
                Capsule()  // allow theme-shape: The capsule is the scrubber track.
                    .fill(Double(index) / Double(max(ticks, 1)) <= value + 0.001 ? Color.accentColor : Color.secondary)
                    .frame(width: 2, height: 8)
                    .offset(y: -size / 2 + 12)
                    .rotationEffect(.degrees(angle(of: Double(index) / Double(max(ticks, 1)))))
            }
            Capsule()  // allow theme-shape: The capsule is the scrubber track.
                .fill(Color.accentColor)
                .frame(width: 4, height: size / 4)
                .offset(y: -size / 4)
                .rotationEffect(.degrees(angle(of: value)))
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0).onChanged { drag in
                value = self.value(at: drag.location)
            }
        )
        .hapticSlider(value: value, in: 0...1, ticks: ticks, texture: false)
        .focusable()
        .onKeyPress(phases: [.down, .repeat]) { press in
            let step = 1 / Double(max(ticks, 1))
            switch press.key {
            case .leftArrow, .downArrow: value = max(value - step, 0)
            case .rightArrow, .upArrow: value = min(value + step, 1)
            default: return .ignored
            }
            return .handled
        }
        .accessibilityRepresentation {
            Slider(value: $value, in: 0...1) { label }
        }
    }

    /// Degrees from straight up, for a value from 0 to 1.
    private func angle(of value: Double) -> Double {
        (min(max(value, 0), 1) - 0.5) * sweep
    }

    /// The value for a point in the dial: the angle of the point from straight up, held between the two stops.
    private func value(at point: CGPoint) -> Double {
        let degrees = atan2(point.x - size / 2, -(point.y - size / 2)) * 180 / .pi
        let half = sweep / 2
        let held = abs(degrees) > half ? (degrees > 0 ? half : -half) : degrees
        return (held + half) / sweep
    }
}
#endif
