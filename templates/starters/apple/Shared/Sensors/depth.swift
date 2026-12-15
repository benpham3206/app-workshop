import Foundation

#if canImport(AVFoundation)
import AVFoundation
#endif

// LiDAR faces away from the person; TrueDepth faces them. The simulator has neither.
extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let depthPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let depth = Sensor(
        id: "depth",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: depthPurpose
    ) {
        #if os(iOS)
        !AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInLiDARDepthCamera, .builtInTrueDepthCamera], mediaType: .video, position: .unspecified
        ).devices.isEmpty
        #else
        false
        #endif
    }
}
