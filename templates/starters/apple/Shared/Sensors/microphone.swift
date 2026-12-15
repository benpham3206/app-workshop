import Foundation

#if canImport(AVFoundation)
import AVFoundation
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let microphonePurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let microphone = Sensor(
        id: "microphone",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: microphonePurpose
    ) {
        #if os(watchOS)
        true
        #else
        AVCaptureDevice.default(for: .audio) != nil
        #endif
    }
}
