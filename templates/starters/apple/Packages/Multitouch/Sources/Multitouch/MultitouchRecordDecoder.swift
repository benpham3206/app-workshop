import Foundation

nonisolated enum MultitouchRecordDecoder {
    static let recordStride = 96

    enum Offset {
        static let pathIdentifier = 16
        static let state = 20
        static let normalizedX = 32
        static let normalizedY = 36
        static let size = 48
        static let angle = 56
        static let majorAxis = 60
        static let minorAxis = 64
    }

    struct Result: Sendable {
        var contacts: [MultitouchContact] = []
        var isLayoutRecognized = true
    }

    private static let plausibleRange: ClosedRange<Float> = -0.2...1.2

    static func decode(_ records: UnsafeRawBufferPointer) -> Result {
        var result = Result()
        for start in stride(from: 0, to: records.count, by: recordStride) {
            func load<Value>(_ offset: Int, as type: Value.Type) -> Value {
                records.loadUnaligned(fromByteOffset: start + offset, as: type)
            }

            let position = SIMD2(load(Offset.normalizedX, as: Float.self), load(Offset.normalizedY, as: Float.self))
            guard let phase = MultitouchContact.Phase(rawValue: load(Offset.state, as: Int32.self)),
                  plausibleRange.contains(position.x),
                  plausibleRange.contains(position.y)
            else {
                result.isLayoutRecognized = false
                continue
            }
            guard phase.isTouching || phase.isHovering else { continue }

            result.contacts.append(
                MultitouchContact(
                    identifier: load(Offset.pathIdentifier, as: Int32.self),
                    phase: phase,
                    position: position,
                    size: load(Offset.size, as: Float.self),
                    angle: load(Offset.angle, as: Float.self),
                    majorAxis: load(Offset.majorAxis, as: Float.self),
                    minorAxis: load(Offset.minorAxis, as: Float.self)
                )
            )
        }
        return result
    }
}
