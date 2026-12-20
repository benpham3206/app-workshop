import Foundation

public nonisolated struct MultitouchFrame: Sendable {
    public let deviceID: Int
    public let timestamp: TimeInterval
    public let contacts: [MultitouchContact]
    public let isLayoutRecognized: Bool
}
