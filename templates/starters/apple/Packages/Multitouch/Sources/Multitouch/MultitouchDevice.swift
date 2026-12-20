import Foundation

public nonisolated struct MultitouchDevice: Equatable, Sendable {
    public let id: Int
    public let name: String
    public let isBuiltIn: Bool
    public let surfaceSize: SIMD2<Float>

    public static let placeholder = MultitouchDevice(
        id: 0,
        name: String(localized: "No Multitouch Device"),
        isBuiltIn: false,
        surfaceSize: SIMD2(160, 100)
    )
}
