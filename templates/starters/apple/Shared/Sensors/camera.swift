import Foundation

#if canImport(AVFoundation)
import AVFoundation
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let cameraPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let camera = Sensor(
        id: "camera",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: cameraPurpose
    ) {
        #if os(watchOS)
        false
        #else
        AVCaptureDevice.default(for: .video) != nil
        #endif
    }
}
