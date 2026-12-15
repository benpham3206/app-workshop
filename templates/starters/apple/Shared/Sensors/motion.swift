import Foundation

#if canImport(CoreMotion)
import CoreMotion
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let motionPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let motion = Sensor(
        id: "motion",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: motionPurpose
    ) {
        #if os(iOS) || os(watchOS)
        CMMotionManager().isDeviceMotionAvailable
        #else
        false
        #endif
    }
}
