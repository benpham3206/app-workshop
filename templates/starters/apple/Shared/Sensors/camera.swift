#if canImport(AVFoundation)
import AVFoundation
#endif

extension Sensor {
    /// {{SENSOR_READS}}
    static let camera = Sensor(id: "camera", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        #if os(watchOS)
        false
        #else
        AVCaptureDevice.default(for: .video) != nil
        #endif
    }
}
