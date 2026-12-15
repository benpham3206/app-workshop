import Foundation

#if canImport(CoreMotion)
import CoreMotion
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let activityPurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let activity = Sensor(
        id: "activity",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: activityPurpose
    ) {
        #if os(iOS) || os(watchOS)
        CMMotionActivityManager.isActivityAvailable() || CMPedometer.isStepCountingAvailable()
        #else
        false
        #endif
    }
}
