import Foundation

public nonisolated struct MultitouchContact: Sendable {
    public enum Phase: Int32, Sendable {
        case notTracking = 0
        case startingInRange = 1
        case hovering = 2
        case makingContact = 3
        case touching = 4
        case breakingContact = 5
        case lingeringInRange = 6
        case outOfRange = 7

        public var isTouching: Bool {
            switch self {
            case .makingContact, .touching, .breakingContact: true
            default: false
            }
        }

        public var isHovering: Bool {
            switch self {
            case .startingInRange, .hovering, .lingeringInRange: true
            default: false
            }
        }
    }

    public var identifier: Int32
    public var phase: Phase
    public var position: SIMD2<Float>
    public var size: Float
    public var angle: Float = 0
    public var majorAxis: Float = 0
    public var minorAxis: Float = 0
}
