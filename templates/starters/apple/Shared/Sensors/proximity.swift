#if os(iOS)
import UIKit
#endif

extension Sensor {
    /// {{SENSOR_READS}}
    static let proximity = Sensor(id: "proximity", name: "{{SENSOR_NAME}}", symbol: "{{SENSOR_SYMBOL}}", purpose: "{{SENSOR_PURPOSE}}") {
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
