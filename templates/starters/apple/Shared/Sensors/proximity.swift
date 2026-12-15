import Foundation

#if os(iOS)
import UIKit
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let proximityPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let proximity = Sensor(
        id: "proximity",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: proximityPurpose
    ) {
        #if os(iOS)
        // Apple's test for a proximity sensor: ask for monitoring and see whether the device agrees.
        let device = UIDevice.current
        let wasOn = device.isProximityMonitoringEnabled
        device.isProximityMonitoringEnabled = true
        defer { device.isProximityMonitoringEnabled = wasOn }
        return device.isProximityMonitoringEnabled
        #else
        false
        #endif
    }
}
