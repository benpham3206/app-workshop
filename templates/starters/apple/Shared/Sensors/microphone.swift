#if canImport(AVFoundation)
import AVFoundation
#endif

extension Sensor {
    /// {{SENSOR_READS}}
    static let microphone = Sensor(id: "microphone", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
        #if os(watchOS)
        true
        #else
        AVCaptureDevice.default(for: .audio) != nil
        #endif
    }
}
