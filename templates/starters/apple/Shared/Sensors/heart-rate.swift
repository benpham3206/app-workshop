import Foundation

#if canImport(HealthKit)
import HealthKit
#endif

extension Sensor {
    // The reason comes from product.json and can be long, so the formatter leaves this line alone.
    // swift-format-ignore
    private static let heartRatePurpose: LocalizedStringResource = "{{SENSOR_PURPOSE}}"

    /// {{SENSOR_READS}}
    static let heartRate = Sensor(
        id: "heart-rate",
        name: "{{SENSOR_NAME}}",
        symbol: "{{SENSOR_SYMBOL}}",
        purpose: heartRatePurpose
    ) {
        #if canImport(HealthKit)
        HKHealthStore.isHealthDataAvailable()
        #else
        false
        #endif
    }
}
