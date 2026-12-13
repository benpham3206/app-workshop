#if canImport(AVFoundation)
import AVFoundation
#endif

// LiDAR faces away from the person; TrueDepth faces them. The simulator has neither.
extension Sensor {
    /// {{SENSOR_READS}}
    static let depth = Sensor(id: "depth", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        #if os(iOS)
        !AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInLiDARDepthCamera, .builtInTrueDepthCamera], mediaType: .video, position: .unspecified
        ).devices.isEmpty
        #else
        false
        #endif
    }
}
