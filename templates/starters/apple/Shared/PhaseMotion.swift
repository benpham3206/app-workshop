import SwiftUI

private struct PhaseMotion<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: Value

    private var animation: Animation {
        if reduceMotion { return .easeOut(duration: 0.12) }
        switch Product.motionIdentity {
        case "playful-kinetic": return .snappy(duration: 0.28)
        case "dark-technical": return .easeOut(duration: 0.16)
        default: return .easeInOut(duration: 0.22)
        }
    }

    func body(content: Content) -> some View {
        content.animation(animation, value: value)
    }
}

extension View {
    /// Put this on the stable view that draws the phase. Its branches enter and leave with opacity.
    func phaseMotion<Value: Equatable>(value: Value) -> some View {
        modifier(PhaseMotion(value: value))
    }
}
